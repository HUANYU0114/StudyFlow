package app.studyflow.mobile

import android.app.Activity
import android.app.AlertDialog
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Message
import android.os.SystemClock
import android.view.MotionEvent
import android.widget.Toast
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebStorage
import android.webkit.WebView
import android.webkit.WebViewClient
import android.webkit.WebViewDatabase
import android.widget.Button
import android.widget.LinearLayout

private val schoolHosts = setOf("ecampus.nwpu.edu.cn", "uis.nwpu.edu.cn", "jwxt.nwpu.edu.cn")
private val identityHosts = setOf(
    "open.weixin.qq.com", "graph.qq.com", "xui.ptlogin2.qq.com",
    "ssl.ptlogin2.qq.com", "ptlogin2.qq.com", "ui.ptlogin2.qq.com", "aq.qq.com",
)
private val qqHosts = identityHosts - "open.weixin.qq.com"

private fun trusted(uri: Uri): Boolean =
    uri.scheme == "https" && uri.userInfo == null &&
        (uri.port == -1 || uri.port == 443) &&
        (uri.host in schoolHosts || uri.host in identityHosts)

class EducationActivity : Activity() {
    private lateinit var browser: WebView
    private val popups = mutableMapOf<WebView, AlertDialog>()
    private var navigation = 0
    private var qqState = "官方页面尚未发起 QQ 跳转"
    private var qqLaunched = false
    private var qqBackgrounded = false
    private var triedSso = false
    private val direct by lazy { intent.getBooleanExtra("openOfficial", false) }
    private val restrictedViews = mutableSetOf<WebView>()

    override fun finish() {
        if (status == "restricted") setResult(RESULT_CANCELED, Intent().putExtra("restricted", true))
        super.finish()
    }

    private fun openEducation() {
        triedSso = true
        educationTrace("manual", "portal ready · enter SSO")
        browser.loadUrl(educationSso)
    }

    private fun launchQq(uri: Uri) {
        val target = when (uri.scheme) {
            "mqq", "mqqapi" -> uri
            "intent" -> runCatching {
                val parsed = Intent.parseUri(uri.toString(), Intent.URI_INTENT_SCHEME)
                if (parsed.`package` == "com.tencent.mobileqq" && parsed.component == null &&
                    parsed.selector == null && parsed.action == Intent.ACTION_VIEW) parsed.data else null
            }.getOrNull()
            else -> null
        }
        if (target?.scheme !in setOf("mqq", "mqqapi") ||
            target?.host.isNullOrEmpty() || target?.userInfo != null) {
            qqState = "QQ 跳转已被拦截"
            return
        }
        val launch = Intent(Intent.ACTION_VIEW, target).apply {
            setPackage("com.tencent.mobileqq")
            addCategory(Intent.CATEGORY_BROWSABLE)
        }
        try {
            startActivity(launch)
            qqLaunched = true
            qqBackgrounded = false
            qqState = "系统已接受 QQ 唤起请求"
        } catch (_: android.content.ActivityNotFoundException) {
            qqState = "系统找不到可处理该跳转的 QQ"
            Toast.makeText(this, "$qqState，请选择学校页面的其他认证方式。", Toast.LENGTH_LONG).show()
        } catch (_: SecurityException) {
            qqState = "系统阻止了 QQ 跳转"
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
        active = this
        status = "unknown"

        browser = WebView(this)
        val row = LinearLayout(this)
        fun button(title: String, handle: () -> Unit) {
            row.addView(Button(this).apply {
                text = title
                setOnClickListener { handle() }
            })
        }
        button("返回") { finish() }
        button("进入教务") { openEducation() }
        button("认证状态") {
            AlertDialog.Builder(this).setMessage(qqState).setPositiveButton("确定", null).show()
        }
        val content = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            addView(row)
            addView(browser, LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f,
            ))
        }
        setContentView(content)
        configure(browser, main = true)
        if (direct) {
            browser.loadUrl("https://$educationSchool/student/home")
        } else {
            educationTrace("manual", "open portal")
            browser.loadUrl(educationPortal)
        }
    }

    @Suppress("SetJavaScriptEnabled", "ClickableViewAccessibility")
    private fun configure(view: WebView, main: Boolean, popupQqGesture: Long = 0) {
        var qqGesture = popupQqGesture
        view.setOnTouchListener { _, event ->
            if (event.action == MotionEvent.ACTION_UP) {
                val source = view.url?.let(Uri::parse)
                qqGesture = if (source != null && trusted(source) && source.host in qqHosts)
                    SystemClock.elapsedRealtime() else 0
            }
            false
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            view.importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS
        }
        configureEducationSession(view)
        view.settings.apply {
            builtInZoomControls = true
            displayZoomControls = false
            saveFormData = false
            setSupportMultipleWindows(true)
        }
        view.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                val uri = request.url
                if (uri.scheme in setOf("mqq", "mqqapi", "intent")) {
                    val source = view.url?.let(Uri::parse)
                    val qqSource = source != null && trusted(source) && source.host in qqHosts
                    val fresh = qqGesture != 0L && SystemClock.elapsedRealtime() - qqGesture <= 4000
                    val action = qqHandoff(
                        qqSource, request.isForMainFrame, request.hasGesture(), fresh,
                        !main && (source == null || source.toString() == "about:blank"),
                    )
                    qqGesture = 0
                    when (action) {
                        QqHandoff.BLOCK -> qqState = "QQ 跳转已被拦截"
                        QqHandoff.LAUNCH -> launchQq(uri)
                        QqHandoff.CONFIRM -> AlertDialog.Builder(this@EducationActivity)
                            .setMessage("官方认证页面请求打开手机 QQ。")
                            .setNegativeButton("取消") { _, _ -> qqState = "已取消 QQ 跳转" }
                            .setPositiveButton("打开 QQ") { _, _ -> launchQq(uri) }
                            .show()
                    }
                    return true
                }
                if (!request.isForMainFrame) return uri.scheme != "https"
                if (trusted(uri) || (!main && uri.toString() == "about:blank")) return false
                return true
            }

            override fun onPageStarted(view: WebView, url: String, icon: android.graphics.Bitmap?) {
                val uri = Uri.parse(url)
                if (!trusted(uri) && (main || url != "about:blank")) {
                    view.stopLoading()
                    return
                }
                if (uri.host !in qqHosts && url != "about:blank") qqGesture = 0
                navigation++
                restrictedViews.remove(view)
                if (main) {
                    status = when (uri.host) {
                        "ecampus.nwpu.edu.cn" -> "portal"
                        "jwxt.nwpu.edu.cn" -> if (isLogin(uri)) "schoolExpired" else "school"
                        else -> "authentication"
                    }
                }
            }

            override fun onReceivedHttpError(view: WebView, request: WebResourceRequest, response: WebResourceResponse) {
                if (!request.isForMainFrame) return
                restrictedViews.add(view)
                if (!main) return
                status = when (response.statusCode) {
                    403, 412, 429 -> "restricted"
                    401, 419 -> "schoolExpired"
                    else -> "unknown"
                }
            }

            override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
                if (request.isForMainFrame) restrictedViews.add(view)
                if (main && request.isForMainFrame && status != "restricted") status = "unknown"
            }

            override fun onPageFinished(view: WebView, url: String) {
                CookieManager.getInstance().flush()
                if (isFinishing || url != view.url || view in restrictedViews) return
                val uri = Uri.parse(url)
                if (!trusted(uri)) return
                if (main && educationPortalReady(uri) && !triedSso) {
                    openEducation()
                    return
                }
                if (!schoolSource(uri) || !uri.path.orEmpty().startsWith("/student/") || isLogin(uri)) return
                val started = navigation
                view.evaluateJavascript(educationPageState) { recognized ->
                    if (!isFinishing && navigation == started && view.url == url && recognized == "\"ready\"") {
                        educationTrace("manual", "student page ready")
                        status = "ready"
                        if (qqLaunched) qqState = "已识别到教务学生页面"
                        setResult(RESULT_OK)
                        if (!direct) finish()
                    }
                }
            }
        }
        view.webChromeClient = object : WebChromeClient() {
            override fun onCreateWindow(view: WebView, isDialog: Boolean, isUserGesture: Boolean, resultMsg: Message): Boolean {
                val source = view.url?.let(Uri::parse)
                if (!isUserGesture || source == null || !trusted(source) || popups.size >= 2) return false
                val popup = WebView(this@EducationActivity)
                configure(popup, main = false, popupQqGesture =
                    if (source.host in qqHosts) SystemClock.elapsedRealtime() else 0)
                val builder = AlertDialog.Builder(this@EducationActivity)
                    .setTitle("学校门户")
                    .setView(popup)
                    .setNegativeButton("关闭", null)
                val dialog = builder.create()
                popups[popup] = dialog
                dialog.setOnDismissListener {
                    navigation++
                    restrictedViews.remove(popup)
                    popups.remove(popup)
                    (popup.parent as? ViewGroup)?.removeView(popup)
                    popup.destroy()
                }
                dialog.show()
                (resultMsg.obj as WebView.WebViewTransport).webView = popup
                resultMsg.sendToTarget()
                return true
            }

            override fun onCloseWindow(window: WebView) {
                popups[window]?.dismiss()
            }
        }
    }

    override fun onPause() {
        if (qqLaunched) qqBackgrounded = true
        super.onPause()
    }

    override fun onResume() {
        super.onResume()
        if (qqLaunched && qqBackgrounded) {
            qqBackgrounded = false
            qqState = qqReturnStatus(status == "ready")
        }
    }

    override fun onStop() {
        CookieManager.getInstance().flush()
        super.onStop()
    }

    override fun onDestroy() {
        popups.values.toList().forEach { it.dismiss() }
        (browser.parent as? ViewGroup)?.removeView(browser)
        browser.destroy()
        if (active === this) active = null
        super.onDestroy()
    }

    companion object {
        var status = "unknown"
            private set
        private var active: EducationActivity? = null

        fun clear(activity: Activity, complete: () -> Unit) {
            active?.let {
                it.browser.stopLoading()
                it.popups.values.toList().forEach(AlertDialog::dismiss)
                it.finish()
            }
            val cleanup = WebView(activity)
            cleanup.clearCache(true)
            cleanup.destroy()
            WebViewDatabase.getInstance(activity).clearHttpAuthUsernamePassword()
            WebStorage.getInstance().deleteAllData()
            CookieManager.getInstance().removeAllCookies {
                CookieManager.getInstance().flush()
                status = "unknown"
                complete()
            }
        }

        private fun isLogin(uri: Uri): Boolean =
            uri.path.orEmpty().split('/').any { it in setOf("login", "sso-login", "login.html") }
    }
}
