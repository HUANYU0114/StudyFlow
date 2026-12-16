package app.studyflow.mobile

// Allocation is based on the launcher's dp and the actual TextView metrics (px),
// never the grid label. Keep this independent of Android for JVM regression tests.
internal object WidgetPolicy {
    val modules = listOf("exam", "course", "schedule", "todo", "quote")

    fun order(keys: List<String>) = (keys.filter { it in modules } + modules).distinct()

    fun remap(stored: Map<Int, String>, old: IntArray, new: IntArray): Map<Int, String> {
        if (old.size != new.size) return stored
        val mapped = stored.toMutableMap()
        old.forEach { mapped.remove(it) }
        old.indices.forEach { i -> stored[old[i]]?.let { mapped[new[i]] = it } }
        return mapped
    }

    data class Profile(
        val columns: Int,
        val tight: Boolean,
        val details: Boolean,
        val titleSp: Float,
        val bodySp: Float,
        val labelSp: Float,
    )

    fun profile(width: Float, height: Float, factor: Float, fontScale: Float, detailed: Boolean, groups: Int): Profile {
        val scale = (factor * fontScale).coerceAtLeast(1f)
        val tight = width < 200 * scale || height < 124 * scale
        val wide = width >= 450 * scale && groups >= 2
        val spacious = !tight && height >= 280 && width >= 280
        return Profile(
            columns = if (wide) 2 else 1,
            tight = tight,
            details = detailed || height >= 215 * scale,
            titleSp = (if (tight) 11f else 13f) * factor,
            bodySp = (if (tight) 12f else if (spacious) 15f else 14f) * factor,
            labelSp = (if (spacious) 12f else 11f) * factor,
        )
    }

    data class Block(val heading: Int, val costs: List<Int>, val preferred: Int)
    data class Plan(val counts: List<Int>, val remaining: Int)

    // One row per section before filling spare space. The caller applies the
    // hard per-module limits before constructing a block, unlike old priorities.
    fun fit(groups: List<Block>, height: Int): Plan {
        var remaining = height.coerceAtLeast(0)
        val counts = MutableList(groups.size) { 0 }
        fun cost(i: Int) = groups[i].costs[counts[i]] + if (counts[i] == 0) groups[i].heading else 0
        while (remaining > 0) {
            val eligible = groups.indices.filter { counts[it] < groups[it].costs.size && cost(it) <= remaining }
            val next = eligible.firstOrNull { counts[it] == 0 }
                ?: eligible.filter { counts[it] < groups[it].preferred }.minByOrNull { counts[it] }
                ?: eligible.minByOrNull { counts[it] }
                ?: break
            remaining -= cost(next)
            counts[next]++
        }
        return Plan(counts, remaining)
    }

    // Read down the first column then the second. Keep sections intact.
    fun columns(groups: List<Block>, height: Int, count: Int): List<IntRange> {
        if (count < 2 || groups.size < 2) return listOf(groups.indices)
        fun score(range: IntRange): Int {
            val plan = fit(groups.slice(range), height)
            return plan.counts.count { it > 0 } * 100 + plan.counts.sum()
        }
        val split = (1 until groups.size).maxBy { score(0 until it) + score(it until groups.size) }
        return listOf(0 until split, split until groups.size)
    }
}
