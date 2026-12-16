package app.studyflow.mobile

import java.util.TimeZone

// JVM-only companion to test/reminder_message_test.dart.
fun main() {
    val zone = TimeZone.getTimeZone("GMT+08:00")
    val minute = 60_000L
    val event = 1_767_312_000_000L // 2026-01-02 08:00, UTC+8
    fun message(kind: String = "course", title: String = "模拟电子技术基础",
                offset: Int = 30, delay: Long = 0L, milestone: String = "",
                location: String = "", ends: Boolean = false,
                dateOnly: Boolean = false, recovered: Boolean = false): ReminderText.Message {
        val at = event - offset * minute
        return ReminderText.format(kind, title, at, if (milestone == "结课") event + 5 * minute else event,
            at + delay, location, milestone, ends, dateOnly, recovered, zone)
    }
    val course = message(location = " 教西C1-204 ")
    check(course.title == "课程 · 模拟电子技术基础")
    check(course.body == "30 分钟后开始（08:00） · 教西C1-204")
    check(message("exam", "大学物理", delay = 310L).body == "30 分钟后开考（08:00）")
    check(message("todo", "工程训练报告", 0).body == "现在截止（08:00）")
    check(message("todo", "工程训练报告", 0, 4 * minute).body == "补发 · 已于 08:00 截止")
    check(message("schedule", "图书馆自习", 10, ends = true).body == "10 分钟后结束（08:00）")
    check(message("schedule", "图书馆自习", 10).body == "10 分钟后开始（08:00）")
    check(message("schedule", offset = 0, ends = true, delay = minute).body == "补发 · 已于 08:00 结束")
    check(message("exam", offset = 30, delay = 4 * minute, recovered = true).body ==
        "补发 · 26 分钟后开考（08:00）")
    check(message(offset = 1440, milestone = "首次上课 · 教西C1-204").body ==
        "将于 1月2日 08:00 首次上课 · 教西C1-204")
    check(message(offset = 0, milestone = "结课").body == "现在结课（08:00）")
    check(message(title = "恢复上课 · 物理", milestone = "恢复上课").title == "课程 · 物理")
    check(message("todo", dateOnly = true).body == "1月2日截止")
    check(message("exam", location = " \r\n ").body == "30 分钟后开考（08:00）")
    check(message("todo", title = "体测\n报名").title == "待办 · 体测 报名")
    check(message("todo", title = "🌟".repeat(50)).title.endsWith("🌟…"))
    println("PASS: 16 native reminder message checks")
}
