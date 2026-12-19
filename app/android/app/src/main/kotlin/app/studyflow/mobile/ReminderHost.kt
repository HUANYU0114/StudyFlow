package app.studyflow.mobile

import android.Manifest
import android.app.*
import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.content.*
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.PersistableBundle
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.util.Calendar
import java.util.TimeZone

internal object ReminderHost {
    const val JOB = 7001
    private const val PERIODIC = 7002
    const val AUDIT = 7003
    const val CHECK = 7004
    fun handles(job: Int) = job == JOB || job == PERIODIC
    private const val MINUTE_MS = 60_000L
    private const val ALLOWED_LATENESS = ReminderAuditPolicy.LATE
    private const val ALARM = "app.studyflow.mobile.REMINDER_ALARM"
    private const val REFRESH = "app.studyflow.mobile.REMINDER_REFRESH"
    private const val CHANNEL = "app.studyflow.mobile/reminders"
    private val kinds = mapOf("course" to "课程", "exam" to "考试", "schedule" to "日程",
        "educationDue" to "教务待更新", "todo" to "待办", "grades" to "成绩", "education" to "教务", "sync" to "同步")
    private fun prefs(context: Context) = context.getSharedPreferences("studyflow-reminders", Context.MODE_PRIVATE)
    private fun manager(context: Context) = context.getSystemService(NotificationManager::class.java)
    private fun alarm(context: Context) = context.getSystemService(AlarmManager::class.java)
    private fun registered(context: Context) = try {
        JSONObject(prefs(context).getString("entries", "{}") ?: "{}")
    } catch (_: Exception) { JSONObject() }

    private fun delivered(context: Context) = try {
        JSONObject(prefs(context).getString("delivered", "{}") ?: "{}")
    } catch (_: Exception) { JSONObject() }

    fun bind(context: Context, messenger: BinaryMessenger, activity: Activity? = null) =
        MethodChannel(messenger, CHANNEL).apply {
            setMethodCallHandler { call, response ->
                try {
                    when (call.method) {
                        "rules" -> response.success(prefs(context).getString("rules", "{}"))
                        "saveRules" -> {
                            val text = call.arguments as String
                            require(text.length <= 2048)
                            JSONObject(text)
                            check(prefs(context).edit().putString("rules",text).commit())
                            response.success(null)
                        }
                        "status" -> response.success(mapOf(
                            "allowed" to canNotify(context),
                            "appNotifications" to manager(context).areNotificationsEnabled(),
                            "postPermission" to (Build.VERSION.SDK_INT < 33 ||
                                context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED),
                            "channels" to channelStates(context),
                            "lastAlarmTrigger" to prefs(context).getLong("lastAlarmTrigger", 0L),
                            "alarmResult" to (prefs(context).getString("alarmResult", "") ?: ""),
                            "postResult" to (prefs(context).getString("postResult", "") ?: ""),
                            "lastPost" to prefs(context).getLong("lastPost", 0L),
                            "auditPending" to (context.getSystemService(JobScheduler::class.java)
                                .getPendingJob(AUDIT) != null),
                            "lastAudit" to prefs(context).getLong("lastAudit", 0L),
                            "auditCount" to prefs(context).getInt("auditCount", 0),
                            "lastRecovery" to prefs(context).getLong("lastRecovery", 0L),
                            "manufacturer" to Build.MANUFACTURER,
                            "businessCandidates" to prefs(context).getInt("businessCandidates", 0),
                            "exact" to exact(context),
                            "count" to registered(context).length(),
                            "errors" to prefs(context).getInt("errors", 0),
                        ) + EducationSchedule.status(context))
                        "educationPendingNotifications" -> {
                            EducationSchedule.setNotifications(context, call.arguments == true)
                            response.success(null)
                        }
                        "pendingBusinessIds" -> {
                            val ids = call.arguments as List<*>
                            val history = delivered(context)
                            prefs(context).edit().putInt("businessCandidates", ids.size).apply()
                            response.success(ids.filterIsInstance<String>().filterNot(history::has))
                        }
                        "openChannel" -> {
                            val kind = call.arguments as? String
                            if (Build.VERSION.SDK_INT >= 26 && kind in kinds) {
                                activity?.startActivity(Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                                    .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                                    .putExtra(Settings.EXTRA_CHANNEL_ID, channelId(context, kind!!)))
                            }
                            response.success(null)
                        }
                        "permission" -> {
                            if (activity != null && Build.VERSION.SDK_INT >= 33 &&
                                activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                                activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS),7001)
                            }
                            response.success(null)
                        }
                        "appSettings" -> {
                            activity?.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                Uri.parse("package:" + context.packageName)))
                            response.success(null)
                        }
                        "notificationSettings" -> {
                            activity?.startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                .putExtra(Settings.EXTRA_APP_PACKAGE,context.packageName))
                            response.success(null)
                        }
                        "exactSettings" -> {
                            if (activity != null && Build.VERSION.SDK_INT >= 31 && !exact(context)) {
                                activity.startActivity(Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM,
                                    Uri.parse("package:"+context.packageName)))
                            }
                            response.success(null)
                        }
                        "test" -> {
                            check(post(context, "test", "schedule", "学序 · 本机测试提醒", "通知权限和系统渠道已启用", null))
                            response.success(null)
                        }
                        "educationTest" -> {
                            val kind = call.arguments as? String
                            val label = when (kind) {
                                "grades" -> "模拟发布新成绩"
                                "exam" -> "模拟考试地点变更"
                                "course" -> "模拟课程调整"
                                else -> throw IllegalArgumentException("Unknown education test")
                            }
                            check(post(context, "education-test", kind!!, "学序测试 · $label",
                                "点按检查应用回执", JSONObject().put("educationTest", true)))
                            response.success(null)
                        }
                        "testInOneMinute" -> {
                            check(canNotify(context))
                            val at = System.currentTimeMillis() + MINUTE_MS
                            val intent = alarmIntent(context, "minute-test", at.toString())
                            try {
                                if (exact(context)) alarm(context).setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, intent)
                                else alarm(context).setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, intent)
                            } catch (_: SecurityException) {
                                alarm(context).setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, intent)
                            }
                            response.success(null)
                        }
                        "scheduled" -> {
                            val data = currentRegistrations(context)
                            response.success(data.keys().asSequence().mapNotNull { id ->
                                data.optJSONObject(id)?.optString("token")?.let { id to it }
                            }.toMap())
                        }
                        "reconcile" -> {
                            val args=call.arguments as Map<*,*>
                            val errors=reconcile(context,args["cancel"] as List<*>,args["upsert"] as List<*>)
                            response.success(errors)
                        }
                        "businessNotices" -> {
                            val items = call.arguments as List<*>
                            require(items.size <= 64)
                            for (entry in items) postBusiness(context, JSONObject(entry as String))
                            response.success(null)
                        }
                        "takeReceipts" -> response.success(prefs(context).getString("receipts", "{}"))
                        "ackReceipts" -> {
                            val receipts = JSONObject(prefs(context).getString("receipts", "{}") ?: "{}")
                            val history = delivered(context)
                            for ((key, id) in (call.arguments as Map<*, *>)) {
                                if (key is String && id is String && receipts.has(key)) {
                                    receipts.remove(key)
                                    history.put(id, System.currentTimeMillis())
                                }
                            }
                            check(prefs(context).edit().putString("receipts", receipts.toString())
                                .putString("delivered", history.toString()).commit())
                            response.success(null)
                        }
                        "maintenance" -> {
                            if (enabled(context)) {
                                maintenance(context)
                                audit(context)
                                scheduleCheck(context)
                            } else {
                                alarm(context).cancel(refreshIntent(context))
                                context.getSystemService(JobScheduler::class.java).apply {
                                    cancel(PERIODIC)
                                    cancel(AUDIT)
                                    cancel(CHECK)
                                }
                            }
                            response.success(null)
                        }
                        else -> response.notImplemented()
                    }
                } catch (_: Exception) {
                    response.error("reminder-local","本机调度操作未完成",null)
                }
            }
        }

    private fun enabled(context: Context) =
        JSONObject(prefs(context).getString("rules", "{}") ?: "{}").optBoolean("enabled")

    private fun postBusiness(context: Context, item: JSONObject) {
        if (!enabled(context)) return
        val id = item.optString("id")
        val kind = item.optString("kind")
        val title = item.optString("title")
        if (!id.matches(Regex("[a-f0-9]{64}")) || kind !in kinds || title.isBlank() || title.length > 160) return
        val history = delivered(context)
        if (history.has(id)) return
        val target = JSONObject().put("noticeId", id)
        if (post(context, "notice-$id", kind, title, "学序通知中心", target)) {
            saveDelivery(context, history, id)
        }
    }

    private fun saveDelivery(context: Context, history: JSONObject, key: String, entries: JSONObject? = null,
                             receipt: JSONObject? = null) {
        val now = System.currentTimeMillis()
        val cutoff = now - 21L * 24 * 60 * 60 * 1000
        history.keys().asSequence().toList().forEach { previous ->
            if (history.optLong(previous) < cutoff) history.remove(previous)
        }
        history.put(key, now)
        val edit = prefs(context).edit().putString("delivered", history.toString())
        if (entries != null) edit.putString("entries", entries.toString())
        if (receipt != null) {
            val receipts = JSONObject(prefs(context).getString("receipts", "{}") ?: "{}")
            receipts.put(key, JSONObject(receipt.toString()).put("deliveredAt", now))
            if (receipts.length() > 2048) {
                val oldest = receipts.keys().asSequence().minByOrNull { receipts.optJSONObject(it)?.optLong("deliveredAt") ?: 0 }
                if (oldest != null) receipts.remove(oldest)
            }
            edit.putString("receipts", receipts.toString())
        }
        check(edit.commit())
    }

    private fun exact(context: Context) = Build.VERSION.SDK_INT < 31 || alarm(context).canScheduleExactAlarms()

    private fun expiresAt(item: JSONObject): Long {
        val at = item.optLong("at")
        val event = item.optLong("event")
        val normal = minOf(at, event) + ALLOWED_LATENESS
        if (item.optString("kind") != "todo") return normal
        return minOf(normal, if (at == event) event + MINUTE_MS else event)
    }

    // All mutation paths run on the Android main looper (receiver, job, channel).
    // A stored token describes intent, not proof of a live AlarmManager record.
    private fun currentRegistrations(context: Context): JSONObject {
        val entries = registered(context)
        // Return the content fingerprint to the planner, never rewrite the
        // persisted delivery token used by the receiver and the history.
        for (id in entries.keys()) {
            val item = entries.optJSONObject(id) ?: continue
            item.put("token", if (item.optBoolean("retry")) ""
                else item.optString("registration", item.optString("token")))
        }
        return entries
    }

    private fun arm(context: Context, item: JSONObject): String {
        val at = item.getLong("at")
        val operation = alarmIntent(context, item.getString("id"), item.getString("token"))
        val alarms = alarm(context)
        if (exact(context)) {
            try {
                alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, operation)
                return "exact"
            } catch (_: SecurityException) {
                // Access can be revoked between the check and registration.
            }
        }
        alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, operation)
        return "inexact"
    }

    private fun install(context: Context, entries: JSONObject, pending: List<JSONObject>): Int {
        var errors = 0
        for (item in pending) {
            try {
                item.put("mode", arm(context, item))
                item.remove("retry")
            } catch (_: RuntimeException) {
                item.put("retry", true)
                errors++
            }
        }
        check(prefs(context).edit().putString("entries", entries.toString())
            .putInt("errors", entries.keys().asSequence().count {
                entries.optJSONObject(it)?.optBoolean("retry") == true
            }).commit())
        return errors
    }

    private fun reconcile(context: Context, cancel: List<*>, upsert: List<*>): Int {
        require(cancel.size <= 2000 && upsert.size <= 2000)
        val entries=registered(context)
        val pending = mutableListOf<JSONObject>()
        for (value in cancel) {
            val id=value as? String ?: continue
            if (!id.matches(Regex("[a-f0-9]{32}"))) continue
            alarm(context).cancel(alarmIntent(context,id,null))
            val previous = entries.optJSONObject(id)
            if (previous == null || !previous.optBoolean("delivered") ||
                System.currentTimeMillis() < expiresAt(previous)) {
                manager(context).cancel(id,7001)
            }
            entries.remove(id)
        }
        val history = delivered(context)
        for (value in upsert) {
            val item= JSONObject(value as? String ?: continue)
            val id=item.optString("id")
            val token=item.optString("token")
            if (!id.matches(Regex("[a-f0-9]{32}")) || !token.matches(Regex("[a-f0-9]{64}")) ||
                item.optString("kind") !in kinds ||
                System.currentTimeMillis() >= expiresAt(item)) continue
            val previous = entries.optJSONObject(id)
            if (previous != null && previous.optString("token") != token) {
                // A new registration replaces the same alarm identity. Only
                // cancel explicitly if the replacement has already been sent.
                if (history.has(token)) alarm(context).cancel(alarmIntent(context, id, null))
                manager(context).cancel(id, 7001)
                entries.remove(id)
            }
            if (history.has(token) || previous?.optString("token") == token &&
                previous.optBoolean("delivered")) {
                if (previous?.optString("token") == token) {
                    previous.put("registration", item.optString("registration", token))
                }
                continue
            }
            entries.put(id, item.put("retry", true))
            pending.add(item)
        }
        // Write ahead. A killed process leaves enough information to repair.
        check(prefs(context).edit().putString("entries", entries.toString())
            .putString("zone", TimeZone.getDefault().id).commit())
        return install(context, entries, pending)
    }

    private fun alarmIntent(context: Context,id: String,token: String?): PendingIntent =
        PendingIntent.getBroadcast(context,0,Intent(context,ReminderReceiver::class.java)
            .setAction(ALARM).setData(Uri.parse("studyflow://reminder/$id")).putExtra("token",token),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)

    private fun refreshIntent(context: Context) = PendingIntent.getBroadcast(context,0,
        Intent(context,ReminderReceiver::class.java).setAction(REFRESH),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)

    private fun maintenance(context: Context) {
        val next=Calendar.getInstance().apply {
            add(Calendar.DAY_OF_YEAR,1)
            set(Calendar.HOUR_OF_DAY,0); set(Calendar.MINUTE,5); set(Calendar.SECOND,0)
        }
        alarm(context).set(AlarmManager.RTC,next.timeInMillis,refreshIntent(context))
        val jobs = context.getSystemService(JobScheduler::class.java)
        if (jobs.getPendingJob(AUDIT) == null) {
            val job = JobInfo.Builder(AUDIT, ComponentName(context, SyncJobService::class.java))
                .setPeriodic(60 * MINUTE_MS).setPersisted(true).build()
            prefs(context).edit().putBoolean("auditScheduled",
                jobs.schedule(job) == JobScheduler.RESULT_SUCCESS).apply()
        }
        if (jobs.getPendingJob(PERIODIC) == null) {
            jobs.schedule(JobInfo.Builder(PERIODIC, ComponentName(context, SyncJobService::class.java))
                .setPeriodic(24L * 60 * 60 * 1000).setPersisted(true).build())
        }
    }

    fun enqueue(context: Context) {
        if (!enabled(context)) return
        val scheduler=context.getSystemService(JobScheduler::class.java)
        if (scheduler.getPendingJob(JOB) != null) return
        scheduler.schedule(JobInfo.Builder(JOB,ComponentName(context,SyncJobService::class.java))
            .setMinimumLatency(1000).setOverrideDeadline(60_000).build())
    }

    // One cancellable check for the entire queue, not one job per alarm.
    // Delivery moves it to the next pending item, so normally it never runs.
    fun scheduleCheck(context: Context, reset: Boolean = false) {
        // Losing this optional check must never abort a successful alarm delivery.
        try {
            updateCheck(context, reset)
        } catch (_: RuntimeException) {
            prefs(context).edit().putBoolean("checkScheduled", false).apply()
        }
    }

    private fun updateCheck(context: Context, reset: Boolean) {
        val jobs = context.getSystemService(JobScheduler::class.java)
        val store = prefs(context)
        val now = System.currentTimeMillis()
        val last = store.getLong("lastCheck", 0L)
        val entries = registered(context)
        val next = if (!enabled(context)) null else entries.keys().asSequence()
            .mapNotNull { entries.optJSONObject(it) }
            .filterNot { it.optBoolean("delivered") }
            .mapNotNull { ReminderAuditPolicy.checkAt(it.optLong("at"), now, last) }
            .minOrNull()
        val active = jobs.getPendingJob(CHECK)
        // Leave an eligible job alone while the OS is waiting for a slot.
        if (!reset && active != null && active.extras.getLong("due") <= now && enabled(context)) return
        if (next == null) {
            if (active != null) jobs.cancel(CHECK)
            return
        }
        if (!reset && active?.extras?.getLong("due") == next) return
        val delay = next - now
        val job = JobInfo.Builder(CHECK, ComponentName(context, SyncJobService::class.java))
            .setExtras(PersistableBundle().apply { putLong("due", next) })
            .setMinimumLatency(delay)
            .setOverrideDeadline(delay + 6 * MINUTE_MS)
            .build()
        store.edit().putBoolean("checkScheduled",
            jobs.schedule(job) == JobScheduler.RESULT_SUCCESS).apply()
    }

    // Re-arm upcoming entries with the SAME PendingIntent. Android replaces the
    // old registration atomically. Never infer an alarm exists from FLAG_NO_CREATE.
    fun audit(context: Context, force: Boolean = false, checkpoint: Boolean = false) {
        if (!enabled(context)) return
        val store = prefs(context)
        if (store.contains("zone") && store.getString("zone", null) != TimeZone.getDefault().id) {
            enqueue(context)
            return
        }
        val now = System.currentTimeMillis()
        if (checkpoint) store.edit().putLong("lastCheck", now).apply()
        val previous = store.getLong("lastAudit", 0L)
        val all = force || store.getBoolean("exact", false) != exact(context)
        if (!checkpoint && !all && now - previous in 0L until 5 * MINUTE_MS) return
        val entries = registered(context)
        val history = delivered(context)
        val pending = mutableListOf<JSONObject>()
        val due = mutableListOf<JSONObject>()
        for (id in entries.keys().asSequence().toList()) {
            val item = entries.optJSONObject(id) ?: continue
            val action = ReminderAuditPolicy.action(
                now, item.optLong("at"), item.optLong("event"),
                item.optBoolean("delivered") || history.has(item.optString("token")),
                all || item.optBoolean("retry")
            )
            when (action) {
                ReminderAuditPolicy.Action.EXPIRE -> {
                    alarm(context).cancel(alarmIntent(context, id, null))
                    entries.remove(id)
                }
                ReminderAuditPolicy.Action.DELIVER -> due.add(item)
                ReminderAuditPolicy.Action.ARM -> pending.add(item)
                ReminderAuditPolicy.Action.IGNORE -> Unit
            }
        }
        val failures = install(context, entries, pending)
        store.edit().putBoolean("exact", exact(context))
            .putLong("lastAudit", now).putInt("auditCount", pending.size)
            .putInt("auditErrors", failures).apply()
        // Reuse the receiver's freshness, permission, receipt and dedup checks.
        // Never replay a backlog in bulk.
        for (item in due.sortedByDescending { it.optLong("at") }.take(ReminderAuditPolicy.MAX_RECOVERY)) {
            receive(context, Intent(ALARM, Uri.parse("studyflow://reminder/" + item.getString("id")))
                .putExtra("token", item.getString("token")), recovery = true)
        }
    }

    private fun restore(context: Context, preserveTimes: Boolean) {
        val store = prefs(context)
        if (!enabled(context)) return
        if (!preserveTimes || store.getString("zone", null) != TimeZone.getDefault().id) {
            // Civil times have to be recomputed by the domain planner.
            val entries = registered(context)
            for (id in entries.keys().asSequence().toList()) {
                if (entries.optJSONObject(id)?.optBoolean("delivered") == true) continue
                alarm(context).cancel(alarmIntent(context, id, null))
                entries.remove(id)
            }
            check(store.edit().putString("entries", entries.toString())
                .putString("zone", TimeZone.getDefault().id).commit())
        } else {
            audit(context, force = true)
        }
        maintenance(context)
        scheduleCheck(context, reset = true)
        enqueue(context)
    }

    private val checkThread = java.util.concurrent.Executors.newSingleThreadExecutor()

    fun receive(context: Context, intent: Intent, recovery: Boolean = false,
                verified: String? = null, hold: (() -> BroadcastReceiver.PendingResult?)? = null) {
        when (intent.action) {
            ALARM -> {
                val id=intent.data?.lastPathSegment ?: return
                if (id == "minute-test") {
                    val at = intent.getStringExtra("token")?.toLongOrNull() ?: return
                    if (System.currentTimeMillis() < at + 15 * MINUTE_MS) {
                        alarmOutcome(context, if (post(context, id, "schedule",
                            "学序 · 一分钟测试提醒", "测试数据", null)) "submitted" else "blocked")
                    } else alarmOutcome(context, "expired")
                    return
                }
                val entries=registered(context)
                val item=entries.optJSONObject(id)
                val token=intent.getStringExtra("token")
                if (item == null || token == null) {
                    alarmOutcome(context, "missing_registration")
                    return
                }
                val now = System.currentTimeMillis()
                val starts = item.optLong("event")
                if (item.optString("token") != token || item.optBoolean("delivered") ||
                    delivered(context).has(token)) {
                    alarmOutcome(context, "stale")
                    return
                }
                if (now < item.optLong("at")) {
                    val errors = install(context, entries, listOf(item))
                    alarmOutcome(context, if (errors == 0) "early_rearmed" else "retry")
                    return
                }
                if (now >= expiresAt(item)) {
                    alarmOutcome(context, "expired")
                    entries.remove(id)
                    prefs(context).edit().putString("entries", entries.toString()).apply()
                    return
                }
                if (item.optString("kind") == "todo") {
                    val fingerprint = item.optString("registration")
                    if (verified == null) {
                        val pending = hold?.invoke()
                        val app = context.applicationContext
                        val args = android.os.Bundle().apply {
                            putLong("revision", item.optLong("todoRevision", -1))
                            putLong("updated", item.optLong("todoUpdated", -1))
                            putLong("event", starts)
                            putString("day", item.optString("day"))
                        }
                        checkThread.execute {
                            val valid = try {
                                app.contentResolver.call(Uri.parse("content://${app.packageName}.todo-check"),
                                    "current", item.optString("itemId"), args)?.getBoolean("current")
                            } catch (_: RuntimeException) { null }
                            android.os.Handler(android.os.Looper.getMainLooper()).post {
                                try {
                                    if (valid == true) {
                                        // Recheck expiry, current registration and delivery history after I/O.
                                        receive(app, intent, recovery, fingerprint)
                                    } else {
                                        alarmOutcome(app, if (valid == null) "retry" else "stale")
                                        enqueue(app)
                                    }
                                } finally { pending?.finish() }
                            }
                        }
                        return
                    }
                    if (verified != fingerprint) return
                }
                val event=JSONObject().put("kind",item.optString("kind"))
                    .put("itemId",item.optString("itemId")).put("day",item.optString("day"))
                    .put("instanceId",item.optString("instanceId"))
                val kind = item.optString("kind")
                val milestone = item.optString("milestone")
                val text = ReminderText.format(kind, item.optString("title"), item.optLong("at"),
                    starts, now, item.optString("location"), milestone, item.optBoolean("ends"),
                    item.optBoolean("dateOnly"), recovery)
                val submitted = enabled(context) && post(context, id, kind, text.title, text.body, event)
                if (!recovery) alarmOutcome(context, if (submitted) "submitted" else "blocked")
                if (submitted) {
                    item.put("delivered", true)
                    val receipt = JSONObject(item.toString()).apply {
                        remove("location")
                        if (milestone.isNotEmpty()) put("milestone", milestone.substringBefore(" · "))
                        put("recovery", recovery)
                    }
                    saveDelivery(context, delivered(context), token, entries, receipt)
                    if (recovery) {
                        prefs(context).edit().putLong("lastRecovery", now).apply()
                    } else {
                        scheduleCheck(context)
                    }
                    // New local-only receipts can wait for the next launch.
                    // Do not start a headless engine just to write history.
                    if (kind == "todo" || milestone.isNotEmpty() || SyncJobHost.reminderUi != null) {
                        enqueue(context)
                    }
                } else {
                    // A temporary permission/channel denial is not a delivery.
                    prefs(context).edit().remove("lastAudit").apply()
                }
            }
            REFRESH -> if (enabled(context)) {
                maintenance(context)
                enqueue(context)
            }
            Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED,
            Intent.ACTION_TIME_CHANGED, Intent.ACTION_TIMEZONE_CHANGED,
            "android.app.action.SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED" -> {
                restore(context, preserveTimes = intent.action != Intent.ACTION_TIMEZONE_CHANGED)
                EducationSchedule.restore(context, replace = true)
            }
        }
    }

    fun educationPending(context: Context) = post(context, "education-pending", "educationDue",
        "教务更新已到期", "打开学序后完成官方登录并更新教务数据。", null)

    fun cancelEducationPending(context: Context) {
        manager(context).cancel("education-pending", 7001)
    }

    private fun alarmOutcome(context: Context, result: String) {
        prefs(context).edit().putLong("lastAlarmTrigger", System.currentTimeMillis())
            .putString("alarmResult", result).apply()
    }

    private fun postOutcome(context: Context, kind: String, result: String): Boolean {
        prefs(context).edit().putLong("lastPost", System.currentTimeMillis())
            .putString("postResult", "$kind:$result").apply()
        return result == "submitted"
    }

    private fun channelStates(context: Context): Map<String, Int> =
        if (Build.VERSION.SDK_INT < 26) emptyMap() else kinds.keys.associateWith { kind ->
            manager(context).getNotificationChannel(channelId(context, kind))?.importance ?: -1
        }

    private fun canNotify(context: Context) = manager(context).areNotificationsEnabled() &&
        (Build.VERSION.SDK_INT < 33 ||
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED)

    private fun post(context: Context,id: String,kind: String,title: String,body: String,event: JSONObject?): Boolean {
        if (!canNotify(context)) return postOutcome(context, kind, "permission")
        val category = if (Build.VERSION.SDK_INT >= 26) channel(context, kind) else ""
        if (Build.VERSION.SDK_INT >= 26 &&
            manager(context).getNotificationChannel(category)?.importance == NotificationManager.IMPORTANCE_NONE) return postOutcome(context, kind, "channel")
        val builder=if(Build.VERSION.SDK_INT >= 26) Notification.Builder(context,category)
            else legacyBuilder(context)
        val target=Intent(context,MainActivity::class.java).setAction("app.studyflow.mobile.WIDGET_OPEN")
            .setData(Uri.parse("studyflow://reminder-open/$id"))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            .putExtra("widgetOpen",event?.toString())
        val launch=PendingIntent.getActivity(context,0,target, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        return try {
            manager(context).notify(id,7001,builder.setSmallIcon(android.R.drawable.ic_popup_reminder)
                .setContentTitle(title).setContentText(body).setContentIntent(launch).setAutoCancel(true)
                .setStyle(Notification.BigTextStyle().bigText(body))
                .setOnlyAlertOnce(true).setVisibility(Notification.VISIBILITY_PRIVATE).build())
            postOutcome(context, kind, "submitted")
        } catch (_: RuntimeException) {
            postOutcome(context, kind, "error")
        }
    }

    @android.annotation.TargetApi(26)
    private fun channelId(context: Context, kind: String): String {
        val notifications = manager(context)
        val previousId = "studyflow.reminder.$kind"
        val previous = notifications.getNotificationChannel(previousId)
        if (previous != null && (previous.importance != NotificationManager.IMPORTANCE_DEFAULT ||
                previous.sound == null ||
                Build.VERSION.SDK_INT >= 29 && previous.hasUserSetImportance())) {
            return previousId
        }
        return "studyflow.reminder.alert.v2.$kind"
    }

    @android.annotation.TargetApi(26)
    private fun channel(context: Context, kind: String): String {
        val notifications = manager(context)
        val id = channelId(context, kind)
        if (notifications.getNotificationChannel(id) != null) return id
        val previous = notifications.getNotificationChannel("studyflow.reminder.$kind")
        val channel = NotificationChannel(id, kinds[kind] ?: "学序提醒", NotificationManager.IMPORTANCE_HIGH)
        if (previous != null) {
            channel.setSound(previous.sound, previous.audioAttributes)
            channel.enableVibration(previous.shouldVibrate())
            channel.vibrationPattern = previous.vibrationPattern
        }
        notifications.createNotificationChannel(channel)
        return id
    }

    @Suppress("DEPRECATION")
    private fun legacyBuilder(context: Context) = Notification.Builder(context)
        .setPriority(Notification.PRIORITY_HIGH)
        .setDefaults(Notification.DEFAULT_SOUND)
}

class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context,intent: Intent) {
        ReminderHost.receive(context,intent, hold = { goAsync() })
    }
}
