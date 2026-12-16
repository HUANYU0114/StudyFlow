package app.studyflow.mobile

// JVM regression for launcher size changes and ID restoration. No device required.
fun main() {
    val old = mapOf(1 to "exam", 2 to "todo", 9 to "other")
    check(WidgetPolicy.remap(old, intArrayOf(1, 2), intArrayOf(2, 1)) ==
        mapOf(1 to "todo", 2 to "exam", 9 to "other"))
    check(WidgetPolicy.remap(old, intArrayOf(1), intArrayOf()) == old)
    check(WidgetPolicy.order(listOf("todo", "todo", "unknown")) ==
        listOf("todo", "exam", "course", "schedule", "quote"))
    val blocks = (1..4).map { WidgetPolicy.Block(20, listOf(32, 46, 28), 2) }
    var cases = 0
    for (w in listOf(132, 180, 240, 450, 720)) {
        for (h in listOf(96, 128, 248, 420, 710)) {
            for (scale in listOf(1f, 1.5f, 2f)) {
                val profile = WidgetPolicy.profile(w.toFloat(), h.toFloat(), 1f, scale, false, 4)
                check(profile.columns == if (w >= 450 * scale) 2 else 1)
                val columns = WidgetPolicy.columns(blocks, h, profile.columns)
                check(columns.flatMap { it.toList() } == blocks.indices.toList())
                for (column in columns) {
                    val groups = blocks.slice(column)
                    val plan = WidgetPolicy.fit(groups, h)
                    val used = groups.indices.sumOf { i ->
                        val n = plan.counts[i]
                        check(n in 0..groups[i].costs.size)
                        if (n == 0) 0 else groups[i].heading + groups[i].costs.take(n).sum()
                    }
                    check(used <= h && h - used == plan.remaining)
                }
                cases++
            }
        }
    }
    println("WidgetPolicy PASS: $cases size/font combinations, order and ID remapping")
}
