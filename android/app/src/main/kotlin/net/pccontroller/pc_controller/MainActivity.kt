package net.pccontroller.pc_controller

import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.Uri
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.SystemClock
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.KeyEvent
import androidx.core.content.FileProvider
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File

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
    private val connectivity by lazy { getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager }
    private val mainHandler = Handler(Looper.getMainLooper())
    private val wifiNetworks = mutableSetOf<Network>()
    private var networkWatching = false
    private var defaultNetwork: Network? = null
    private var networkSignature: Pair<Network?, Set<Network>>? = null
    private val publishNetwork = Runnable {
        val next = defaultNetwork to wifiNetworks.toSet()
        val changed = networkSignature != null && networkSignature != next
        networkSignature = next
        if (changed) events?.success(mapOf("type" to "network"))
    }
    private fun networkUpdated() {
        mainHandler.removeCallbacks(publishNetwork)
        mainHandler.postDelayed(publishNetwork, 250L)
    }
    private val defaultCallback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) = runOnUiThread {
            defaultNetwork = network
            networkUpdated()
        }
        override fun onLost(network: Network) = runOnUiThread {
            if (defaultNetwork == network) defaultNetwork = null
            networkUpdated()
        }
    }
    private val wifiCallback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) = runOnUiThread {
            wifiNetworks.add(network)
            networkUpdated()
        }
        override fun onLost(network: Network) = runOnUiThread {
            wifiNetworks.remove(network)
            networkUpdated()
        }
    }

    private fun startNetworkMonitoring() {
        if (networkWatching || Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return
        networkWatching = true
        defaultNetwork = connectivity.activeNetwork
        connectivity.registerDefaultNetworkCallback(defaultCallback)
        // A VPN can remain the default network while its underlying Wi-Fi comes and goes.
        connectivity.registerNetworkCallback(
            NetworkRequest.Builder()
                .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
                .build(),
            wifiCallback
        )
        networkUpdated()
    }

    private fun stopNetworkMonitoring() {
        if (!networkWatching) return
        connectivity.unregisterNetworkCallback(defaultCallback)
        connectivity.unregisterNetworkCallback(wifiCallback)
        networkWatching = false
        networkSignature = null
        wifiNetworks.clear()
        mainHandler.removeCallbacks(publishNetwork)
    }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        val messenger = engine.dartExecutor.binaryMessenger
        EventChannel(messenger, "pc_controller/events").setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, sink: EventChannel.EventSink) { events = sink; startNetworkMonitoring() }
            override fun onCancel(arguments: Any?) { stopDiscovery(); stopNetworkMonitoring(); events = null }
        })
        MethodChannel(messenger, "pc_controller/platform").setMethodCallHandler { call, result ->
            when (call.method) {
                "discover" -> { startDiscovery(); result.success(null) }
                "stopDiscovery" -> { stopDiscovery(); result.success(null) }
                "volume" -> { remoteVolume = call.arguments == true; result.success(null) }
                "monitorFullscreen" -> {
                    val bars = WindowCompat.getInsetsController(window, window.decorView)
                    if (call.arguments == true) {
                        bars.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                        bars.hide(WindowInsetsCompat.Type.systemBars())
                    } else {
                        bars.show(WindowInsetsCompat.Type.systemBars())
                        bars.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_DEFAULT
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(messenger, "pc_controller/updates").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "versionCode" -> result.success(installedVersionCode())
                    "prepare" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
                            startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
                            result.success(null)
                        } else {
                            val directory = File(cacheDir, "updates")
                            check(directory.isDirectory || directory.mkdirs())
                            result.success(File(directory, "pc-controller.apk").absolutePath)
                        }
                    }
                    "install" -> {
                        val apk = File(cacheDir, "updates/pc-controller.apk")
                        val uri = FileProvider.getUriForFile(this, "$packageName.updates", apk)
                        startActivity(Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(uri, "application/vnd.android.package-archive")
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        })
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (error: Exception) {
                result.error("update", error.message, null)
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun installedVersionCode(): Long {
        val info = packageManager.getPackageInfo(packageName, 0)
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) info.longVersionCode else info.versionCode.toLong()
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
    override fun onDestroy() { stopNetworkMonitoring(); super.onDestroy() }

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
