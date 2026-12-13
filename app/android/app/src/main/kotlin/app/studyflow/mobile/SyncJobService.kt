package app.studyflow.mobile

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

internal object SyncJobHost {
    private const val jobId = 4002
    var ui: MethodChannel? = null
    var widgetUi: MethodChannel? = null
    var reminderUi: MethodChannel? = null
    var background: SyncJobService? = null
    private val waiting = mutableListOf<MethodChannel.Result>()

    fun schedule(context: Context, enabled: Boolean) {
        val scheduler = context.getSystemService(JobScheduler::class.java)
        if (!enabled) {
            scheduler.cancel(jobId)
        } else if (scheduler.getPendingJob(jobId) == null) {
            val job = JobInfo.Builder(jobId, ComponentName(context, SyncJobService::class.java))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setRequiresBatteryNotLow(true)
                .setPeriodic(30 * 60 * 1000L)
                .setPersisted(true)
                .build()
            scheduler.schedule(job)
        }
    }

    // The UI waits before opening SQLite when a headless engine is already using it.
    fun awaitBackground(reply: MethodChannel.Result) {
        val worker = background
        if (worker == null) {
            reply.success(null)
        } else {
            waiting.add(reply)
            worker.cancelHeadless()
        }
    }

    fun release(worker: SyncJobService) {
        if (background !== worker) return
        background = null
        val replies = waiting.toList()
        waiting.clear()
        replies.forEach { it.success(null) }
    }
}

class SyncJobService : JobService() {
    private val main = Handler(Looper.getMainLooper())
    private var params: JobParameters? = null
    private var engine: FlutterEngine? = null
    private var channel: MethodChannel? = null
    private var storage: MethodChannel? = null
    private var cancelled = false
    private val timeout = Runnable {
        cancelHeadless()
        if (engine == null) finish()
    }
    private val cancelTimeout = Runnable { finish() }

    override fun onStartJob(parameters: JobParameters): Boolean {
        val checkDue = parameters.jobId == ReminderHost.CHECK
        if (parameters.jobId == ReminderHost.AUDIT || checkDue) {
            // Independent of the Flutter engine and any concurrent sync job.
            try {
                ReminderHost.audit(this, checkpoint = checkDue)
                // Let this JobScheduler callback finish before replacing its ID.
                main.post { ReminderHost.scheduleCheck(applicationContext, reset = checkDue) }
            } catch (_: RuntimeException) {
                main.post { jobFinished(parameters, true) }
                return true
            }
            return false
        }
        if (parameters.jobId == EducationSchedule.JOB) {
            try {
                EducationSchedule.markDue(this, parameters.extras.getLong("eligible", -1L))
            } catch (_: RuntimeException) {
                main.post { jobFinished(parameters, true) }
                return true
            }
            return false
        }
        if (params != null || SyncJobHost.background != null) {
            if (ReminderHost.handles(parameters.jobId)) {
                main.postDelayed({ ReminderHost.enqueue(this) }, 30_000L)
            } else if (parameters.jobId == StudyWidget.JOB) {
                main.postDelayed({ StudyWidget.schedule(this) }, 30_000L)
            }
            return false
        }
        params = parameters
        cancelled = false
        main.post {
            if (params !== parameters) return@post
            val reminder = ReminderHost.handles(parameters.jobId)
            val widget = parameters.jobId == StudyWidget.JOB
            val active = when {
                reminder -> SyncJobHost.reminderUi
                widget -> SyncJobHost.widgetUi
                else -> SyncJobHost.ui
            }
            if (active != null) {
                active.invokeMethod(when { reminder -> "runReminder"; widget -> "runWidget"; else -> "runBackground" }, null, object : MethodChannel.Result {
                    override fun success(result: Any?) = finishIfCurrent(parameters)
                    override fun error(code: String, message: String?, details: Any?) =
                        finishIfCurrent(parameters)
                    override fun notImplemented() = finishIfCurrent(parameters)
                })
            } else {
                try {
                    startHeadless(widget || reminder)
                } catch (_: Exception) {
                    finish()
                }
            }
        }
        main.postDelayed(timeout, 4 * 60 * 1000L)
        return true
    }

    private fun startHeadless(widgetOnly: Boolean) {
        SyncJobHost.background = this
        val headless = FlutterEngine(applicationContext)
        engine = headless
        val messenger = headless.dartExecutor.binaryMessenger
        storage = SyncStorage(this).bind(messenger)
        StudyWidget.bind(this,messenger)
        ReminderHost.bind(this,messenger)
        LocalStorageHostApi.setUp(messenger, object : LocalStorageHostApi {
            override fun readSupportDirectory() = filesDir.absolutePath
        })
        channel = MethodChannel(messenger, "app.studyflow.mobile/sync-job").apply {
            setMethodCallHandler { call, reply ->
                if (call.method == "widgetOnly") {
                    reply.success(widgetOnly)
                } else if (call.method == "finished") {
                    reply.success(null)
                    main.post { finish() }
                } else {
                    reply.notImplemented()
                }
            }
        }
        val bundle = FlutterInjector.instance().flutterLoader().findAppBundlePath()
        headless.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint(bundle, "syncBackgroundMain"),
        )
    }

    internal fun cancelHeadless() {
        if (engine == null || cancelled) return
        cancelled = true
        channel?.invokeMethod("cancel", null)
        main.postDelayed(cancelTimeout, 30_000)
    }

    override fun onStopJob(parameters: JobParameters): Boolean {
        if (params !== parameters) return false
        params = null
        main.removeCallbacks(timeout)
        cancelHeadless()
        return ReminderHost.handles(parameters.jobId)
    }

    private fun finishIfCurrent(parameters: JobParameters) {
        if (params === parameters) finish()
    }

    private fun finish() {
        val completed = params
        params = null
        main.removeCallbacks(timeout)
        main.removeCallbacks(cancelTimeout)
        channel?.setMethodCallHandler(null)
        channel = null
        storage?.setMethodCallHandler(null)
        storage = null
        engine?.destroy()
        engine = null
        SyncJobHost.release(this)
        if (completed != null) jobFinished(completed, false)
    }
}
