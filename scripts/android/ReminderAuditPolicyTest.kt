package app.studyflow.mobile

import app.studyflow.mobile.ReminderAuditPolicy.Action

// Run as a plain Kotlin program together with ReminderAuditPolicy.kt.
fun main() {
    val minute = ReminderAuditPolicy.MINUTE
    val at = 600 * minute
    fun decide(now: Long, sent: Boolean = false, repair: Boolean = false, event: Long = at) =
        ReminderAuditPolicy.action(now, at, event, sent, repair)
    check(decide(at - 1) == Action.ARM)
    check(decide(at) == Action.DELIVER)
    check(decide(at, sent = true, repair = true) == Action.IGNORE)
    check(decide(at + 30 * minute - 1) == Action.DELIVER)
    check(decide(at + 30 * minute) == Action.EXPIRE)
    check(decide(at + 29 * minute, event = at - minute) == Action.EXPIRE)
    check(decide(at - 361 * minute) == Action.IGNORE)
    check(decide(at - 360 * minute) == Action.ARM)
    check(decide(at - 361 * minute, repair = true) == Action.ARM)
    check(ReminderAuditPolicy.checkAt(at, at - minute, 0) == at + 4 * minute)
    check(ReminderAuditPolicy.checkAt(at, at, at - minute) == at + 14 * minute)
    check(ReminderAuditPolicy.checkAt(at, at + 6 * minute, 0) == null)
    check(ReminderAuditPolicy.checkAt(at, at - minute, at + minute) == at + 4 * minute)
    check(ReminderAuditPolicy.checkAt(at, at + 16 * minute, at + 15 * minute) == null)
    println("PASS: 14 native reminder policy checks")
}
