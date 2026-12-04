package app.studyflow.mobile

import android.app.Activity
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
    }

    fun receive(c: Context, i: Intent) {
        when (i.action) {
            Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_TIME_CHANGED,
            Intent.ACTION_TIMEZONE_CHANGED, REFRESH -> update(c)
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
            ?.toFloat() ?: if (detailed) 230f else 134f,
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

    private fun sections(feed: JSONObject, style: JSONObject): List<SectionRows> =
        Section.entries.filter { style.optBoolean("show-${it.key}", true) }.mapNotNull { section ->
            val items = feed.optJSONArray(section.feedKey) ?: return@mapNotNull null
            val rows = (0 until items.length()).mapNotNull(items::optJSONObject)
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
        groups: List<SectionRows>, height: Int, rowHeight: Int, headingHeight: Int,
    ): List<Int> {
        val counts = MutableList(groups.size) { 0 }
        var remaining = height
        while (remaining >= rowHeight) {
            val eligible = groups.indices.filter { index ->
                counts[index] < groups[index].rows.size &&
                    rowHeight + (if (counts[index] == 0) headingHeight else 0) <= remaining
            }
            val next = eligible.firstOrNull { counts[it] == 0 }
                ?: eligible.filter { counts[it] < groups[it].preferred }.minByOrNull { counts[it] }
                ?: eligible.minByOrNull { groups[it].rows[counts[it]].optInt("band") }
                ?: break
            remaining -= rowHeight + (if (counts[next] == 0) headingHeight else 0)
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

    private fun readableInk(preferred: Int, background: Int): Int {
        fun luminance(color: Int): Double {
            fun channel(value: Int): Double {
                val linear = value / 255.0
                return if (linear <= .04045) linear / 12.92 else ((linear + .055) / 1.055).pow(2.4)
            }
            return .2126 * channel(Color.red(color)) + .7152 * channel(Color.green(color)) +
                .0722 * channel(Color.blue(color))
        }
        val base = luminance(background) + .05
        val ink = luminance(preferred) + .05
        if (maxOf(base, ink) / minOf(base, ink) >= 4.5) return preferred or 0xff000000.toInt()
        return if (base / .05 >= 1.05 / base) Color.BLACK else Color.WHITE
    }

    fun render(c: Context) {
        val ids = instances(c)
        if (ids.isEmpty()) return
        val doc = try { JSONObject(prefs(c).getString("feed","{}") ?: "{}") }
            catch (_: Exception) { JSONObject() }
        val feed = doc.optJSONObject("feed") ?: JSONObject()
        val m = AppWidgetManager.getInstance(c)
        val now = System.currentTimeMillis()
        val boundary = feed.optLong("nextRecomputeAtUtcMs", 0)
        if (boundary > now) {
            val alarm = c.getSystemService(AlarmManager::class.java)
            val sender = PendingIntent.getBroadcast(c, 6001,
                Intent(c,CompactStudyWidget::class.java).setAction(REFRESH),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            alarm.set(AlarmManager.RTC, boundary, sender)
        }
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
        val size = minimumSize(options, detailed)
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
        val groups = sections(feed, style)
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
        val detailHeight = rowHeight + lineHeight(c, detailSp)
        val footerHeight = maxOf(dp(12f), lineHeight(c, 10 * factor))
        val bodyHeight = dp(size.height) - 2 * dp(5f) - maxOf(dp(18f), lineHeight(c, 13 * factor))
        var counts = fitRows(groups, bodyHeight, rowHeight, headingHeight)
        val hasFooter = statusLabel.isNotEmpty() || counts.sum() < total
        val available = bodyHeight - if (hasFooter) footerHeight else 0
        if (hasFooter) counts = fitRows(groups, available, rowHeight, headingHeight)
        val visible = counts.sum()
        val showDetails = detailed && visible > 0 &&
            visible * detailHeight + counts.count { it > 0 } * headingHeight <= available
        val rowLayout = if (showDetails) R.layout.study_widget_row_detail else R.layout.study_widget_row

        val displayOrder = listOf(Section.SCHEDULE, Section.EXAM, Section.TODO)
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
            views.addView(R.id.widget_rows, heading)
            for ((rowIndex, slot) in rows.withIndex()) {
                val kind = section.key
                val key = "$kind/$rowIndex"
                val row = RemoteViews(c.packageName, rowLayout)
                val item = slot.optString("itemId")
                row.setTextViewText(R.id.row_name, slot.optString("title"))
                val time = when (kind) {
                    "exam" -> examCountdown(slot, now).orEmpty()
                    "todo" -> when (slot.optString("timeShape")) {
                        "date" -> slot.optString("day").takeLast(5)
                        "dateTime", "clock" -> dateAndTime(slot.optLong("dueAtUtcMs"), now)
                        else -> ""
                    }
                    else -> if (slot.optBoolean("allDay")) {
                        val day = slot.optString("day")
                        if (day == format(now, "yyyy-MM-dd")) "全天" else day.takeLast(5) + " 全天"
                    } else {
                        val start = dateAndTime(slot.optLong("startsAtUtcMs"), now)
                        val end = format(slot.optLong("endsAtUtcMs"), "HH:mm")
                        if (size.width >= 280 && start.isNotEmpty() && end.isNotEmpty()) "$start–$end" else start
                    }
                }
                val location = if (kind == "exam" && !style.optBoolean("showExamVenue", true)) ""
                    else slot.optString("location")
                row.setTextViewTextSize(R.id.row_name, TypedValue.COMPLEX_UNIT_SP, rowSp)
                row.setTextViewTextSize(R.id.row_time, TypedValue.COMPLEX_UNIT_SP, detailSp)
                if (showDetails) {
                    row.setTextViewTextSize(R.id.row_detail, TypedValue.COMPLEX_UNIT_SP, detailSp)
                }
                val examDate = if (kind != "exam") "" else {
                    val start = slot.optLong("startsAtUtcMs")
                    if (start == 0L) slot.optString("day").takeLast(5) else dateAndTime(start, now)
                }
                row.setTextViewText(R.id.row_time, if (showDetails) time else
                    listOf(time, examDate, location).filter(String::isNotBlank).joinToString(" · "))
                if (showDetails) {
                    val detail = listOf(examDate, location).filter(String::isNotBlank).joinToString(" · ")
                    row.setTextViewText(R.id.row_detail, detail)
                    row.setTextColor(R.id.row_detail, foreground)
                    row.setViewVisibility(R.id.row_detail,
                        if (detail.isBlank()) android.view.View.GONE else android.view.View.VISIBLE)
                }
                val ink = if (style.optBoolean("courseColor") && slot.has("instanceId")) {
                    val accent = slot.optLong("accent", foreground.toLong()).toInt()
                    readableInk(accent, bg)
                } else foreground
                row.setTextColor(R.id.row_name,ink)
                row.setTextColor(R.id.row_time,foreground)
                row.setTextColor(R.id.row_check,foreground)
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
        val extra = total - visible
        val label = statusLabel.ifEmpty { if (extra > 0) "另有 $extra 项" else "" }
        views.setTextViewText(R.id.widget_footer, label)
        views.setViewVisibility(R.id.widget_footer, if (label.isEmpty()) View.GONE else View.VISIBLE)
        return views
    }

    private fun dateAndTime(value: Long, now: Long): String =
        format(value, if (format(value, "yyyy-MM-dd") == format(now, "yyyy-MM-dd")) "HH:mm" else "MM-dd HH:mm")

    // Keep calendar-day and same-day wording aligned with Dart examCountdownAt.
    private fun examCountdown(slot: JSONObject, now: Long): String? {
        val start = slot.optLong("startsAtUtcMs")
        val end = slot.optLong("endsAtUtcMs")
        if (end != 0L && end <= now) return null
        if (start != 0L && start <= now && end != 0L) return "进行中"
        val calendarDay = java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.ROOT).apply {
            timeZone = java.util.TimeZone.getTimeZone("UTC")
            isLenient = false
        }
        val examDate = if (start == 0L) slot.optString("day") else format(start, "yyyy-MM-dd")
        val examDay = runCatching { calendarDay.parse(examDate) }.getOrNull() ?: return null
        val today = calendarDay.parse(format(now, "yyyy-MM-dd")) ?: return null
        val days = (examDay.time - today.time) / 86_400_000L
        if (days < 0) return null
        if (days > 0) return "$days 天"
        if (start == 0L) return "今天 · 开始时间未定"
        if (start <= now) return "今天 · 结束时间未定"
        val minutes = (start - now + 59_999L) / 60_000L
        if (minutes < 60) return "$minutes 分钟"
        val hours = minutes / 60
        val rest = minutes % 60
        return if (rest == 0L) "$hours 小时" else "$hours 小时 $rest 分钟"
    }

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
        toggle("使用课程颜色", "courseColor", false)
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
