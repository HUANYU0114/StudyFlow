package app.studyflow.mobile

import android.app.ActivityManager
import android.app.AlarmManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.os.Build
import android.util.SizeF
import android.util.TypedValue
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import android.os.Bundle
import android.view.View
import android.widget.*
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import java.util.UUID

class CompactStudyWidget : AppWidgetProvider() {
    override fun onUpdate(c: Context, m: AppWidgetManager, ids: IntArray) =
        StudyWidget.update(c)
    override fun onAppWidgetOptionsChanged(c: Context, m: AppWidgetManager, id: Int, options: Bundle) =
        StudyWidget.resize(c, id, options)
    override fun onRestored(c: Context, old: IntArray, new: IntArray) =
        StudyWidget.restore(c, old, new)
    override fun onDeleted(c: Context, ids: IntArray) = StudyWidget.remove(c, ids)
    override fun onReceive(c: Context, i: Intent) {
        super.onReceive(c, i)
        StudyWidget.receive(c, i)
    }
}

class DetailedStudyWidget : AppWidgetProvider() {
    override fun onUpdate(c: Context, m: AppWidgetManager, ids: IntArray) =
        StudyWidget.update(c)
    override fun onAppWidgetOptionsChanged(c: Context, m: AppWidgetManager, id: Int, options: Bundle) =
        StudyWidget.resize(c, id, options)
    override fun onRestored(c: Context, old: IntArray, new: IntArray) =
        StudyWidget.restore(c, old, new)
    override fun onDeleted(c: Context, ids: IntArray) = StudyWidget.remove(c, ids)
    override fun onReceive(c: Context, i: Intent) {
        super.onReceive(c, i)
        StudyWidget.receive(c, i)
    }
}

internal object StudyWidget {
    const val JOB = 6001
    const val CLICK = "app.studyflow.mobile.WIDGET_CLICK"
    const val REFRESH = "app.studyflow.mobile.WIDGET_REFRESH"
    private const val COUNTDOWN_BOUNDARY = "app.studyflow.mobile.WIDGET_COUNTDOWN_BOUNDARY"
    private const val COUNTDOWN_STEP_MS = 5 * 60_000L
    private const val COUNTDOWN_WINDOW_MS = 60 * 60_000L
    const val CHANNEL = "app.studyflow.mobile/widget"
    var openItem: String? = null
    private fun prefs(c: Context) = c.getSharedPreferences("studyflow-widget", Context.MODE_PRIVATE)

    fun bind(c: Context, messenger: BinaryMessenger): MethodChannel =
        MethodChannel(messenger, CHANNEL).apply {
            setMethodCallHandler { call, reply ->
                when (call.method) {
                    "active" -> reply.success(instances(c).isNotEmpty())
                    "pending" -> reply.success(prefs(c).getString("pending", "[]"))
                    "ack" -> {
                        val done = (call.arguments as? List<*>)?.toSet() ?: emptySet<Any>()
                        val current = pending(c)
                        val kept = JSONArray()
                        for (i in 0 until current.length()) {
                            val action = current.optJSONObject(i) ?: continue
                            if (action.optString("actionId") !in done) kept.put(action)
                        }
                        prefs(c).edit().putString("pending", kept.toString()).commit()
                        render(c)
                        reply.success(null)
                    }
                    "publish" -> {
                        val snapshot = call.arguments as? String
                        if (snapshot != null && snapshot.length <= 2 * 1024 * 1024) {
                            prefs(c).edit().putString("feed", snapshot).apply()
                            render(c)
                        }
                        reply.success(null)
                    }
                    "takeOpen" -> {
                        val target = openItem
                        openItem = null
                        reply.success(target)
                    }
                    "settings" -> {
                        val intent = Intent(c, StudyWidgetSettings::class.java)
                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        c.startActivity(intent)
                        reply.success(null)
                    }
                    else -> reply.notImplemented()
                }
            }
        }

    private fun pending(c: Context) = try {
        JSONArray(prefs(c).getString("pending","[]"))
    } catch (_: Exception) { JSONArray() }

    fun instances(c: Context): List<Pair<Int, Boolean>> {
        val m = AppWidgetManager.getInstance(c)
        return listOf(CompactStudyWidget::class.java to false, DetailedStudyWidget::class.java to true)
            .flatMap { (type, detailed) ->
                m.getAppWidgetIds(ComponentName(c, type)).map { it to detailed }
            }
    }

    // Reuse the last published snapshot on every drag. A resize must not
    // schedule a new background job or disturb another instance's alarms.
    fun resize(c: Context, id: Int, options: Bundle) {
        val detailed = instances(c).firstOrNull { it.first == id }?.second ?: return
        renderOne(c, id, detailed, options, document(c), System.currentTimeMillis())
    }

    fun restore(c: Context, old: IntArray, new: IntArray) {
        if (old.size != new.size) return
        val source = prefs(c)
        val stored = old.asSequence().mapNotNull { id -> source.getString("style.$id", null)?.let { id to it } }.toMap()
        val editor = source.edit()
        old.forEach { editor.remove("style.$it") }
        WidgetPolicy.remap(stored, old, new).forEach { (id, value) -> editor.putString("style.$id", value) }
        editor.apply()
    }

    fun update(c: Context) {
        render(c)
        schedule(c)
    }

    fun schedule(c: Context) {
        if (instances(c).isEmpty()) return
        val scheduler = c.getSystemService(JobScheduler::class.java)
        if (scheduler.getPendingJob(JOB) != null) return
        scheduler.schedule(JobInfo.Builder(JOB, ComponentName(c, SyncJobService::class.java))
            .setMinimumLatency(1000L).setOverrideDeadline(45_000L).build())
    }

    fun remove(c: Context, ids: IntArray) {
        val editor = prefs(c).edit()
        ids.forEach { editor.remove("style.$it") }
        editor.apply()
        if (instances(c).none { it.first !in ids }) {
            val alarm = c.getSystemService(AlarmManager::class.java)
            alarm.cancel(alarmSender(c, REFRESH, 6001))
            alarm.cancel(alarmSender(c, COUNTDOWN_BOUNDARY, 6002))
            alarm.cancel(alarmSender(c, COUNTDOWN_BOUNDARY, 6003))
        }
    }

    fun receive(c: Context, i: Intent) {
        when (i.action) {
            Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED, Intent.ACTION_TIME_CHANGED,
            Intent.ACTION_TIMEZONE_CHANGED, REFRESH -> update(c)
            COUNTDOWN_BOUNDARY, AlarmManager.ACTION_SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED -> render(c)
            CLICK -> {
                val source = i.getStringExtra("item") ?: return
                val revision = i.getIntExtra("revision", -1)
                if (revision < 1) return
                val queue = pending(c)
                if (queue.length() >= 32) {
                    Toast.makeText(c,"待确认操作较多，请打开学序处理",Toast.LENGTH_SHORT).show()
                    return
                }
                queue.put(JSONObject().put("v",1).put("type","toggleTodo")
                    .put("actionId",UUID.randomUUID().toString()).put("itemId",source)
                    .put("occurrenceKey",i.getStringExtra("occurrence"))
                    .put("desired",true).put("expectedRevision",revision))
                prefs(c).edit().putString("pending",queue.toString()).commit()
                schedule(c)
            }
        }
    }

    fun style(c: Context, id: Int): JSONObject = try {
        JSONObject(prefs(c).getString("style.$id", "{}") ?: "{}")
    } catch (_: Exception) { JSONObject() }

    fun saveStyle(c: Context, id: Int, style: JSONObject) {
        prefs(c).edit().putString("style.$id",style.toString()).apply()
        update(c)
    }

    private fun minimumSize(options: Bundle, detailed: Boolean) = SizeF(
        options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH).takeIf { it > 0 }
            ?.toFloat() ?: 240f,
        options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT).takeIf { it > 0 }
            ?.toFloat() ?: if (detailed) 255f else 134f,
    )

    private fun launcherSizes(options: Bundle): List<SizeF> =
        if (Build.VERSION.SDK_INT >= 31) {
            @Suppress("DEPRECATION")
            options.getParcelableArrayList<SizeF>(AppWidgetManager.OPTION_APPWIDGET_SIZES)
                .orEmpty().filter { it.width > 0 && it.height > 0 }.distinct()
        } else emptyList()

    private fun fontFactor(style: JSONObject): Float =
        style.optInt("fontPercent", 100).coerceIn(85, 130) / 100f

    internal enum class Section(val key: String, val feedKey: String, val title: String, val ink: Int) {
        EXAM("exam", "exams", "考试", 0xffc34d68.toInt()),
        COURSE("course", "schedules", "课程", 0xff9174d4.toInt()),
        SCHEDULE("schedule", "schedules", "日程", 0xff9174d4.toInt()),
        TODO("todo", "todos", "待办", 0xff398a79.toInt()),
    }

    private data class SectionRows(
        val section: Section, val rows: List<JSONObject>, val preferred: Int,
        val title: String, val total: Int,
    )

    fun order(style: JSONObject): List<String> {
        val keys = style.optJSONArray("order") ?: return WidgetPolicy.modules
        return WidgetPolicy.order(List(keys.length()) { keys.optString(it) })
    }

    // Existing users configured one mixed schedule section and a priority
    // count, not a hard cap. Preserve it until they opt into module editing.
    fun legacy(style: JSONObject) = style.length() > 0 && !style.has("order") && !style.has("version")

    private fun sections(feed: JSONObject, style: JSONObject, now: Long): List<SectionRows> {
        val mixed = legacy(style)
        return order(style).mapNotNull { key ->
            val section = Section.entries.firstOrNull { it.key == key } ?: return@mapNotNull null
            if (mixed && section == Section.COURSE) return@mapNotNull null
            if (!style.optBoolean("show-$key", true)) return@mapNotNull null
            val items = feed.optJSONArray(section.feedKey) ?: return@mapNotNull null
            val rows = (0 until items.length()).mapNotNull(items::optJSONObject).filter { row ->
                val expires = row.optLong("expiresAtUtcMs", row.optLong("endsAtUtcMs"))
                if (expires > 0 && expires <= now) return@filter false
                // v10001 emitted an instanceId for personal events too. Old
                // snapshots stay in the mixed section until the next publish.
                when (section) {
                    Section.COURSE -> row.optBoolean("isCourse")
                    Section.SCHEDULE -> mixed || !row.optBoolean("isCourse")
                    else -> true
                }
            }
            if (rows.isEmpty()) return@mapNotNull null
            val title = when {
                section != Section.SCHEDULE -> section.title
                rows.all { it.optBoolean("isCourse") } -> "课程"
                rows.any { !it.has("isCourse") || it.optBoolean("isCourse") } -> "课程与日程"
                else -> section.title
            }
            val preferred = style.optInt(key, 2).coerceIn(1, 6)
            val limit = if (mixed) 24 else style.optInt("max-$key", 6).coerceIn(1, 10)
            SectionRows(section, rows.take(limit), preferred, title, rows.size)
        }
    }

    // Use the same font metrics as the one-line TextViews (including nonlinear
    // SP scaling). Budget in physical pixels to match the launcher's rounding.
    private fun lineHeight(c: Context, sp: Float): Int = TextView(c).apply {
        includeFontPadding = false
        setTextSize(TypedValue.COMPLEX_UNIT_SP, sp)
    }.lineHeight

    // Size is expressed in dp. The bitmap uses one pixel per logical dp at
    // typical launcher sizes, keeping corner radii proportional on any density.
    private fun background(size: SizeF, radiusDp: Int, color: Int): Bitmap {
        val scale = min(1f, 240f / maxOf(size.width, size.height))
        val width = (size.width * scale).roundToInt().coerceAtLeast(1)
        val height = (size.height * scale).roundToInt().coerceAtLeast(1)
        val radius = min(radiusDp * scale, min(width, height) / 4f)
        return Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).also { bitmap ->
            Canvas(bitmap).drawRoundRect(0f, 0f, width.toFloat(), height.toFloat(), radius, radius,
                Paint(Paint.ANTI_ALIAS_FLAG).apply { this.color = color })
        }
    }

    private fun luminance(color: Int): Double {
        fun channel(value: Int): Double {
            val linear = value / 255.0
            return if (linear <= .04045) linear / 12.92 else ((linear + .055) / 1.055).pow(2.4)
        }
        return .2126 * channel(Color.red(color)) + .7152 * channel(Color.green(color)) +
            .0722 * channel(Color.blue(color))
    }

    private fun contrast(first: Double, second: Double): Double =
        (maxOf(first, second) + .05) / (minOf(first, second) + .05)

    private fun mixColor(base: Int, tint: Int, weight: Float): Int {
        fun tone(start: Int, end: Int) = (start + (end - start) * weight).roundToInt()
        return Color.rgb(
            tone(Color.red(base), Color.red(tint)),
            tone(Color.green(base), Color.green(tint)),
            tone(Color.blue(base), Color.blue(tint)),
        )
    }

    private fun courseSurface(background: Int, accent: Int): Int {
        val base = luminance(background)
        val tinted = mixColor(background, accent, .46f)
        if (contrast(base, luminance(tinted)) >= 1.28) return tinted
        val shade = if (base >= .32) Color.BLACK else Color.WHITE
        for (step in 1..8) {
            val candidate = mixColor(tinted, shade, step * .04f)
            if (contrast(base, luminance(candidate)) >= 1.28) return candidate
        }
        return mixColor(tinted, shade, .32f)
    }

    private fun readableInk(preferred: Int, background: Int): Int {
        val base = luminance(background) + .05
        val ink = luminance(preferred) + .05
        if (maxOf(base, ink) / minOf(base, ink) >= 4.5) return preferred or 0xff000000.toInt()
        return if (base / .05 >= 1.05 / base) Color.BLACK else Color.WHITE
    }

    private fun alarmSender(c: Context, action: String, request: Int) =
        PendingIntent.getBroadcast(c, request,
            Intent(c, CompactStudyWidget::class.java).setAction(action),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)

    private fun scheduleExamRefresh(c: Context, feed: JSONObject, now: Long, exact: Boolean) {
        val alarm = c.getSystemService(AlarmManager::class.java)
        val sender = alarmSender(c, COUNTDOWN_BOUNDARY, 6002)
        val awakeSender = alarmSender(c, COUNTDOWN_BOUNDARY, 6003)
        val exams = feed.optJSONArray("exams")
        var startBoundary = Long.MAX_VALUE
        var nextCountdown = Long.MAX_VALUE
        for (index in 0 until (exams?.length() ?: 0)) {
            val start = exams?.optJSONObject(index)?.optLong("startsAtUtcMs") ?: continue
            if (start <= now) continue
            val remaining = start - now
            val nextDisplay = if (remaining > COUNTDOWN_WINDOW_MS) start - COUNTDOWN_WINDOW_MS
                else start - ((remaining - 1) / COUNTDOWN_STEP_MS) * COUNTDOWN_STEP_MS
            startBoundary = minOf(startBoundary, start)
            nextCountdown = minOf(nextCountdown, nextDisplay)
        }
        val midnight = Calendar.getInstance().apply {
            timeInMillis = now
            add(Calendar.DAY_OF_YEAR, 1)
            set(Calendar.HOUR_OF_DAY, 0)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }.timeInMillis
        val next = minOf(nextCountdown, midnight)
        if (exact && next == startBoundary) {
            try {
                // Prefer an exact delivery outside the allow-while-idle quota while awake.
                // The wakeup alarm covers idle; intermediate updates do not wake the device.
                alarm.setExact(AlarmManager.RTC, next, awakeSender)
                alarm.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, next, sender)
                return
            } catch (_: SecurityException) {
                // Permission can be revoked between checking and setting the alarm.
            }
        }
        alarm.cancel(awakeSender)
        alarm.set(AlarmManager.RTC, next, sender)
    }

    fun render(c: Context) {
        val ids = instances(c)
        if (ids.isEmpty()) return
        val doc = document(c)
        val feed = doc.optJSONObject("feed") ?: JSONObject()
        val m = AppWidgetManager.getInstance(c)
        val now = System.currentTimeMillis()
        val alarm = c.getSystemService(AlarmManager::class.java)
        val restricted = Build.VERSION.SDK_INT >= 28 &&
            c.getSystemService(ActivityManager::class.java).isBackgroundRestricted
        scheduleExamRefresh(c, feed, now,
            !restricted && (Build.VERSION.SDK_INT < 31 || alarm.canScheduleExactAlarms()))
        val boundary = feed.optLong("nextRecomputeAtUtcMs", 0)
        val refresh = alarmSender(c, REFRESH, 6001)
        if (boundary > now) alarm.set(AlarmManager.RTC, boundary, refresh)
        else alarm.cancel(refresh)
        for ((id, detailed) in ids) {
            renderOne(c, id, detailed, m.getAppWidgetOptions(id), doc, now)
        }
    }

    private fun document(c: Context) = try {
        JSONObject(prefs(c).getString("feed", "{}") ?: "{}")
    } catch (_: Exception) { JSONObject() }

    private fun sizes(options: Bundle, detailed: Boolean): List<SizeF> {
        val reported = launcherSizes(options)
        // Bound the bitmap and parcel budget on hosts reporting many sizes.
        if (reported.size in 1..4) return reported
        val min = minimumSize(options, detailed)
        val w = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH).toFloat()
        val h = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT).toFloat()
        if (w <= 0 || h <= 0) return listOf(min)
        return listOf(SizeF(w, min.height), SizeF(min.width, h)).distinct()
    }

    private fun renderOne(c: Context, id: Int, detailed: Boolean, options: Bundle, doc: JSONObject, now: Long) {
        val style = style(c, id)
        val optionsDp = sizes(options, detailed)
        fun layout(size: SizeF) = layout(c, id, detailed, size, style, doc, now)
        val views = when {
            optionsDp.size == 1 -> layout(optionsDp.first())
            Build.VERSION.SDK_INT >= 31 && launcherSizes(options).size in 2..4 ->
                RemoteViews(optionsDp.associateWith(::layout))
            else -> RemoteViews(layout(optionsDp.first()), layout(optionsDp.last()))
        }
        AppWidgetManager.getInstance(c).updateAppWidget(id, views)
    }

    fun preview(c: Context, id: Int, style: JSONObject): Pair<SizeF, RemoteViews>? {
        val info = AppWidgetManager.getInstance(c).getAppWidgetInfo(id) ?: return null
        val detailed = info.provider.className == DetailedStudyWidget::class.java.name
        val options = AppWidgetManager.getInstance(c).getAppWidgetOptions(id)
        val candidates = sizes(options, detailed)
        val portrait = c.resources.configuration.orientation != Configuration.ORIENTATION_LANDSCAPE
        val size = if (portrait) candidates.minBy { it.width / it.height }
            else candidates.maxBy { it.width / it.height }
        val doc = document(c)
        return size to layout(c, id, detailed, size, style, doc, System.currentTimeMillis(), preview = true)
    }

    private fun layout(
        c: Context, id: Int, detailed: Boolean, size: SizeF, style: JSONObject,
        doc: JSONObject, now: Long, preview: Boolean = false,
    ): RemoteViews {
        val dark = when (style.optInt("theme")) {
            1 -> false
            2 -> true
            else -> c.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK ==
                Configuration.UI_MODE_NIGHT_YES
        }
        val feed = doc.optJSONObject("feed") ?: JSONObject()
        val factor = fontFactor(style)
        val bg = style.optInt("background", if (dark) 0xff241e32.toInt() else 0xfff5f0fc.toInt())
        val alpha = style.optInt("opacity", 95).coerceIn(0, 100) * 255 / 100
        val preferredInk = style.optInt("ink", if (dark) Color.WHITE else 0xff262742.toInt())
        val foreground = if (style.optBoolean("autoContrast", true)) readableInk(preferredInk, bg)
            else preferredInk or 0xff000000.toInt()
        val views = RemoteViews(c.packageName, if (detailed) R.layout.study_widget_detail else R.layout.study_widget)
        views.setImageViewBitmap(R.id.widget_background, background(
            size, style.optInt("radius", 16).coerceIn(0, 32), (bg and 0x00ffffff) or (alpha shl 24),
        ))
        val groups = sections(feed, style, now)
        val profile = WidgetPolicy.profile(size.width, size.height, factor,
            c.resources.configuration.fontScale, detailed, groups.size)
        val dateLabel = format(now, "M月d日")
        views.setTextViewText(R.id.widget_title, if (profile.tight) dateLabel else "学序   ·   $dateLabel")
        views.setTextColor(R.id.widget_title, readableInk(
            if (dark) 0xffdac8ff.toInt() else 0xff5e427d.toInt(), bg,
        ))
        views.setTextColor(R.id.widget_footer,foreground)
        views.setTextViewTextSize(R.id.widget_title, TypedValue.COMPLEX_UNIT_SP, profile.titleSp)
        views.setTextViewTextSize(R.id.widget_footer, TypedValue.COMPLEX_UNIT_SP, 10 * factor)
        if (!preview) views.setOnClickPendingIntent(R.id.widget_title, open(c,id,"calendar",null))
        views.removeAllViews(R.id.widget_rows)
        fun dp(dp: Float): Int = (dp * c.resources.displayMetrics.density).roundToInt()
        val total = groups.sumOf { it.total }
        val stale = feed.optLong("validUntilUtcMs", 0) <= now
        val statusLabel = when {
            stale -> if (profile.tight) "打开学序刷新" else "等待刷新 · 打开学序"
            pending(c).length() > 0 -> "待办更新中"
            total == 0 && !style.optBoolean("show-quote", true) -> "暂无事项"
            else -> ""
        }
        val rowSp = profile.bodySp
        val detailSp = profile.labelSp
        val headingSp = profile.labelSp
        val headingHeight = if (profile.tight) 0 else lineHeight(c, headingSp) + dp(2f)
        val rowLine = lineHeight(c, rowSp)
        val detailLine = lineHeight(c, detailSp)
        val rowHeight = maxOf(dp(24f), maxOf(rowLine, detailLine) + 2 * dp(2f))
        val footerHeight = maxOf(dp(12f), lineHeight(c, 10 * factor))
        val bodyHeight = dp(size.height) - 2 * dp(5f) - maxOf(dp(18f), lineHeight(c, profile.titleSp))
        val titlePaint = TextView(c).apply {
            setTextSize(TypedValue.COMPLEX_UNIT_SP, rowSp)
            setTypeface(typeface, android.graphics.Typeface.BOLD)
        }.paint
        val detailPaint = TextView(c).apply {
            setTextSize(TypedValue.COMPLEX_UNIT_SP, detailSp)
        }.paint
        val twoColumns = profile.columns == 2
        views.removeAllViews(R.id.widget_rows_other)
        views.setViewVisibility(R.id.widget_rows_other, if (twoColumns) View.VISIBLE else View.GONE)
        val gap = if (twoColumns) dp(6f) else 0
        views.setViewPadding(R.id.widget_rows, 0, 0, gap, 0)
        views.setViewPadding(R.id.widget_rows_other, gap, 0, 0, 0)
        val width = (dp(size.width) - 2 * dp(10f)) / profile.columns - gap
        val examWidth = width - 2 * dp(5f)
        fun titleLines(slot: JSONObject) =
            if (!profile.tight && titlePaint.measureText(slot.optString("title")) > examWidth) 2 else 1
        fun examHeight(slot: JSONObject) =
            rowLine * titleLines(slot) + detailLine + 2 * dp(3f) + 2
        val blocks = groups.map { group ->
            if (group.section == Section.EXAM) WidgetPolicy.Block(0, group.rows.map(::examHeight), group.preferred)
            else WidgetPolicy.Block(headingHeight, List(group.rows.size) { rowHeight }, group.preferred)
        }
        val columns = WidgetPolicy.columns(blocks, bodyHeight, profile.columns)
        fun plan(height: Int) = columns.map { WidgetPolicy.fit(blocks.slice(it), height) }
        val full = plan(bodyHeight)
        val needFooter = statusLabel.isNotEmpty() || full.sumOf { it.counts.sum() } < total
        val reduced = if (needFooter) plan(bodyHeight - footerHeight) else full
        // Never evict the only useful row for a count.
        val footer = needFooter && (total == 0 || reduced.any { it.counts.sum() > 0 } || full.all { it.counts.sum() == 0 })
        val plans = if (footer) reduced else full
        val extra = total - plans.sumOf { it.counts.sum() }
        val order = order(style)
        val quoteIndex = order.indexOf("quote")
        val quoteColumn = columns.indexOfFirst { column ->
            column.any { order.indexOf(groups[it].section.key) > quoteIndex }
        }.takeIf { it >= 0 } ?: columns.lastIndex
        var hasQuote = false
        for ((column, indices) in columns.withIndex()) {
            val container = if (column == 0) R.id.widget_rows else R.id.widget_rows_other
            val plan = plans[column]
            var remaining = plan.remaining
            val content = indices.mapNotNull { i ->
                val rows = groups[i].rows.take(plan.counts[i - indices.first])
                if (rows.isEmpty()) null else groups[i].copy(rows = rows)
            }
            val details = mutableSetOf<JSONObject>()
            for (group in content) {
                if (!profile.details || group.section == Section.EXAM) continue
                for (slot in group.rows) {
                    if (remaining >= detailLine && slot.optString("location").isNotBlank()) {
                        details.add(slot)
                        remaining -= detailLine
                    }
                }
            }
            fun statement() {
                if (hasQuote || column != quoteColumn || !style.optBoolean("show-quote", true) ||
                    stale || extra > 0 || remaining < detailLine + 2 * dp(4f)) return
                val phrases = doc.optJSONArray("statements") ?: return
                val useTitle = total == 0 && remaining >= 2 * rowLine + 2 * dp(4f)
                val paint = if (useTitle) titlePaint else detailPaint
                val lines = if (remaining >= 2 * (if (useTitle) rowLine else detailLine) + 2 * dp(4f)) 2 else 1
                val candidates = List(phrases.length()) { phrases.optString(it) }.filter(String::isNotBlank)
                val text = candidates.firstOrNull { paint.measureText(it) <= width }
                    ?: candidates.firstOrNull { lines > 1 && paint.measureText(it) <= width * 1.75f }
                    ?: return
                val quote = RemoteViews(c.packageName, R.layout.study_widget_quote)
                quote.setTextViewText(R.id.widget_quote, text)
                quote.setInt(R.id.widget_quote, "setMaxLines", lines)
                quote.setTextColor(R.id.widget_quote, readableInk(mixColor(foreground, bg, .25f), bg))
                quote.setTextViewTextSize(R.id.widget_quote, TypedValue.COMPLEX_UNIT_SP, if (useTitle) rowSp else detailSp)
                if (!preview) quote.setOnClickPendingIntent(R.id.widget_quote, open(c,id,"calendar",null))
                views.addView(container, quote)
                hasQuote = true
            }
            for ((section, rows, _, title) in content) {
                if (order.indexOf(section.key) > quoteIndex) statement()
                if (section != Section.EXAM && headingHeight > 0) {
                    val heading = RemoteViews(c.packageName, R.layout.study_widget_section_title)
                    heading.setTextViewText(R.id.widget_section_title, title)
                    heading.setTextViewTextSize(R.id.widget_section_title, TypedValue.COMPLEX_UNIT_SP, headingSp)
                    heading.setTextColor(R.id.widget_section_title, readableInk(section.ink, bg))
                    views.addView(container, heading)
                }
                for ((rowIndex, slot) in rows.withIndex()) {
                    val kind = section.key
                    val key = "$kind/$rowIndex"
                    if (section == Section.EXAM) {
                        val row = RemoteViews(c.packageName, R.layout.study_widget_row_exam)
                        val examSurface = if (dark) 0xff462a38.toInt() else 0xfff8eaee.toInt()
                        val examInk = if (dark) 0xfff6b2b9.toInt() else 0xffa23b48.toInt()
                        val start = slot.optLong("startsAtUtcMs")
                        val remaining = start - now
                        val clock = when {
                            start <= 0 -> ""
                            remaining <= 0 -> "已开考"
                            remaining <= COUNTDOWN_STEP_MS -> "即将开考"
                            remaining <= COUNTDOWN_WINDOW_MS -> {
                                val minutes = ((remaining - 1) / COUNTDOWN_STEP_MS + 1) * 5
                                "约${minutes}分钟"
                            }
                            else -> ""
                        }
                        val date = if (start == 0L) slot.optString("day").takeLast(5) else dateAndTime(start, now)
                        val venue = slot.optString("location")
                        val subtitle = "$date · $venue"
                        val clockWidth = detailPaint.measureText(clock)
                        val showVenue = venue.isNotBlank() && style.optBoolean("showExamVenue", true) &&
                            detailPaint.measureText(subtitle) + clockWidth + dp(8f) <= examWidth
                        row.setInt(R.id.row_exam, "setBackgroundColor", (examSurface and 0x00ffffff) or (alpha shl 24))
                        row.setTextViewText(R.id.row_name, slot.optString("title"))
                        row.setInt(R.id.row_name, "setMaxLines", titleLines(slot))
                        val dateText = when {
                            showVenue -> subtitle
                            clock.isNotEmpty() && detailPaint.measureText(date) + clockWidth + dp(8f) > examWidth -> ""
                            else -> date
                        }
                        row.setTextViewText(R.id.row_detail, dateText)
                        row.setTextViewText(R.id.row_time, clock)
                        row.setTextColor(R.id.row_name, readableInk(examInk, examSurface))
                        row.setTextColor(R.id.row_detail, readableInk(examInk, examSurface))
                        row.setTextColor(R.id.row_time, readableInk(examInk, examSurface))
                        row.setTextViewTextSize(R.id.row_name, TypedValue.COMPLEX_UNIT_SP, rowSp)
                        for (field in listOf(R.id.row_time, R.id.row_detail)) {
                            row.setTextViewTextSize(field, TypedValue.COMPLEX_UNIT_SP, detailSp)
                        }
                        row.setViewVisibility(R.id.row_time, if (clock.isEmpty()) View.GONE else View.VISIBLE)
                        if (!preview) row.setOnClickPendingIntent(R.id.row_exam, open(c, id, kind, slot, key))
                        views.addView(container, row)
                        continue
                    }
                    val showDetails = slot in details
                    val row = RemoteViews(c.packageName,
                        if (showDetails) R.layout.study_widget_row_detail else R.layout.study_widget_row)
                    val item = slot.optString("itemId")
                    row.setTextViewText(R.id.row_name, slot.optString("title"))
                    val time = when (kind) {
                        "todo" -> when (slot.optString("timeShape")) {
                            "date" -> slot.optString("day").takeLast(5)
                            "dateTime", "clock" -> dateAndTime(slot.optLong("dueAtUtcMs"), now)
                            else -> ""
                        }
                        else -> if (slot.optBoolean("allDay")) {
                            val day = slot.optString("day")
                            if (day == format(now, "yyyy-MM-dd")) "全天" else day.takeLast(5) + " 全天"
                        } else {
                            dateAndTime(slot.optLong("startsAtUtcMs"), now)
                        }
                    }
                    val location = slot.optString("location")
                    row.setTextViewTextSize(R.id.row_name, TypedValue.COMPLEX_UNIT_SP, rowSp)
                    row.setTextViewTextSize(R.id.row_time, TypedValue.COMPLEX_UNIT_SP, detailSp)
                    if (showDetails) {
                        row.setTextViewTextSize(R.id.row_detail, TypedValue.COMPLEX_UNIT_SP, detailSp)
                    }
                    val toggle = kind == "todo" && slot.optBoolean("canToggle") && slot.optInt("revision") > 0
                    val trailing = if (toggle) dp(28f) else 0
                    val timeFits = detailPaint.measureText(time) + dp(16f) + trailing + titlePaint.measureText("课程名") < width
                    row.setTextViewText(R.id.row_time, time)
                    row.setViewVisibility(R.id.row_time, if (time.isNotEmpty() && timeFits) View.VISIBLE else View.GONE)
                    row.setContentDescription(R.id.row_name,
                        listOf(title, slot.optString("title"), time, location).filter(String::isNotBlank).joinToString("，"))
                    if (showDetails) {
                        val detail = location
                        row.setTextViewText(R.id.row_detail, detail)
                        row.setViewVisibility(R.id.row_detail,
                            if (detail.isBlank()) android.view.View.GONE else android.view.View.VISIBLE)
                    }
                    val ink = if (style.optBoolean("courseColor", true) && slot.optBoolean("isCourse") && slot.has("accent")) {
                        val accent = slot.optLong("accent").toInt()
                        val fill = courseSurface(bg, accent)
                        row.setInt(R.id.widget_row, "setBackgroundColor", (fill and 0x00ffffff) or (alpha shl 24))
                        row.setViewPadding(R.id.widget_row, dp(4f), 0, dp(4f), 0)
                        readableInk(foreground, fill)
                    } else foreground
                    row.setTextColor(R.id.row_name,ink)
                    row.setTextColor(R.id.row_time,ink)
                    row.setTextColor(R.id.row_check,ink)
                    if (showDetails) row.setTextColor(R.id.row_detail, ink)
                    if (!preview) row.setOnClickPendingIntent(R.id.row_name,open(c,id,kind,slot,key))
                    if (toggle) {
                        row.setViewVisibility(R.id.row_check,android.view.View.VISIBLE)
                        val action = Intent(c,CompactStudyWidget::class.java).setAction(CLICK)
                            .setData(android.net.Uri.parse("studyflow://widget/$id/toggle/$key"))
                            .putExtra("item",item).putExtra("revision",slot.optInt("revision"))
                        if (slot.has("occurrenceKey")) action.putExtra("occurrence",slot.optString("occurrenceKey"))
                        if (!preview) row.setOnClickPendingIntent(R.id.row_check, PendingIntent.getBroadcast(c,id,action,
                            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
                    } else row.setViewVisibility(R.id.row_check,android.view.View.GONE)
                    views.addView(container, row)
                }
            }
            statement()
        }
        val label = when {
            total == 0 && !hasQuote -> statusLabel.ifEmpty { "暂无事项" }
            !footer -> ""
            statusLabel.isNotEmpty() -> statusLabel
            extra > 0 -> "另有 $extra 项"
            else -> ""
        }
        views.setTextViewText(R.id.widget_footer, label)
        views.setViewVisibility(R.id.widget_footer, if (label.isEmpty()) View.GONE else View.VISIBLE)
        return views
    }

    private fun dateAndTime(value: Long, now: Long): String =
        format(value, if (format(value, "yyyy-MM-dd") == format(now, "yyyy-MM-dd")) "HH:mm" else "MM-dd HH:mm")

    private fun format(value: Long, pattern: String) = if (value==0L) "" else
        SimpleDateFormat(pattern,Locale.getDefault()).format(Date(value))

    private fun open(c: Context, id: Int, kind: String, slot: JSONObject?, key: String = kind): PendingIntent {
        val launch = Intent(c,MainActivity::class.java)
            .setAction("app.studyflow.mobile.WIDGET_OPEN")
            .setData(android.net.Uri.parse("studyflow://widget/$id/open/$key"))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            .putExtra("widgetOpen",JSONObject().put("kind",kind)
                .put("itemId",slot?.optString("itemId"))
                .put("day",slot?.optString("day"))
                .put("instanceId",slot?.optString("instanceId")).toString())
        return PendingIntent.getActivity(c,id,launch,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }
}
