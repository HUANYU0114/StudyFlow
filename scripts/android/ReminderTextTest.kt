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
    check(course == ReminderText.Message("30 分钟后上课 · 模拟电子技术基础", "08:00 · 教西C1-204"))
    check(message("exam", "大学物理", delay = 310L) == ReminderText.Message("30 分钟后开考 · 大学物理", "08:00"))
    check(message("todo", "工程训练报告", 0).title == "现在截止 · 工程训练报告")
    check(message("todo", "工程训练报告", 0, 4 * minute) == ReminderText.Message("已截止 · 工程训练报告", "08:00 · 补发"))
    check(message("schedule", "图书馆自习", 10, ends = true).title == "10 分钟后结束 · 图书馆自习")
    check(message("schedule", "图书馆自习", 10).title == "10 分钟后开始 · 图书馆自习")
    check(message("schedule", offset = 0, ends = true, delay = minute).title.startsWith("已结束 · "))
    check(message("exam", delay = 4 * minute, recovered = true).title.startsWith("26 分钟后开考 · "))
    check(message(offset = 1440, milestone = "首次上课 · 教西C1-204").body == "1月2日 08:00 · 教西C1-204")
    check(message(offset = 0, milestone = "结课").title.startsWith("现在结课 · "))
    check(message(title = "恢复上课 · 物理", milestone = "恢复上课").title == "30 分钟后恢复上课 · 物理")
    check(message("todo", dateOnly = true).body == "1月2日")
    check(message("exam", location = " \r\n ").body == "08:00")
    check(message("todo", title = "体测\n报名").title == "30 分钟后截止 · 体测 报名")
    check(message("todo", title = "🌟".repeat(50)).title.endsWith("🌟…"))
    check(message(offset = 90).title.startsWith("1 小时 30 分钟后上课 · "))
    check(message(offset = 60).title.startsWith("1 小时后上课 · "))
    check(message(offset = 1440).title.startsWith("1 天后上课 · "))
    check(message(offset = 1, delay = 5000).title.startsWith("不到 1 分钟后上课 · "))
    println("PASS: 19 native reminder message checks")
}
