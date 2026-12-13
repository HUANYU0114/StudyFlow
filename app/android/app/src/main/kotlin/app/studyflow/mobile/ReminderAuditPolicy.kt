package app.studyflow.mobile

// Android-free so that the same boundary rules can be exercised on a host JVM.
internal object ReminderAuditPolicy {
    const val MINUTE = 60_000L
    const val LATE = 30 * MINUTE
    const val MAX_RECOVERY = 3
    private const val REARM_AHEAD = 6 * 60 * MINUTE
    private const val CHECK_DELAY = 4 * MINUTE
    private const val CHECK_INTERVAL = 15 * MINUTE

    enum class Action { IGNORE, EXPIRE, DELIVER, ARM }

    fun action(now: Long, at: Long, event: Long, sent: Boolean, repair: Boolean): Action = when {
        sent -> Action.IGNORE
        now >= minOf(at, event) + LATE -> Action.EXPIRE
        now >= at -> Action.DELIVER
        repair || at - now <= REARM_AHEAD -> Action.ARM
        else -> Action.IGNORE
    }

    // One shared, best-effort check, only if the earliest outstanding alarm
    // still has a useful recovery window. No polling between reminders.
    fun checkAt(at: Long, now: Long, lastRun: Long): Long? {
        val throttle = if (lastRun in 1L..now) lastRun + CHECK_INTERVAL else now
        val whenDue = maxOf(at + CHECK_DELAY, throttle)
        return whenDue.takeIf { it > now && it < at + LATE }
    }
}
