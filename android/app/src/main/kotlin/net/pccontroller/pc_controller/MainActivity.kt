package net.pccontroller.pc_controller

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.SystemClock
import android.view.KeyEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val serviceType = "_pccontroller._tcp."
    private val pending = ArrayDeque<NsdServiceInfo>()
    private var discovery: NsdManager.DiscoveryListener? = null
    private var events: EventChannel.EventSink? = null
    private var resolving = false
    private var resumed = false
    private var remoteVolume = false
    private var lastVolume = 0L
    private val volumeKeys = mutableSetOf<Int>()
    private val nsd by lazy { getSystemService(Context.NSD_SERVICE) as NsdManager }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        val messenger = engine.dartExecutor.binaryMessenger
        EventChannel(messenger, "pc_controller/events").setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, sink: EventChannel.EventSink) { events = sink }
            override fun onCancel(arguments: Any?) { stopDiscovery(); events = null }
        })
        MethodChannel(messenger, "pc_controller/platform").setMethodCallHandler { call, result ->
            when (call.method) {
                "discover" -> { startDiscovery(); result.success(null) }
                "stopDiscovery" -> { stopDiscovery(); result.success(null) }
                "volume" -> { remoteVolume = call.arguments == true; result.success(null) }
                else -> result.notImplemented()
            }
        }
    }

    private fun startDiscovery() {
        if (discovery != null) return
        val listener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(type: String) {}
            override fun onDiscoveryStopped(type: String) {}
            override fun onStartDiscoveryFailed(type: String, error: Int) {
                runOnUiThread {
                    stopDiscovery()
                    events?.success(mapOf("type" to "discoveryError"))
                }
            }
            override fun onStopDiscoveryFailed(type: String, error: Int) {}
            override fun onServiceFound(service: NsdServiceInfo) {
                runOnUiThread {
                    if (discovery !== this) return@runOnUiThread
                    pending.addLast(service)
                    resolveNext()
                }
            }
            override fun onServiceLost(service: NsdServiceInfo) {
                runOnUiThread {
                    pending.removeAll { it.serviceName == service.serviceName }
                    events?.success(mapOf("type" to "lost", "name" to service.serviceName))
                }
            }
        }
        discovery = listener
        nsd.discoverServices(serviceType, NsdManager.PROTOCOL_DNS_SD, listener)
    }

    @Suppress("DEPRECATION")
    private fun resolveNext() {
        val current = discovery ?: return
        if (resolving || pending.isEmpty()) return
        resolving = true
        nsd.resolveService(pending.removeFirst(), object : NsdManager.ResolveListener {
            override fun onResolveFailed(service: NsdServiceInfo, error: Int) = finish(null)
            override fun onServiceResolved(service: NsdServiceInfo) = finish(service)
            private fun finish(service: NsdServiceInfo?) {
                runOnUiThread {
                    resolving = false
                    if (discovery === current && service != null) {
                        events?.success(mapOf(
                            "type" to "found", "name" to service.serviceName,
                            "host" to service.host?.hostAddress, "port" to service.port
                        ))
                    }
                    resolveNext()
                }
            }
        })
    }

    private fun stopDiscovery() {
        val listener = discovery ?: return
        discovery = null
        pending.clear()
        runCatching { nsd.stopServiceDiscovery(listener) }
    }

    override fun onResume() { super.onResume(); resumed = true }
    override fun onPause() { resumed = false; volumeKeys.clear(); super.onPause() }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        val key = event.keyCode
        if (key != KeyEvent.KEYCODE_VOLUME_UP && key != KeyEvent.KEYCODE_VOLUME_DOWN) {
            return super.dispatchKeyEvent(event)
        }
        if (event.action == KeyEvent.ACTION_UP && volumeKeys.remove(key)) return true
        if (resumed && remoteVolume && events != null && event.action == KeyEvent.ACTION_DOWN) {
            volumeKeys.add(key)
            val now = SystemClock.elapsedRealtime()
            if (event.repeatCount == 0 || now - lastVolume >= 90) {
                lastVolume = now
                events?.success(mapOf("type" to "volume", "up" to (key == KeyEvent.KEYCODE_VOLUME_UP)))
            }
            return true
        }
        return super.dispatchKeyEvent(event)
    }
}
