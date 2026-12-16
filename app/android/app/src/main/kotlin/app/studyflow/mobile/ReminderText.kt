package app.studyflow.mobile

import java.util.Calendar
import java.util.Locale
import java.util.TimeZone

// Keep this Android-free and in sync with Dart ReminderMessage. A receiver
// must render an older payload as well, before the Flutter planner has run.
internal object ReminderText {
    private const val MINUTE = 60_000L
    private val controls = Regex("[\\x00-\\x20\\x7f\\u2028\\u2029]+")
    private fun clean(raw: String, max: Int): String {
        val value = raw.replace(controls, " ").trim()
        if (value.length <= max) return value
        val last = if (value[max - 2].isHighSurrogate()) max - 2 else max - 1
        return value.take(last) + "…"
    }

    data class Message(val title: String, val body: String)

    fun format(kind: String, title: String, at: Long, event: Long, now: Long,
               location: String = "", milestone: String = "", ends: Boolean = false,
               dateOnly: Boolean = false, recovery: Boolean = false,
               zone: TimeZone = TimeZone.getDefault()): Message {
        val label = when (kind) {
            "course" -> "课程"
            "exam" -> "考试"
            "todo" -> "待办"
            else -> "日程"
        }
        val reason = milestone.substringBefore(" · ")
        val action = when {
            reason in listOf("首次上课", "恢复上课", "结课") -> reason
            kind == "todo" -> "截止"
            kind == "exam" -> "开考"
            kind == "schedule" && ends -> "结束"
            else -> "开始"
        }
        val name = clean(if (reason.isEmpty()) title else title.removePrefix("$reason · "), 76)
        val room = clean(location.ifBlank { milestone.substringAfter(" · ", "") }, 36)
        // Course completion in 10001 uses event for expiry (+5 min), at for display.
        val instant = if (reason == "结课") at else event
        val day = Calendar.getInstance(zone).apply { timeInMillis = instant }
        val today = Calendar.getInstance(zone).apply { timeInMillis = now }
        val sameDay = day[Calendar.YEAR] == today[Calendar.YEAR] &&
            day[Calendar.DAY_OF_YEAR] == today[Calendar.DAY_OF_YEAR]
        val date = "${day[Calendar.MONTH] + 1}月${day[Calendar.DAY_OF_MONTH]}日"
        val clock = String.format(Locale.ROOT, "%02d:%02d", day[Calendar.HOUR_OF_DAY], day[Calendar.MINUTE])
        val time = if (sameDay) clock else "$date $clock"
        val delta = instant - now
        val late = recovery || now - at >= MINUTE
        val body = when {
            dateOnly -> "$date$action"
            delta <= -MINUTE || (late && delta < 0) -> "已于 $time $action"
            delta <= 0 -> "现在$action（$time）"
            delta < MINUTE -> "不到 1 分钟后$action（$time）"
            delta <= 60 * MINUTE -> "${(delta + MINUTE - 1) / MINUTE} 分钟后$action（$time）"
            else -> "将于 $time $action"
        }
        return Message(
            if (name.isEmpty()) label else "$label · $name",
            (if (late) "补发 · " else "") + body + (if (room.isEmpty()) "" else " · $room"),
        )
    }
}
