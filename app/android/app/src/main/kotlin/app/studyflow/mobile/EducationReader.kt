package app.studyflow.mobile

import android.app.Activity
import android.app.Dialog
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import android.webkit.CookieManager
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import io.flutter.plugin.common.MethodChannel

internal const val educationSchool = "jwxt.nwpu.edu.cn"
internal const val educationPortal = "https://ecampus.nwpu.edu.cn/"
internal const val educationSso = "https://jwxt.nwpu.edu.cn/student/sso-login"

internal fun schoolSource(uri: Uri): Boolean = uri.scheme == "https" &&
    uri.host == educationSchool && uri.userInfo == null && uri.port in setOf(-1, 443)

internal fun educationTrace(mode: String, state: String) {
    android.util.Log.i("StudyFlowEducation", "$mode $state")
}

internal fun educationPortalReady(uri: Uri): Boolean =
    uri.scheme == "https" && uri.host == "ecampus.nwpu.edu.cn" &&
        uri.userInfo == null && uri.port in setOf(-1, 443) && uri.path == "/main.html"

@Suppress("SetJavaScriptEnabled")
internal fun configureEducationSession(view: WebView) {
    view.settings.apply {
        javaScriptEnabled = true
        domStorageEnabled = true
        allowFileAccess = false
        allowContentAccess = false
        mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
        javaScriptCanOpenWindowsAutomatically = false
        useWideViewPort = true
        loadWithOverviewMode = true
    }
    CookieManager.getInstance().setAcceptThirdPartyCookies(view, true)
}

internal val educationPageState = """
    (() => {
      if (/访问受限|请求过于频繁|Too Many Requests|Precondition Failed/i.test((document.body?.innerText ?? '').slice(0, 200)))
        return 'restricted';
      if (Array.from(document.querySelectorAll('input[type=password], input[autocomplete=one-time-code]')).some(field => field.getClientRects().length > 0))
        return 'authentication';
      if (location.hostname === 'jwxt.nwpu.edu.cn' &&
          (location.pathname === '/student/home' ||
           document.querySelector('a[href*="/course-table"], a[href*="/exam-arrange"], #exams')))
        return 'ready';
      return 'waiting';
    })()
""".trimIndent()

private const val gradeEntry = "/student/for-std/grade/sheet/"
private const val scheduleEntry = "/student/for-std/course-table"

private val entryPaths = setOf(
    scheduleEntry, "/student/for-std/exam-arrange",
    gradeEntry,
)

internal class EducationReader(private val activity: Activity) {
    private val timer = Handler(Looper.getMainLooper())
    private var view: WebView? = null
    private var pending: MethodChannel.Result? = null
    private var evaluation: MethodChannel.Result? = null
    private var generation = 0
    private var ready = false
    private var observer: String? = null
    private var terminal: String? = null
    private var grades = false
    private var documentStart = false
    private var manual = false
    private var portalStage = 0
    private var targetRoute: String? = null
    private var dialog: Dialog? = null
    private var readButton: Button? = null
    private val timeout = Runnable { close("timeout") }

    private fun portalHost(uri: Uri): Boolean = portalStage in 1..2 &&
        uri.scheme == "https" && uri.host in setOf("ecampus.nwpu.edu.cn", "uis.nwpu.edu.cn") &&
        uri.userInfo == null && uri.port in setOf(-1, 443)

    @Suppress("SetJavaScriptEnabled")
    private fun browser(): WebView = view ?: WebView(activity).also { web ->
        view = web
        if (!manual) {
            web.alpha = 0f
            web.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
            web.isFocusable = false
            activity.findViewById<FrameLayout>(android.R.id.content).addView(web, 0,
                FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT))
        }
        configureEducationSession(web)
        web.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                val uri = request.url
                if (!request.isForMainFrame) return uri.scheme != "https"
                if ((portalStage != 1 && schoolSource(uri)) || portalHost(uri)) return false
                if (pending != null || ready) {
                    fail(if (uri.scheme == "https" && uri.host in setOf(
                        "uis.nwpu.edu.cn", "ecampus.nwpu.edu.cn",
                    ) && uri.userInfo == null && uri.port in setOf(-1, 443))
                        "unauthenticated" else "wrong_page")
                }
                return true
            }

            override fun onPageStarted(view: WebView, url: String, icon: android.graphics.Bitmap?) {
                generation++
                ready = false
                readButton?.isEnabled = false
                val uri = Uri.parse(url)
                if (!(portalStage != 1 && schoolSource(uri)) && !portalHost(uri)) {
                    view.stopLoading()
                    fail("wrong_page")
                }
            }

            override fun onReceivedHttpError(view: WebView, request: WebResourceRequest, response: WebResourceResponse) {
                if (request.isForMainFrame) fail(when (response.statusCode) {
                    401, 419 -> "unauthenticated"
                    403, 412, 429 -> "restricted"
                    else -> "navigation_error"
                })
            }

            override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
                if (request.isForMainFrame) fail("navigation_error")
            }

            override fun onPageCommitVisible(view: WebView, url: String) {
                val uri = Uri.parse(url)
                if (portalStage in 1..2 || !schoolSource(uri)) return
                if (!documentStart) {
                    observerScript("commit_or_finish")?.let { view.evaluateJavascript(it, null) }
                }
            }

            override fun onPageFinished(view: WebView, url: String) {
                if (url != view.url || terminal != null) return
                val uri = Uri.parse(url)
                val path = uri.path.orEmpty()
                if (portalStage in 1..2) {
                    awaitPortal(view, generation)
                    return
                }
                if (!schoolSource(uri) || !path.startsWith("/student/")) {
                    fail("wrong_page")
                    return
                }
                if (path.split('/').any { it in setOf("login", "sso-login", "login.html") }) {
                    fail("unauthenticated")
                    return
                }
                fun loaded() {
                    if (this@EducationReader.view !== view || terminal != null || url != view.url) return
                    ready = true
                    CookieManager.getInstance().flush()
                    if (manual) {
                        readButton?.isEnabled = true
                    } else {
                        finishLoad("loaded")
                    }
                }
                val script = observerScript("commit_or_finish")
                if (script != null) {
                    val started = generation
                    view.evaluateJavascript(script) {
                        if (generation == started) loaded()
                    }
                } else {
                    loaded()
                }
            }
        }
    }

    private fun awaitPortal(web: WebView, started: Int) {
        if (view !== web || generation != started || pending == null || portalStage !in 1..2) return
        val url = web.url ?: return
        val uri = Uri.parse(url)
        if (portalStage == 1 && educationPortalReady(uri)) {
            CookieManager.getInstance().flush()
            portalStage = 2
            educationTrace("portal-auth", "portal ready · enter SSO")
            web.loadUrl(educationSso)
            return
        }
        web.evaluateJavascript(educationPageState) { recognized ->
            if (view !== web || generation != started || pending == null || url != web.url) return@evaluateJavascript
            when {
                recognized == "\"authentication\"" -> fail("authentication_required")
                recognized == "\"restricted\"" -> fail("restricted")
                portalStage == 2 && recognized == "\"ready\"" && schoolSource(uri) -> {
                    portalStage = 3
                    educationTrace("portal-auth", "student page ready · enter requested official page")
                    web.loadUrl("https://$educationSchool${requireNotNull(targetRoute)}")
                }
                else -> timer.postDelayed({ awaitPortal(web, started) }, 300)
            }
        }
    }

    private fun gradeObserver(mode: String): String? = observer?.let { source ->
        """
        (() => {
          if ($manual) window[Symbol.for('StudyFlow.manualGrades')] = true;
          const result = ($source);
          if (result?.status === 'observer_ready')
            window[Symbol.for('StudyFlow.androidGradeInstall')] ??= '$mode';
          return result;
        })()
        """.trimIndent()
    }

    private fun observerScript(mode: String): String? = when (targetRoute) {
        gradeEntry -> gradeObserver(mode)
        scheduleEntry -> observer
        else -> null
    }

    fun load(route: String?, observe: String?, manualGrades: Boolean, reusePortal: Boolean, result: MethodChannel.Result) {
        if (route !in entryPaths || manualGrades && route != gradeEntry) {
            result.success("wrong_page")
            return
        }
        close("cancelled")
        terminal = null
        observer = observe?.takeIf { it.length <= 70000 }
        grades = route == gradeEntry && observer != null
        manual = manualGrades && grades
        portalStage = if (reusePortal) 1 else 0
        targetRoute = route
        pending = result
        timer.postDelayed(timeout, if (manual) 170000 else if (reusePortal) 35000 else 20000)
        val web = browser()
        val earlyObserver = observerScript("document_start")
        if (earlyObserver != null && WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) {
            documentStart = runCatching {
                WebViewCompat.addDocumentStartJavaScript(
                    web,
                    earlyObserver,
                    setOf("https://$educationSchool"),
                )
            }.isSuccess
        }
        if (manual) showGradeDialog(web)
        if (reusePortal) educationTrace("portal-auth", "open portal")
        web.loadUrl(if (reusePortal) educationPortal else "https://$educationSchool$route")
    }

    private fun showGradeDialog(web: WebView) {
        val window = Dialog(activity)
        dialog = window
        val area = LinearLayout(activity).apply { orientation = LinearLayout.VERTICAL }
        val label = TextView(activity).apply {
            text = "请在官方页选择学期并查询，结果显示后点「读取成绩」。"
            setPadding(16, 12, 16, 8)
        }
        val actions = LinearLayout(activity)
        readButton = Button(activity).apply {
            text = "读取成绩"
            isEnabled = false
            setOnClickListener {
                if (ready && terminal == null && pending != null) {
                    isEnabled = false
                    finishLoad("loaded")
                }
            }
        }
        actions.addView(readButton)
        actions.addView(Button(activity).apply {
            text = "取消"
            setOnClickListener { close("cancelled") }
        })
        area.addView(label)
        area.addView(actions)
        area.addView(web, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
        window.setTitle("学校官方成绩页面")
        window.setContentView(area)
        window.setOnCancelListener { close("cancelled") }
        window.show()
        window.window?.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        window.window?.setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
    }

    fun evaluate(script: String?, result: MethodChannel.Result) {
        if (script.isNullOrEmpty() || script.length > 70000 || evaluation != null) {
            result.success("{\"status\":\"parse_error\"}")
            return
        }
        val browser = view
        val source = browser?.url
        if (browser == null || source == null || !ready || !schoolSource(Uri.parse(source))) {
            result.success("{\"status\":\"${terminal ?: "loading"}\"}")
            return
        }
        val started = generation
        evaluation = result
        browser.evaluateJavascript(script) { raw ->
            if (evaluation !== result) return@evaluateJavascript
            evaluation = null
            when {
                terminal != null -> result.success("{\"status\":\"$terminal\"}")
                generation != started || browser.url != source -> result.success("{\"status\":\"loading\"}")
                raw == null || raw == "null" || raw.length > 240000 ->
                    result.success("{\"status\":\"parse_error\"}")
                else -> result.success(raw)
            }
        }
    }

    private fun fail(code: String) {
        if (portalStage > 0) educationTrace("portal-auth", code)
        terminal = code
        ready = false
        finishLoad(code)
    }

    private fun finishLoad(code: String) {
        timer.removeCallbacks(timeout)
        val result = pending
        pending = null
        result?.success(code)
    }

    fun close(code: String = "cancelled") {
        finishLoad(code)
        val evaluating = evaluation
        evaluation = null
        evaluating?.success("{\"status\":\"$code\"}")
        val old = view
        if (old != null && ready) CookieManager.getInstance().flush()
        view = null
        readButton = null
        val activeDialog = dialog
        dialog = null
        activeDialog?.dismiss()
        grades = false
        documentStart = false
        manual = false
        observer = null
        portalStage = 0
        targetRoute = null
        ready = false
        terminal = null
        generation++
        if (old != null) {
            old.stopLoading()
            (old.parent as? ViewGroup)?.removeView(old)
            old.destroy()
        }
    }
}
