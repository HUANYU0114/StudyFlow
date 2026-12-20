package app.studyflow.mobile

import android.content.Intent
import android.net.Uri
import io.flutter.plugin.common.MethodChannel
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private val educationReader by lazy { EducationReader(this) }
    private var prepareEducation = false

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus && prepareEducation) educationReader.prepareRenderer()
    }
    private var educationScheduleChannel: MethodChannel? = null
    private var reminderChannel: MethodChannel? = null
    private var widgetChannel: MethodChannel? = null
    private var aiPhotoPicker: AiPhotoPicker? = null
    private var roomActive = false
    private var authReply: MethodChannel.Result? = null
    private var educationChannel: MethodChannel? = null
    private var syncStorage: MethodChannel? = null
    private var syncNetwork: SyncNetwork? = null
    private var releaseLinks: MethodChannel? = null

    override fun onResume() {
        super.onResume()
        StudyWidget.render(this)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        releaseLinks = MethodChannel(messenger, "app.studyflow.mobile/release-links")
        releaseLinks?.setMethodCallHandler { call, reply ->
            if (call.method != "open") {
                reply.notImplemented()
            } else {
                val url = call.arguments as? String ?: ""
                val releases = "https://github.com/HUANYU0114/StudyFlow/releases"
                val allowed = url == releases || url.startsWith("$releases/tag/") ||
                    url.startsWith("$releases/download/")
                val opened = allowed && try {
                    startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
                    true
                } catch (_: RuntimeException) {
                    false
                }
                reply.success(opened)
            }
        }
        reminderChannel = ReminderHost.bind(this,messenger,this)
        SyncJobHost.reminderUi = reminderChannel
        educationScheduleChannel = MethodChannel(messenger, "app.studyflow.mobile/education-schedule")
        EducationSchedule.bridge = educationScheduleChannel
        educationScheduleChannel?.setMethodCallHandler { call, reply ->
            if (call.method != "reconcile") {
                reply.notImplemented()
            } else {
                try {
                    EducationSchedule.updateRunning = call.argument<Boolean>("running") == true
                    prepareEducation = call.argument<Number>("eligible") != null &&
                        !EducationSchedule.updateRunning
                    if (prepareEducation) educationReader.prepareRenderer()
                    EducationSchedule.reconcile(this, call.argument<Number>("due")?.toLong(), call.argument<Number>("eligible")?.toLong())
                    reply.success(null)
                } catch (_: RuntimeException) {
                    reply.error("education-schedule", "教务系统任务登记未完成", null)
                }
            }
        }
        widgetChannel = StudyWidget.bind(this, messenger)
        SyncJobHost.widgetUi = widgetChannel
        takeWidget(intent)
        aiPhotoPicker = AiPhotoPicker(this, messenger)
        syncStorage = SyncStorage(this).bind(messenger)
        syncNetwork = SyncNetwork(this, messenger)
        educationChannel = MethodChannel(messenger, "app.studyflow.mobile/education")
        educationChannel?.setMethodCallHandler { call, reply ->
            when (call.method) {
                "cancelRoom" -> {
                    if (roomActive) finishActivity(3003)
                    reply.success(null)
                }
                "authenticate", "openOfficial", "queryRoom" -> {
                    if (authReply != null) {
                        reply.error("busy", null, null)
                    } else {
                        roomActive = call.method == "queryRoom"
                        if (!roomActive) educationReader.close()
                        authReply = reply
                        try {
                            startActivityForResult(
                                Intent(this, EducationActivity::class.java)
                                    .putExtra("roomScript", if (roomActive) call.arguments as String else null)
                                    .putExtra("openOfficial", call.method == "openOfficial"),
                                3003,
                            )
                        } catch (_: RuntimeException) {
                            roomActive = false
                            authReply = null
                            reply.error("education-unavailable", null, null)
                        }
                    }
                }
                "loadEducation" -> if (authReply != null) {
                    reply.error("busy", null, null)
                } else {
                    educationReader.load(
                        call.argument<String>("route"), call.argument<String>("observer"),
                        call.argument<Boolean>("manualGrades") == true,
                        call.argument<Boolean>("reusePortal") == true, reply,
                    )
                }
                "evalEducation" -> educationReader.evaluate(call.arguments as? String, reply)
                "cancelOfficialLogin" -> {
                    if (authReply != null) finishActivity(3003)
                    reply.success(null)
                }
                "closeEducation" -> {
                    educationReader.close()
                    reply.success(null)
                }
                "session" -> reply.success(EducationActivity.status)
                "signOut" -> {
                    educationReader.close()
                    EducationActivity.clear(this) { reply.success(null) }
                }
                else -> reply.notImplemented()
            }
        }
        EducationHostApi.setUp(
            messenger,
            object : EducationHostApi {
                override fun readCapability() = EducationCapability(
                    backend = EducationBackend.ANDROID_WEB_VIEW,
                    state = EducationAvailability.NOT_CONFIGURED,
                )
            },
        )
        LocalStorageHostApi.setUp(
            messenger,
            object : LocalStorageHostApi {
                override fun readSupportDirectory() = filesDir.absolutePath
            },
        )
    }

    override fun onStart() {
        super.onStart()
        EducationSchedule.mainVisible = true
    }

    override fun onStop() {
        educationReader.releaseBlank()
        EducationSchedule.mainVisible = false
        super.onStop()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        takeWidget(intent)
    }

    private fun takeWidget(intent: Intent) {
        if (intent.action != "app.studyflow.mobile.WIDGET_OPEN") return
        StudyWidget.openItem = intent.getStringExtra("widgetOpen")
        intent.removeExtra("widgetOpen")
        widgetChannel?.invokeMethod("widgetOpen",null)
    }

    @Deprecated("Activity result is scoped to the education window")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == AiPhotoPicker.REQUEST) aiPhotoPicker?.receive(resultCode, data)
        if (requestCode == 3003) {
            val reply = authReply
            authReply = null
            if (roomActive) {
                roomActive = false
                reply?.success(data?.getStringExtra("roomResult") ?: "cancelled")
                return
            }
            reply?.success(if (resultCode == RESULT_OK) "ready" else if (data?.getBooleanExtra("restricted", false) == true) "restricted" else "cancelled")
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        releaseLinks?.setMethodCallHandler(null)
        releaseLinks = null
        if (EducationSchedule.bridge === educationScheduleChannel) {
            EducationSchedule.bridge = null
            EducationSchedule.updateRunning = false
        }
        educationScheduleChannel?.setMethodCallHandler(null)
        educationScheduleChannel = null
        SyncJobHost.reminderUi = null
        reminderChannel?.setMethodCallHandler(null)
        reminderChannel = null
        SyncJobHost.widgetUi = null
        widgetChannel?.setMethodCallHandler(null)
        widgetChannel = null
        aiPhotoPicker?.close()
        aiPhotoPicker = null
        educationReader.close()
        authReply?.success("cancelled")
        authReply = null
        educationChannel?.setMethodCallHandler(null)
        educationChannel = null
        syncStorage?.setMethodCallHandler(null)
        syncStorage = null
        syncNetwork?.close()
        syncNetwork = null
        EducationHostApi.setUp(flutterEngine.dartExecutor.binaryMessenger, null)
        LocalStorageHostApi.setUp(flutterEngine.dartExecutor.binaryMessenger, null)
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
