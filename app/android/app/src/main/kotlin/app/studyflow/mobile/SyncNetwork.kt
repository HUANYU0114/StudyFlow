package app.studyflow.mobile

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

internal class SyncNetwork(private val context: Context, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "app.studyflow.mobile/sync-platform")
    private val manager = context.getSystemService(ConnectivityManager::class.java)
    private val main = Handler(Looper.getMainLooper())
    private var closed = false

    private val callback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) = notify(true)
        override fun onLost(network: Network) = notify(false)
    }

    init {
        SyncJobHost.ui = channel
        manager.registerDefaultNetworkCallback(callback)
        channel.setMethodCallHandler { call, reply ->
            when (call.method) {
                "getNetwork" -> reply.success(manager.activeNetwork != null)
                "awaitBackground" -> SyncJobHost.awaitBackground(reply)
                "setBackgroundScheduled" -> {
                    SyncJobHost.schedule(context, call.arguments == true)
                    reply.success(null)
                }
                else -> reply.notImplemented()
            }
        }
    }

    private fun notify(online: Boolean) {
        main.post {
            if (!closed) channel.invokeMethod("networkChanged", online)
        }
    }

    fun close() {
        closed = true
        if (SyncJobHost.ui === channel) SyncJobHost.ui = null
        channel.setMethodCallHandler(null)
        manager.unregisterNetworkCallback(callback)
    }
}
