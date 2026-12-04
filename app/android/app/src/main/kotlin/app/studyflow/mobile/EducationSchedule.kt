package app.studyflow.mobile

import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.content.ComponentName
import android.content.Context
import android.os.PersistableBundle

internal object EducationSchedule {
    const val JOB = 8010
    var mainVisible = false
    var updateRunning = false

    private fun prefs(context: Context) =
        context.getSharedPreferences("studyflow-education-schedule", Context.MODE_PRIVATE)

    private fun scheduler(context: Context) = context.getSystemService(JobScheduler::class.java)

    fun reconcile(context: Context, due: Long?, eligible: Long?) {
        val state = prefs(context)
        if (due == null || eligible == null) {
            scheduler(context).cancel(JOB)
            check(state.edit().remove("due").remove("eligible").remove("pending").remove("registered").commit())
            ReminderHost.cancelEducationPending(context)
            return
        }
        require(due >= 0L && eligible >= due)
        val changedDue = state.getLong("due", -1L) != due
        if (changedDue || state.getLong("eligible", -1L) != eligible) {
            scheduler(context).cancel(JOB)
            val edit = state.edit().putLong("due", due).putLong("eligible", eligible)
            if (changedDue) {
                edit.remove("pending")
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
        if (jobs.getPendingJob(JOB) != null) return
        val data = PersistableBundle().apply { putLong("eligible", eligible) }
        val job = JobInfo.Builder(JOB, ComponentName(context, SyncJobService::class.java))
            .setPersisted(true)
            .setMinimumLatency((eligible - System.currentTimeMillis()).coerceAtLeast(0L))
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
        val due = state.getLong("due", -1L)
        val alreadyPending = state.contains("pending")
        if (!alreadyPending) {
            check(state.edit().putLong("pending", eligible)
                .putLong("triggeredAt", System.currentTimeMillis()).commit())
        }
        if (!alreadyPending && !mainVisible && !updateRunning && state.getBoolean("notify", false) &&
            state.getLong("notifiedDue", -1L) != due &&
            ReminderHost.educationPending(context)) {
            state.edit().putLong("notifiedDue", due).apply()
        }
    }

    fun setNotifications(context: Context, enabled: Boolean) {
        check(prefs(context).edit().putBoolean("notify", enabled).commit())
        if (!enabled) ReminderHost.cancelEducationPending(context)
    }

    fun status(context: Context): Map<String, Any> {
        val state = prefs(context)
        return mapOf(
            "educationNotify" to state.getBoolean("notify", false),
            "educationJob" to (scheduler(context).getPendingJob(JOB) != null),
            "educationRegistration" to state.getBoolean("registered", false),
            "educationPending" to state.contains("pending"),
            "educationJobTriggered" to state.getLong("triggeredAt", 0L),
        )
    }
}
