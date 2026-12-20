package app.studyflow.mobile

import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.content.ComponentName
import android.content.Context
import android.os.PersistableBundle

internal object EducationSchedule {
    const val JOB = 8010
    const val READ = 8012
    var bridge: io.flutter.plugin.common.MethodChannel? = null

    fun outcome(context: Context, value: String) {
        prefs(context).edit().putString("outcome", value).apply()
    }

    fun current(context: Context, eligible: Long): Boolean {
        val state = prefs(context)
        return eligible >= 0 && state.getLong("eligible", -1) == eligible &&
            state.getLong("pending", -1) == eligible && System.currentTimeMillis() >= eligible
    }
    var mainVisible = false
    var updateRunning = false

    private fun prefs(context: Context) =
        context.getSharedPreferences("studyflow-education-schedule", Context.MODE_PRIVATE)

    private fun scheduler(context: Context) = context.getSystemService(JobScheduler::class.java)

    fun reconcile(context: Context, due: Long?, eligible: Long?) {
        val state = prefs(context)
        if (due == null || eligible == null) {
            scheduler(context).cancel(JOB)
            scheduler(context).cancel(READ)
            check(state.edit().remove("due").remove("eligible").remove("pending").remove("registered").commit())
            ReminderHost.cancelEducationPending(context)
            return
        }
        require(due >= 0L && eligible >= due)
        val changedDue = state.getLong("due", -1L) != due
        if (changedDue || state.getLong("eligible", -1L) != eligible) {
            scheduler(context).cancel(JOB)
            val edit = state.edit().putLong("due", due).putLong("eligible", eligible)
            // Retry eligibility can move while the original due time stays fixed.
            edit.remove("pending")
            if (changedDue) {
                ReminderHost.cancelEducationPending(context)
            }
            check(edit.commit())
        }
        restore(context)
    }

    fun restore(context: Context, replace: Boolean = false) {
        val state = prefs(context)
        val eligible = state.getLong("eligible", -1L)
        if (eligible < 0L || state.contains("pending")) return
        val jobs = scheduler(context)
        if (replace) jobs.cancel(JOB)
        val existing = jobs.getPendingJob(JOB)
        // Replace an older latency-only registration once, without moving
        // the due time. Never replace a running or already due job.
        val delay = (eligible - System.currentTimeMillis()).coerceAtLeast(0L)
        if (existing != null && (delay == 0L || existing.extras.getBoolean("dueDeadline", false))) return
        val data = PersistableBundle().apply {
            putLong("eligible", eligible)
            putBoolean("dueDeadline", true)
        }
        val job = JobInfo.Builder(JOB, ComponentName(context, SyncJobService::class.java))
            .setPersisted(true)
            .setMinimumLatency(delay)
            // Only the local due check gets a batching deadline. READ retains
            // its network constraint. Doze and system restrictions still apply.
            .setOverrideDeadline(delay + 120_000L)
            .setExtras(data)
            .build()
        state.edit().putBoolean("registered", jobs.schedule(job) == JobScheduler.RESULT_SUCCESS).apply()
    }

    fun markDue(context: Context, eligible: Long) {
        val state = prefs(context)
        if (eligible < 0L || eligible != state.getLong("eligible", -1L)) return
        if (System.currentTimeMillis() < eligible) {
            android.os.Handler(android.os.Looper.getMainLooper()).post { restore(context, replace = true) }
            return
        }
        val alreadyPending = state.contains("pending")
        if (!alreadyPending) {
            check(state.edit().putLong("pending", eligible)
                .putLong("triggeredAt", System.currentTimeMillis()).commit())
        }
        if (!alreadyPending && bridge != null && !mainVisible && !updateRunning) {
            val data = PersistableBundle().apply { putLong("eligible", eligible) }
            val read = JobInfo.Builder(READ, ComponentName(context, SyncJobService::class.java))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY).setExtras(data).build()
            if (scheduler(context).schedule(read) == JobScheduler.RESULT_SUCCESS) {
                outcome(context, "等待联网读取")
                if (context.getSystemService(android.net.ConnectivityManager::class.java).activeNetwork != null) return
            }
        } else if (!alreadyPending) {
            outcome(context, if (bridge == null) "无可用页面，等待打开" else "交由前台处理")
        }
        notifyPending(context)
    }

    fun notifyPending(context: Context) {
        val state = prefs(context)
        val due = state.getLong("due", -1L)
        if (current(context, state.getLong("pending", -1)) &&
            !mainVisible && !updateRunning && state.getBoolean("notify", false) &&
            state.getLong("notifiedDue", -1L) != due &&
            ReminderHost.educationPending(context)) {
            state.edit().putLong("notifiedDue", due).apply()
        }
    }

    fun setNotifications(context: Context, enabled: Boolean) {
        check(prefs(context).edit().putBoolean("notify", enabled).commit())
        if (!enabled) ReminderHost.cancelEducationPending(context) else notifyPending(context)
    }

    fun status(context: Context): Map<String, Any> {
        val state = prefs(context)
        return mapOf(
            "educationOutcome" to (state.getString("outcome", null) ?: "暂无记录"),
            "educationNotify" to state.getBoolean("notify", false),
            "educationJob" to (scheduler(context).getPendingJob(JOB) != null),
            "educationRegistration" to state.getBoolean("registered", false),
            "educationPending" to state.contains("pending"),
            "educationJobTriggered" to state.getLong("triggeredAt", 0L),
        )
    }
}
