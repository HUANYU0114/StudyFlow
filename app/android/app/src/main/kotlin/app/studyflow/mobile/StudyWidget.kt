package app.studyflow.mobile

import android.app.Activity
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
        StudyWidget.update(c)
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
        StudyWidget.update(c)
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
            Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_TIME_CHANGED,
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
        render(c)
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

    private enum class Section(val key: String, val feedKey: String, val title: String, val ink: Int) {
        EXAM("exam", "exams", "考试", 0xffc34d68.toInt()),
        SCHEDULE("schedule", "schedules", "课程与日程", 0xff9174d4.toInt()),
        TODO("todo", "todos", "待办", 0xff398a79.toInt()),
    }

    private data class SectionRows(val section: Section, val rows: List<JSONObject>, val preferred: Int)

    private fun sections(feed: JSONObject, style: JSONObject, now: Long): List<SectionRows> =
        Section.entries.filter { style.optBoolean("show-${it.key}", true) }.mapNotNull { section ->
            val items = feed.optJSONArray(section.feedKey) ?: return@mapNotNull null
            val rows = (0 until items.length()).mapNotNull(items::optJSONObject).filter { row ->
                section != Section.EXAM || row.optLong("endsAtUtcMs").let { it == 0L || it > now }
            }
            if (rows.isEmpty()) null else SectionRows(
                section, rows, style.optInt(section.key, 2).coerceIn(1, 6),
            )
        }

    // Use the same font metrics as the one-line TextViews (including nonlinear
    // SP scaling). Budget in physical pixels to match the launcher's rounding.
    private fun lineHeight(c: Context, sp: Float): Int = TextView(c).apply {
        includeFontPadding = false
        setTextSize(TypedValue.COMPLEX_UNIT_SP, sp)
    }.lineHeight

    private fun fitRows(
        groups: List<SectionRows>, height: Int, rowHeight: Int, headingHeight: Int, examHeight: (JSONObject) -> Int,
    ): List<Int> {
        val counts = MutableList(groups.size) { 0 }
        var remaining = height
        fun cost(index: Int): Int {
            val group = groups[index]
            if (group.section == Section.EXAM) return examHeight(group.rows[counts[index]])
            return rowHeight + if (counts[index] == 0) headingHeight else 0
        }
        while (remaining >= rowHeight) {
            val eligible = groups.indices.filter { index ->
                counts[index] < groups[index].rows.size &&
                    cost(index) <= remaining
            }
            val next = eligible.firstOrNull { counts[it] == 0 }
                ?: eligible.filter { counts[it] < groups[it].preferred }.minByOrNull { counts[it] }
                ?: eligible.minByOrNull { groups[it].rows[counts[it]].optInt("band") }
                ?: break
            remaining -= cost(next)
            counts[next]++
        }
        return counts
    }

    // Size is expressed in dp. The bitmap uses one pixel per logical dp at
    // typical launcher sizes, keeping corner radii proportional on any density.
    private fun background(size: SizeF, radiusDp: Int, color: Int): Bitmap {
        val scale = min(1f, 480f / maxOf(size.width, size.height))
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
        val doc = try { JSONObject(prefs(c).getString("feed","{}") ?: "{}") }
            catch (_: Exception) { JSONObject() }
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
            val style = style(c,id)
            val options = m.getAppWidgetOptions(id)
            val sizes = launcherSizes(options)
            val fallback = minimumSize(options, detailed)
            fun layout(size: SizeF) = layout(c, id, detailed, size, style, doc, now)
            val views = if (Build.VERSION.SDK_INT >= 31 && sizes.size in 1..4) {
                RemoteViews(sizes.associateWith(::layout))
            } else {
                val maxWidth = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH)
                val maxHeight = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT)
                if (maxWidth > 0 && maxHeight > 0) {
                    val landscape = SizeF(maxWidth.toFloat(), fallback.height)
                    val portrait = SizeF(fallback.width, maxHeight.toFloat())
                    if (landscape == portrait) layout(portrait)
                    else RemoteViews(layout(landscape), layout(portrait))
                } else layout(fallback)
            }
            m.updateAppWidget(id, views)
        }
    }

    fun preview(c: Context, id: Int, style: JSONObject): Pair<SizeF, RemoteViews>? {
        val info = AppWidgetManager.getInstance(c).getAppWidgetInfo(id) ?: return null
        val detailed = info.provider.className == DetailedStudyWidget::class.java.name
        val options = AppWidgetManager.getInstance(c).getAppWidgetOptions(id)
        val size = launcherSizes(options).minByOrNull { it.width * it.height } ?: minimumSize(options, detailed)
        val doc = try { JSONObject(prefs(c).getString("feed", "{}") ?: "{}") }
            catch (_: Exception) { JSONObject() }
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
        views.setTextViewText(R.id.widget_title, "学序   ·   " + format(now, "M月d日"))
        views.setTextColor(R.id.widget_title, readableInk(
            if (dark) 0xffdac8ff.toInt() else 0xff5e427d.toInt(), bg,
        ))
        views.setTextColor(R.id.widget_footer,foreground)
        views.setTextViewTextSize(R.id.widget_title, TypedValue.COMPLEX_UNIT_SP, 13 * factor)
        views.setTextViewTextSize(R.id.widget_footer, TypedValue.COMPLEX_UNIT_SP, 10 * factor)
        if (!preview) views.setOnClickPendingIntent(R.id.widget_title, open(c,id,"calendar",null))
        views.removeAllViews(R.id.widget_rows)
        fun dp(dp: Float): Int = (dp * c.resources.displayMetrics.density).roundToInt()
        val availableGroups = sections(feed, style, now)
        val groups = if (!detailed && availableGroups.any { it.section == Section.EXAM }) {
            availableGroups.sortedBy { group ->
                when (group.section) {
                    Section.EXAM -> 0
                    Section.TODO -> 1
                    Section.SCHEDULE -> 2
                }
            }
        } else availableGroups
        val total = groups.sumOf { it.rows.size }
        val statusLabel = when {
            feed.optLong("validUntilUtcMs", 0) <= now -> "等待刷新 · 打开学序"
            pending(c).length() > 0 -> "待办操作待本机确认"
            total == 0 -> "暂无事项"
            else -> ""
        }
        val rowSp = 14 * factor
        val detailSp = 11 * factor
        val headingSp = 11 * factor
        val headingHeight = lineHeight(c, headingSp) + dp(2f)
        val rowHeight = maxOf(dp(24f), maxOf(lineHeight(c, rowSp), lineHeight(c, detailSp)) + dp(4f))
        val detailLine = lineHeight(c, detailSp)
        val footerHeight = maxOf(dp(12f), lineHeight(c, 10 * factor))
        val bodyHeight = dp(size.height) - 2 * dp(5f) - maxOf(dp(18f), lineHeight(c, 13 * factor))
        val titlePaint = TextView(c).apply {
            setTextSize(TypedValue.COMPLEX_UNIT_SP, rowSp)
            setTypeface(typeface, android.graphics.Typeface.BOLD)
        }.paint
        val detailPaint = TextView(c).apply {
            setTextSize(TypedValue.COMPLEX_UNIT_SP, detailSp)
        }.paint
        val examWidth = dp(size.width) - dp(32f)
        fun titleLines(slot: JSONObject) =
            if (titlePaint.measureText(slot.optString("title")) > examWidth) 2 else 1
        fun examHeight(slot: JSONObject) =
            lineHeight(c, rowSp) * titleLines(slot) + detailLine + dp(6f) + 2
        var counts = fitRows(groups, bodyHeight, rowHeight, headingHeight, ::examHeight)
        val hasFooter = statusLabel.isNotEmpty() || counts.sum() < total
        val available = bodyHeight - if (hasFooter) footerHeight else 0
        if (hasFooter) counts = fitRows(groups, available, rowHeight, headingHeight, ::examHeight)
        val used = groups.indices.sumOf { index ->
            if (groups[index].section == Section.EXAM) {
                groups[index].rows.take(counts[index]).sumOf(::examHeight)
            } else if (counts[index] > 0) {
                counts[index] * rowHeight + headingHeight
            } else 0
        }
        var remaining = available - used
        val displayOrder = listOf(Section.EXAM, Section.SCHEDULE, Section.TODO)
        for (section in displayOrder) {
            val index = groups.indexOfFirst { it.section == section }
            if (index < 0 || counts[index] == 0) continue
            val heading = RemoteViews(c.packageName, R.layout.study_widget_section_title)
            val rows = groups[index].rows.take(counts[index])
            val title = if (section != Section.SCHEDULE) section.title else when {
                rows.all { it.has("instanceId") } -> "课程"
                rows.none { it.has("instanceId") } -> "日程"
                else -> section.title
            }
            heading.setTextViewText(R.id.widget_section_title, title)
            heading.setTextViewTextSize(R.id.widget_section_title, TypedValue.COMPLEX_UNIT_SP, headingSp)
            heading.setTextColor(R.id.widget_section_title, readableInk(section.ink, bg))
            if (section != Section.EXAM) views.addView(R.id.widget_rows, heading)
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
                    row.setTextViewText(R.id.row_detail, if (showVenue) subtitle else date)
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
                    views.addView(R.id.widget_rows, row)
                    continue
                }
                val showDetails = detailed && slot.optString("location").isNotBlank() &&
                    remaining >= detailLine
                if (showDetails) remaining -= detailLine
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
                row.setTextViewText(R.id.row_time, time)
                if (showDetails) {
                    val detail = location
                    row.setTextViewText(R.id.row_detail, detail)
                    row.setViewVisibility(R.id.row_detail,
                        if (detail.isBlank()) android.view.View.GONE else android.view.View.VISIBLE)
                }
                val ink = if (style.optBoolean("courseColor", true) && slot.has("instanceId") && slot.has("accent")) {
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
                if (kind=="todo" && slot.optBoolean("canToggle") && slot.optInt("revision")>0) {
                    row.setViewVisibility(R.id.row_check,android.view.View.VISIBLE)
                    val action = Intent(c,CompactStudyWidget::class.java).setAction(CLICK)
                        .setData(android.net.Uri.parse("studyflow://widget/$id/toggle/$key"))
                        .putExtra("item",item).putExtra("revision",slot.optInt("revision"))
                    if (slot.has("occurrenceKey")) action.putExtra("occurrence",slot.optString("occurrenceKey"))
                    if (!preview) row.setOnClickPendingIntent(R.id.row_check, PendingIntent.getBroadcast(c,id,action,
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
                } else row.setViewVisibility(R.id.row_check,android.view.View.GONE)
                views.addView(R.id.widget_rows,row)
            }
        }
        val extra = total - counts.sum()
        val label = statusLabel.ifEmpty { if (extra > 0) "另有 $extra 项" else "" }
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

class StudyWidgetSettings : Activity() {
    override fun onCreate(saved: Bundle?) {
        super.onCreate(saved)
        setResult(RESULT_CANCELED)
        val requested = intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID,AppWidgetManager.INVALID_APPWIDGET_ID)
        val root = LinearLayout(this).apply { orientation=LinearLayout.VERTICAL; setPadding(24,24,24,24) }
        setContentView(ScrollView(this).apply { addView(root) })
        if (requested == AppWidgetManager.INVALID_APPWIDGET_ID) {
            val ids = StudyWidget.instances(this)
            if(ids.isEmpty()) root.addView(TextView(this).apply { text="请先从启动器添加学序桌面组件" })
            ids.forEach { (id,detailed) ->
                root.addView(Button(this).apply {
                    text = (if (detailed) "详细 4×4" else "紧凑 4×2") + " · " + id
                    setOnClickListener { startActivity(Intent(this@StudyWidgetSettings,StudyWidgetSettings::class.java)
                        .putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID,id)) }
                })
            }
            return
        }
        val entry = StudyWidget.instances(this).firstOrNull { it.first == requested }
        if (entry == null) {
            // Android may call an initial configure activity before publishing the
            // first RemoteViews. The manager still records the widget provider.
            if (AppWidgetManager.getInstance(this).getAppWidgetInfo(requested) == null) {
                finish()
                return
            }
        }
        val style = StudyWidget.style(this, requested)
        val detailed = entry?.second ?: (
            AppWidgetManager.getInstance(this).getAppWidgetInfo(requested)
                ?.provider?.className == DetailedStudyWidget::class.java.name
        )
        title = if (detailed) "学序组件 4×4" else "学序组件 4×2"
        val draft = JSONObject(style.toString())
        val preview = FrameLayout(this)
        root.addView(preview)
        fun dp(value: Float) = (resources.displayMetrics.density * value).roundToInt()
        fun refreshPreview() {
            val pair = StudyWidget.preview(this, requested, draft) ?: return
            val (size, views) = pair
            val width = minOf(size.width, resources.displayMetrics.widthPixels / resources.displayMetrics.density - 56f)
            preview.removeAllViews()
            preview.addView(views.apply(this, preview), FrameLayout.LayoutParams(
                dp(width), dp(size.height),
            ))
        }

        fun slider(label: String, key: String, low: Int, high: Int, default: Int, suffix: String = "") {
            val value = draft.optInt(key, default).coerceIn(low, high)
            val caption = TextView(this).apply { text = "$label  $value$suffix" }
            root.addView(caption)
            root.addView(SeekBar(this).apply {
                max = high - low
                progress = value - low
                contentDescription = label
                setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                    override fun onProgressChanged(bar: SeekBar, progress: Int, fromUser: Boolean) {
                        val changed = progress + low
                        caption.text = "$label  $changed$suffix"
                        draft.put(key, changed)
                    }
                    override fun onStartTrackingTouch(bar: SeekBar) {}
                    override fun onStopTrackingTouch(bar: SeekBar) { refreshPreview() }
                })
            })
        }

        fun toggle(label: String, key: String, default: Boolean) {
            root.addView(Switch(this).apply {
                text = label
                isChecked = draft.optBoolean(key, default)
                setOnCheckedChangeListener { _, checked ->
                    draft.put(key, checked)
                    refreshPreview()
                }
            })
        }

        fun colorField(label: String, key: String): EditText {
            root.addView(TextView(this).apply { text = label })
            return EditText(this).apply {
                setSingleLine()
                hint = "#RRGGBB"
                val color = draft.optInt(key)
                if (color != 0) setText("#%06X".format(color and 0xffffff))
                root.addView(this)
            }
        }

        root.addView(TextView(this).apply { text = "颜色模式" })
        root.addView(Spinner(this).apply {
            adapter = ArrayAdapter(this@StudyWidgetSettings, android.R.layout.simple_spinner_dropdown_item,
                listOf("跟随系统", "浅色", "深色"))
            setSelection(draft.optInt("theme").coerceIn(0, 2))
            onItemSelectedListener = object : AdapterView.OnItemSelectedListener {
                override fun onNothingSelected(parent: AdapterView<*>?) {}
                override fun onItemSelected(parent: AdapterView<*>?, view: android.view.View?, position: Int, id: Long) {
                    draft.put("theme", position)
                    refreshPreview()
                }
            }
        })
        slider("背景不透明度", "opacity", 0, 100, 95, "%")
        slider("字体大小", "fontPercent", 85, 130, 100, "%")
        slider("背景圆角", "radius", 0, 32, 16, "dp")
        slider("考试优先条数", "exam", 1, 6, 2)
        slider("日程优先条数", "schedule", 1, 6, 2)
        slider("待办优先条数", "todo", 1, 6, 2)
        toggle("显示考试", "show-exam", true)
        toggle("显示日程", "show-schedule", true)
        toggle("显示待办", "show-todo", true)
        toggle("显示考场", "showExamVenue", true)
        toggle("自动文字对比", "autoContrast", true)
        toggle("使用课程颜色", "courseColor", true)
        val bg = colorField("背景颜色（留空使用主题）", "background")
        val ink = colorField("文字颜色（留空使用主题）", "ink")
        fun applyColors(): Boolean {
            val colors = mutableMapOf<String, Int>()
            for ((key, field) in listOf("background" to bg, "ink" to ink)) {
                val text = field.text.toString().trim()
                if (text.isEmpty()) continue
                if (!Regex("#[0-9a-fA-F]{6}").matches(text)) {
                    field.error = "请使用 #RRGGBB"
                    return false
                }
                colors[key] = Color.parseColor(text)
            }
            for (key in listOf("background", "ink")) {
                val value = colors[key]
                if (value == null) draft.remove(key) else draft.put(key, value)
            }
            return true
        }
        root.addView(Button(this).apply {
            text = "预览颜色"
            setOnClickListener { if (applyColors()) refreshPreview() }
        })
        root.addView(Button(this).apply {
            text = "保存组件"
            setOnClickListener {
                if (!applyColors()) return@setOnClickListener
                StudyWidget.saveStyle(this@StudyWidgetSettings, requested, draft)
                StudyWidget.update(this@StudyWidgetSettings)
                setResult(RESULT_OK, Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, requested))
                finish()
            }
        })
        refreshPreview()
    }
}
