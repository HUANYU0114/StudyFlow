package app.studyflow.mobile

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Build
import java.io.ByteArrayOutputStream
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

class AiPhotoPicker(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "app.studyflow.mobile/ai-images")
    private var request: MethodChannel.Result? = null
    private var limit = 1

    init {
        channel.setMethodCallHandler { call, reply ->
            if (call.method != "pick") {
                reply.notImplemented()
            } else if (request != null) {
                reply.error("busy", null, null)
            } else {
                limit = (call.arguments as? Int ?: 1).coerceIn(1, 6)
                request = reply
                pick()
            }
        }
    }

    private fun pick() {
        val picker = Intent("android.provider.action.PICK_IMAGES").apply {
            type = "image/*"
            if (limit > 1) putExtra("android.provider.extra.PICK_IMAGES_MAX", limit)
        }
        val fallback = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            type = "image/*"
            addCategory(Intent.CATEGORY_OPENABLE)
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, limit > 1)
        }
        try {
            if (Build.VERSION.SDK_INT >= 30) {
                try {
                    activity.startActivityForResult(picker, REQUEST)
                    return
                } catch (_: ActivityNotFoundException) {
                    // Older or non-GMS devices may lack the backported picker.
                }
            }
            activity.startActivityForResult(fallback, REQUEST)
        } catch (_: ActivityNotFoundException) {
            request?.error("picker-unavailable", null, null)
            request = null
        }
    }

    fun receive(resultCode: Int, data: Intent?) {
        val reply = request ?: return
        if (resultCode != Activity.RESULT_OK || data == null) {
            request = null
            reply.success(emptyList<ByteArray>())
            return
        }
        val uris = mutableListOf<Uri>()
        data.data?.let(uris::add)
        data.clipData?.let { clips ->
            for (index in 0 until minOf(limit, clips.itemCount)) {
                clips.getItemAt(index).uri?.let(uris::add)
            }
        }
        val selected = uris.distinct().take(limit)
        Thread {
            val images = try {
                selected.map(::read)
            } catch (_: Exception) {
                null
            }
            activity.runOnUiThread {
                if (request === reply) {
                    request = null
                    if (images == null) reply.error("image-size-or-access", null, null)
                    else reply.success(images)
                }
            }
        }.start()
    }

    private fun read(uri: Uri): ByteArray {
        require(uri.scheme == "content")
        return activity.contentResolver.openInputStream(uri)!!.use { stream ->
            val output = ByteArrayOutputStream()
            val chunk = ByteArray(64 * 1024)
            while (true) {
                val count = stream.read(chunk)
                if (count < 0) break
                require(output.size() + count <= 8 * 1024 * 1024)
                output.write(chunk, 0, count)
            }
            output.toByteArray()
        }
    }

    fun close() {
        channel.setMethodCallHandler(null)
        request?.success(null)
        request = null
    }

    companion object {
        const val REQUEST = 5001
    }
}
