package app.studyflow.mobile

import android.app.Activity
import android.appwidget.AppWidgetManager
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.widget.*
import androidx.core.view.WindowCompat
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.roundToInt

class StudyWidgetSettings : Activity() {
    private val widgetId by lazy {
        intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID)
    }
    private val dark by lazy {
        resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
    }
    private val accent by lazy { Color.parseColor(if (dark) "#D8C3FF" else "#654795") }
    private val ink by lazy { Color.parseColor(if (dark) "#F6F0FF" else "#292337") }
    private val muted by lazy { Color.parseColor(if (dark) "#C6BECE" else "#655F70") }
    private lateinit var draft: JSONObject
    private fun dp(value: Number) = (resources.displayMetrics.density * value.toFloat()).roundToInt()
    private fun column() = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
    private fun row() = LinearLayout(this).apply { gravity = Gravity.CENTER_VERTICAL }
    private fun flexible() = LinearLayout.LayoutParams(0, WRAP_CONTENT, 1f)
    private fun label(value: String, size: Float = 14f, color: Int = ink) = TextView(this).apply {
        text = value
        textSize = size
        setTextColor(color)
        setPadding(0, dp(6), 0, dp(6))
    }
    private fun button(value: String, onClick: () -> Unit) =
        Button(this, null, android.R.attr.borderlessButtonStyle).apply {
            text = value
            isAllCaps = false
            minWidth = dp(44)
            minimumWidth = dp(44)
            minimumHeight = dp(46)
            setPadding(dp(6), 0, dp(6), 0)
            setTextColor(accent)
            setOnClickListener { onClick() }
        }

    override fun onCreate(saved: Bundle?) {
        setTheme(if (dark) android.R.style.Theme_Material_NoActionBar else android.R.style.Theme_Material_Light_NoActionBar)
        super.onCreate(saved)
        WindowCompat.getInsetsController(window, window.decorView).apply {
            isAppearanceLightStatusBars = !dark
            isAppearanceLightNavigationBars = !dark
        }
        setResult(RESULT_CANCELED)
        draft = saved?.getString("draft")?.let { JSONObject(it) } ?: StudyWidget.style(this, widgetId)
        if (widgetId != AppWidgetManager.INVALID_APPWIDGET_ID) showEditor()
    }

    override fun onSaveInstanceState(out: Bundle) {
        super.onSaveInstanceState(out)
        out.putString("draft", draft.toString())
    }

    override fun onResume() {
        super.onResume()
        if (widgetId == AppWidgetManager.INVALID_APPWIDGET_ID) showList()
    }

    private fun screen(name: String): LinearLayout {
        val page = column().apply {
            fitsSystemWindows = true
            setBackgroundColor(Color.parseColor(if (dark) "#1C1923" else "#FAF8FE"))
        }
        val header = row().apply {
            setPadding(dp(8), dp(4), dp(8), dp(4))
            addView(button("返回") { finish() })
            addView(label(name, 18f).apply {
                gravity = Gravity.CENTER
                setTypeface(typeface, Typeface.BOLD)
            }, flexible())
        }
        page.addView(header)
        setContentView(page)
        return page
    }

    private fun content(parent: LinearLayout): LinearLayout {
        val body = column().apply { setPadding(dp(20), dp(4), dp(20), dp(24)) }
        parent.addView(ScrollView(this).apply { addView(body) }, LinearLayout.LayoutParams(MATCH_PARENT, 0, 1f))
        return body
    }

    // Scale the applied RemoteViews as a whole. Limiting the child's measured
    // width would cause the preview to wrap differently than the launcher.
    private fun preview(frame: FrameLayout, id: Int, style: JSONObject, caption: TextView) {
        val (size, views) = StudyWidget.preview(this, id, style) ?: return
        val content = views.apply(this, frame)
        val w = dp(size.width).coerceAtLeast(1)
        val h = dp(size.height).coerceAtLeast(1)
        val metrics = resources.displayMetrics
        val scale = minOf(1f, (metrics.widthPixels - dp(40)).coerceAtLeast(1).toFloat() / w,
            metrics.heightPixels * .27f / h)
        content.scaleX = scale
        content.scaleY = scale
        frame.removeAllViews()
        frame.addView(content, FrameLayout.LayoutParams(w, h, Gravity.CENTER))
        frame.layoutParams = LinearLayout.LayoutParams(MATCH_PARENT, (scale * h).roundToInt() + dp(14))
        frame.setBackgroundColor(if (dark) 0xff383448.toInt() else 0xffe9e4f1.toInt())
        caption.text = "组件 $id   ·   ${size.width.roundToInt()} × ${size.height.roundToInt()} dp" +
            if (scale < 1f) "   ·   缩小预览" else ""
    }

    private fun showList() {
        val body = content(screen("桌面组件"))
        val ids = StudyWidget.instances(this)
        if (ids.isEmpty()) body.addView(label("请先长按桌面空白处，添加学序组件。"))
        for ((id, detailed) in ids) {
            val caption = label("", 13f, muted)
            val header = row()
            header.addView(caption, flexible())
            fun edit() = startActivity(Intent(this, StudyWidgetSettings::class.java)
                .putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id))
            header.addView(button(if (detailed) "编辑详细版" else "编辑紧凑版") { edit() })
            body.addView(header)
            val frame = FrameLayout(this)
            body.addView(frame)
            preview(frame, id, StudyWidget.style(this, id), caption)
            frame.setOnClickListener { edit() }
        }
    }

    private fun validWidget() = AppWidgetManager.getInstance(this).getAppWidgetInfo(widgetId)
        ?.provider?.className in listOf(CompactStudyWidget::class.java.name, DetailedStudyWidget::class.java.name)

    private fun showEditor() {
        if (!validWidget()) {
            finish()
            return
        }
        val page = screen("编辑组件")
        val caption = label("", 12f, muted).apply { gravity = Gravity.CENTER }
        val frame = FrameLayout(this)
        page.addView(frame)
        page.addView(caption)
        val root = content(page)
        fun refresh() = preview(frame, widgetId, draft, caption)
        fun heading(title: String) {
            root.addView(label(title, 16f, accent).apply {
                setTypeface(typeface, Typeface.BOLD)
                setPadding(0, dp(16), 0, dp(4))
            })
        }
        fun slider(name: String, key: String, low: Int, high: Int, default: Int, suffix: String) {
            val value = draft.optInt(key, default).coerceIn(low, high)
            val valueLabel = label("$name  $value$suffix")
            root.addView(valueLabel)
            root.addView(SeekBar(this).apply {
                max = high - low
                progress = value - low
                contentDescription = name
                minimumHeight = dp(40)
                val repaint = Runnable { refresh() }
                setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
                    override fun onProgressChanged(bar: SeekBar, progress: Int, fromUser: Boolean) {
                        val changed = progress + low
                        valueLabel.text = "$name  $changed$suffix"
                        draft.put(key, changed)
                        bar.removeCallbacks(repaint)
                        bar.postDelayed(repaint, 100)
                    }
                    override fun onStartTrackingTouch(bar: SeekBar) {}
                    override fun onStopTrackingTouch(bar: SeekBar) {}
                })
            })
        }
        fun toggle(name: String, key: String) {
            root.addView(Switch(this).apply {
                text = name
                minimumHeight = dp(48)
                setTextColor(ink)
                isChecked = draft.optBoolean(key, true)
                setOnCheckedChangeListener { _, checked ->
                    draft.put(key, checked)
                    refresh()
                }
            })
        }
        heading("显示内容")
        if (StudyWidget.legacy(draft)) {
            root.addView(label("已保留原有条数偏好和课程、日程合并显示。可单独设置每类事项，保存后生效。", 14f, muted))
            root.addView(button("分别设置课程、日程及其他内容") {
                draft.put("show-course", draft.optBoolean("show-schedule", true))
                draft.put("version", 2)
                showEditor()
            })
        } else {
            draft.put("version", 2)
            root.addView(label("用箭头调整顺序。实际条数取决于空间，事项优先，余下空间可显示一句寄语。", 14f, muted))
            val modules = column()
            root.addView(modules)
            fun redraw() {
                modules.removeAllViews()
                val order = StudyWidget.order(draft).toMutableList()
                for ((index, key) in order.withIndex()) {
                    val name = StudyWidget.Section.entries.firstOrNull { it.key == key }?.title ?: "寄语"
                    val header = row()
                    val controls = row()
                    header.addView(Switch(this).apply {
                        text = name
                        setTextColor(ink)
                        isChecked = draft.optBoolean("show-$key", true)
                        minimumHeight = dp(48)
                        setOnCheckedChangeListener { _, enabled ->
                            draft.put("show-$key", enabled)
                            controls.visibility = if (enabled && key != "quote") View.VISIBLE else View.GONE
                            refresh()
                        }
                    }, flexible())
                    for (step in listOf(-1, 1)) {
                        val next = index + step
                        header.addView(button(if (step < 0) "↑" else "↓") {
                            order.add(next, order.removeAt(index))
                            draft.put("order", JSONArray(order))
                            redraw()
                            refresh()
                        }.apply {
                            contentDescription = (if (step < 0) "上移" else "下移") + name
                            isEnabled = next in order.indices
                            if (!isEnabled) alpha = .3f
                        })
                    }
                    modules.addView(header)
                    if (key == "quote") continue
                    val limitKey = "max-$key"
                    var limit = draft.optInt(limitKey, 6).coerceIn(1, 10)
                    val count = label("最多显示 $limit 条", 14f, muted)
                    controls.addView(count, flexible())
                    for (step in listOf(-1, 1)) {
                        controls.addView(button(if (step < 0) "−" else "＋") {
                            limit = (limit + step).coerceIn(1, 10)
                            draft.put(limitKey, limit)
                            count.text = "最多显示 $limit 条"
                            refresh()
                        }.apply { contentDescription = (if (step < 0) "减少" else "增加") + name + "条数" })
                    }
                    if (!draft.optBoolean("show-$key", true)) controls.visibility = View.GONE
                    modules.addView(controls)
                }
            }
            redraw()
        }
        toggle("显示考场", "showExamVenue")
        toggle("使用课程颜色", "courseColor")
        heading("外观")
        root.addView(Spinner(this).apply {
            adapter = ArrayAdapter(this@StudyWidgetSettings, android.R.layout.simple_spinner_dropdown_item,
                listOf("跟随系统", "浅色", "深色"))
            setSelection(draft.optInt("theme").coerceIn(0, 2))
            onItemSelectedListener = object : AdapterView.OnItemSelectedListener {
                override fun onNothingSelected(parent: AdapterView<*>?) {}
                override fun onItemSelected(parent: AdapterView<*>?, view: View?, position: Int, id: Long) {
                    if (draft.optInt("theme") != position) {
                        draft.put("theme", position)
                        refresh()
                    }
                }
            }
        })
        slider("背景不透明度", "opacity", 0, 100, 95, "%")
        slider("文字大小", "fontPercent", 85, 130, 100, "%")
        slider("圆角", "radius", 0, 32, 16, " dp")
        toggle("自动调整文字对比度", "autoContrast")
        fun colorField(name: String, key: String): EditText {
            root.addView(label(name))
            return EditText(this).apply {
                setSingleLine()
                hint = "#RRGGBB，留空使用主题色"
                val color = draft.optInt(key)
                if (color != 0) setText("#%06X".format(color and 0xffffff))
                root.addView(this)
            }
        }
        val bg = colorField("背景颜色", "background")
        val palette = row()
        for ((name, hex) in listOf("浅紫" to "#EEE7FA", "薄荷" to "#DCF3E8", "雾蓝" to "#E0ECFF",
            "杏色" to "#FFECCE", "夜色" to "#272337")) {
            palette.addView(button("") {
                bg.setText(hex)
                draft.put("background", Color.parseColor(hex))
                refresh()
            }.apply {
                contentDescription = name
                background = GradientDrawable().apply {
                    cornerRadius = dp(14).toFloat()
                    setColor(Color.parseColor(hex))
                    setStroke(dp(1), muted)
                }
            }, LinearLayout.LayoutParams(0, dp(38), 1f).apply { setMargins(dp(4), dp(6), dp(4), dp(6)) })
        }
        root.addView(palette)
        val textColor = colorField("文字颜色", "ink")
        fun applyColors(): Boolean {
            val colors = mutableMapOf<String, Int>()
            for ((key, field) in listOf("background" to bg, "ink" to textColor)) {
                val value = field.text.toString().trim()
                if (value.isEmpty()) continue
                if (!Regex("#[0-9a-fA-F]{6}").matches(value)) {
                    field.error = "请输入六位色值，例如 #65548F"
                    field.requestFocus()
                    return false
                }
                colors[key] = Color.parseColor(value)
            }
            for (key in listOf("background", "ink")) {
                val value = colors[key]
                if (value == null) draft.remove(key) else draft.put(key, value)
            }
            return true
        }
        root.addView(button("预览颜色") { if (applyColors()) refresh() })
        root.addView(button("将此组件恢复为默认设置") {
            draft = JSONObject()
            showEditor()
        })
        (page.getChildAt(0) as LinearLayout).addView(button("保存") {
            if (!applyColors()) return@button
            if (!validWidget()) {
                finish()
                return@button
            }
            StudyWidget.saveStyle(this, widgetId, draft)
            setResult(RESULT_OK, Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId))
            finish()
        })
        refresh()
    }
}
