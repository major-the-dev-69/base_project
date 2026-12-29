package com.go.services

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

class MainActivity : FlutterActivity() {

    companion object {
        private const val CONNECTIVITY_CHANNEL = "com.go.services/connectivity"
        private const val PERMISSIONS_CHANNEL = "com.go.services/permissions"
        private const val PREFS_NAME = "app_permission_prefs"
        private const val PREF_REQUESTED_PREFIX = "perm_requested_"

        private const val PROBE_URL = "https://clients3.google.com/generate_204"
        private const val SLOW_LATENCY_THRESHOLD_MS = 1500
        private const val SLOW_BANDWIDTH_THRESHOLD_KBPS = 500
        private const val PROBE_TIMEOUT_MS = 4000
    }

    private var connectivityChannel: MethodChannel? = null
    private var permissionsChannel: MethodChannel? = null

    private var connectivityManager: ConnectivityManager? = null
    private var networkCallback: ConnectivityManager.NetworkCallback? = null
    private val probeExecutor = Executors.newSingleThreadExecutor()
    private val probeGeneration = AtomicInteger(0)
    private var isMonitoringConnectivity = false

    private val nextRequestCode = AtomicInteger(2000)

    private data class PendingPermissionRequest(
        val requestedPermissions: List<String>,
        val resolvedStatuses: MutableMap<String, String>,
        val permissionToAndroidMap: Map<String, List<String>>,
        val isMultiple: Boolean,
        val result: MethodChannel.Result,
    )

    private val pendingPermissionRequests = mutableMapOf<Int, PendingPermissionRequest>()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        connectivityManager = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager

        connectivityChannel = MethodChannel(messenger, CONNECTIVITY_CHANNEL).also { channel ->
            channel.setMethodCallHandler(::handleConnectivityCall)
        }

        permissionsChannel = MethodChannel(messenger, PERMISSIONS_CHANNEL).also { channel ->
            channel.setMethodCallHandler(::handlePermissionCall)
        }
    }

    override fun onDestroy() {
        stopConnectivityMonitoring()
        probeExecutor.shutdownNow()
        pendingPermissionRequests.clear()
        connectivityChannel?.setMethodCallHandler(null)
        permissionsChannel?.setMethodCallHandler(null)
        super.onDestroy()
    }

    // -------------------------------------------------------------------------
    // CONNECTIVITY MONITOR (MethodChannel)
    // -------------------------------------------------------------------------

    private fun handleConnectivityCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "checkConnectivity" -> checkConnectivityAsync { payload ->
                result.success(payload)
            }

            "startMonitoring" -> {
                startConnectivityMonitoring()
                result.success(true)
            }

            "stopMonitoring" -> {
                stopConnectivityMonitoring()
                result.success(true)
            }

            else -> result.notImplemented()
        }
    }

    private fun startConnectivityMonitoring() {
        if (isMonitoringConnectivity) return
        val cm = connectivityManager ?: return

        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                emitConnectivityUpdate()
            }

            override fun onLost(network: Network) {
                // Immediately notify offline so UI updates without waiting for probe timeout.
                probeGeneration.incrementAndGet()
                val payload = mapOf<String, Any?>(
                    "status" to "offline",
                    "type" to "none",
                    "latencyMs" to null,
                    "downstreamKbps" to null,
                )
                runOnUiThread {
                    connectivityChannel?.invokeMethod("onConnectivityChanged", payload)
                }
            }

            override fun onCapabilitiesChanged(
                network: Network,
                networkCapabilities: NetworkCapabilities,
            ) {
                emitConnectivityUpdate()
            }
        }

        networkCallback = callback
        try {
            cm.registerDefaultNetworkCallback(callback)
            isMonitoringConnectivity = true
        } catch (_: Exception) {
            networkCallback = null
            isMonitoringConnectivity = false
        }

        emitConnectivityUpdate()
    }

    private fun stopConnectivityMonitoring() {
        if (!isMonitoringConnectivity) return
        val callback = networkCallback
        if (callback != null) {
            try {
                connectivityManager?.unregisterNetworkCallback(callback)
            } catch (_: Exception) {
                // Callback may already have been unregistered.
            }
        }
        networkCallback = null
        isMonitoringConnectivity = false
    }

    private fun emitConnectivityUpdate() {
        checkConnectivityAsync { payload ->
            connectivityChannel?.invokeMethod("onConnectivityChanged", payload)
        }
    }

    private fun checkConnectivityAsync(onComplete: (Map<String, Any?>) -> Unit) {
        val cm = connectivityManager
        val activeNetwork = cm?.activeNetwork
        val capabilities = if (activeNetwork != null) cm.getNetworkCapabilities(activeNetwork) else null

        val hasInternet = capabilities?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) == true
        val type = resolveNetworkType(capabilities)
        val downstreamKbps = capabilities?.linkDownstreamBandwidthKbps

        if (!hasInternet || type == "none") {
            probeGeneration.incrementAndGet()
            val offlinePayload = mapOf<String, Any?>(
                "status" to "offline",
                "type" to "none",
                "latencyMs" to null,
                "downstreamKbps" to null,
            )
            runOnUiThread { onComplete(offlinePayload) }
            return
        }

        val currentGen = probeGeneration.incrementAndGet()
        probeExecutor.execute {
            val latencyMs = measureReachabilityLatencyMs()
            if (currentGen != probeGeneration.get()) {
                // A newer network event superseded this probe.
                return@execute
            }

            val status = when {
                latencyMs == null -> "offline"
                latencyMs > SLOW_LATENCY_THRESHOLD_MS -> "slow"
                downstreamKbps != null && downstreamKbps in 1 until SLOW_BANDWIDTH_THRESHOLD_KBPS -> "slow"
                else -> "online"
            }

            val payload = mapOf<String, Any?>(
                "status" to status,
                "type" to type,
                "latencyMs" to latencyMs,
                "downstreamKbps" to downstreamKbps,
            )
            runOnUiThread { onComplete(payload) }
        }
    }

    private fun resolveNetworkType(capabilities: NetworkCapabilities?): String {
        if (capabilities == null) return "none"
        return when {
            capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
            capabilities.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "cellular"
            capabilities.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "ethernet"
            capabilities.hasTransport(NetworkCapabilities.TRANSPORT_VPN) -> "vpn"
            capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) -> "other"
            else -> "none"
        }
    }

    private fun measureReachabilityLatencyMs(): Int? {
        var connection: HttpURLConnection? = null
        return try {
            val start = System.currentTimeMillis()
            val url = URL(PROBE_URL)
            connection = (url.openConnection() as HttpURLConnection).apply {
                requestMethod = "HEAD"
                connectTimeout = PROBE_TIMEOUT_MS
                readTimeout = PROBE_TIMEOUT_MS
                instanceFollowRedirects = false
                useCaches = false
                setRequestProperty("Cache-Control", "no-cache")
                setRequestProperty("Connection", "close")
            }
            val responseCode = connection.responseCode
            val elapsed = (System.currentTimeMillis() - start).toInt()
            if (responseCode in 200..399) elapsed else null
        } catch (_: Exception) {
            null
        } finally {
            connection?.disconnect()
        }
    }

    // -------------------------------------------------------------------------
    // PERMISSION HANDLER (MethodChannel)
    // -------------------------------------------------------------------------

    private fun handlePermissionCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "checkStatus" -> {
                val permission = call.argument<String>("permission")
                if (permission.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "Missing 'permission' argument.", null)
                    return
                }
                result.success(checkPermissionStatus(permission))
            }

            "requestPermission" -> {
                val permission = call.argument<String>("permission")
                if (permission.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "Missing 'permission' argument.", null)
                    return
                }
                requestPermissionsInternal(listOf(permission), isMultiple = false, result = result)
            }

            "requestMultiple" -> {
                val permissions = call.argument<List<String>>("permissions")
                if (permissions == null) {
                    result.error("INVALID_ARGS", "Missing 'permissions' argument.", null)
                    return
                }
                requestPermissionsInternal(permissions, isMultiple = true, result = result)
            }

            "openAppSettings" -> result.success(openAppSettings())

            else -> result.notImplemented()
        }
    }

    private fun checkPermissionStatus(permissionName: String): String {
        if (permissionName == "notifications" && Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            return if (NotificationManagerCompat.from(this).areNotificationsEnabled()) {
                "granted"
            } else {
                "denied"
            }
        }

        val androidPermissions = mapToAndroidPermissions(permissionName)
        if (androidPermissions.isEmpty()) {
            return "unavailable"
        }

        val declared = getDeclaredManifestPermissions()
        val usablePermissions = androidPermissions.filter { declared.contains(it) }
        if (usablePermissions.isEmpty()) {
            return "unavailable"
        }

        val isGranted = if (permissionName == "location") {
            // Android 12+ lets users grant approximate location only.
            usablePermissions.any {
                ContextCompat.checkSelfPermission(this, it) == PackageManager.PERMISSION_GRANTED
            }
        } else {
            usablePermissions.all {
                ContextCompat.checkSelfPermission(this, it) == PackageManager.PERMISSION_GRANTED
            }
        }

        if (isGranted) return "granted"

        val wasRequested = wasPermissionRequestedBefore(permissionName)
        val shouldShowRationale = usablePermissions.any {
            ActivityCompat.shouldShowRequestPermissionRationale(this, it)
        }

        return if (wasRequested && !shouldShowRationale) "permanentlyDenied" else "denied"
    }

    private fun requestPermissionsInternal(
        permissionNames: List<String>,
        isMultiple: Boolean,
        result: MethodChannel.Result,
    ) {
        val resolvedStatuses = mutableMapOf<String, String>()
        val permissionToAndroidMap = mutableMapOf<String, List<String>>()
        val toRequest = linkedSetOf<String>()
        val declared = getDeclaredManifestPermissions()

        for (name in permissionNames) {
            val currentStatus = checkPermissionStatus(name)
            if (currentStatus == "granted" || currentStatus == "unavailable") {
                resolvedStatuses[name] = currentStatus
                continue
            }

            if (name == "notifications" && Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
                resolvedStatuses[name] = currentStatus
                continue
            }

            val usable = mapToAndroidPermissions(name).filter { declared.contains(it) }
            if (usable.isEmpty()) {
                resolvedStatuses[name] = "unavailable"
                continue
            }

            permissionToAndroidMap[name] = usable
            toRequest.addAll(usable)
            markPermissionRequested(name)
        }

        if (toRequest.isEmpty()) {
            if (isMultiple) {
                result.success(resolvedStatuses)
            } else {
                result.success(resolvedStatuses[permissionNames.first()] ?: "denied")
            }
            return
        }

        val requestCode = nextRequestCode.incrementAndGet()
        pendingPermissionRequests[requestCode] = PendingPermissionRequest(
            requestedPermissions = permissionNames,
            resolvedStatuses = resolvedStatuses,
            permissionToAndroidMap = permissionToAndroidMap,
            isMultiple = isMultiple,
            result = result,
        )

        ActivityCompat.requestPermissions(this, toRequest.toTypedArray(), requestCode)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)

        val pending = pendingPermissionRequests.remove(requestCode) ?: return
        val grantMap = mutableMapOf<String, Boolean>()
        for (i in permissions.indices) {
            grantMap[permissions[i]] =
                i < grantResults.size && grantResults[i] == PackageManager.PERMISSION_GRANTED
        }

        for ((name, androidPerms) in pending.permissionToAndroidMap) {
            val isGranted = if (name == "location") {
                androidPerms.any {
                    grantMap[it] == true ||
                        ContextCompat.checkSelfPermission(this, it) == PackageManager.PERMISSION_GRANTED
                }
            } else {
                androidPerms.all {
                    grantMap[it] == true ||
                        ContextCompat.checkSelfPermission(this, it) == PackageManager.PERMISSION_GRANTED
                }
            }

            pending.resolvedStatuses[name] = if (isGranted) {
                "granted"
            } else {
                val shouldShowRationale = androidPerms.any {
                    ActivityCompat.shouldShowRequestPermissionRationale(this, it)
                }
                if (shouldShowRationale) "denied" else "permanentlyDenied"
            }
        }

        if (pending.isMultiple) {
            pending.result.success(pending.resolvedStatuses)
        } else {
            val key = pending.requestedPermissions.first()
            pending.result.success(pending.resolvedStatuses[key] ?: "denied")
        }
    }

    private fun mapToAndroidPermissions(permissionName: String): List<String> {
        return when (permissionName) {
            "camera" -> listOf(Manifest.permission.CAMERA)
            "microphone" -> listOf(Manifest.permission.RECORD_AUDIO)
            "photos" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                listOf(Manifest.permission.READ_MEDIA_IMAGES)
            } else {
                listOf(Manifest.permission.READ_EXTERNAL_STORAGE)
            }

            "storage" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                listOf(
                    Manifest.permission.READ_MEDIA_IMAGES,
                    Manifest.permission.READ_MEDIA_VIDEO,
                    Manifest.permission.READ_MEDIA_AUDIO,
                )
            } else {
                listOf(Manifest.permission.READ_EXTERNAL_STORAGE)
            }

            "location" -> listOf(
                Manifest.permission.ACCESS_FINE_LOCATION,
                Manifest.permission.ACCESS_COARSE_LOCATION,
            )

            "locationAlways" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                listOf(Manifest.permission.ACCESS_BACKGROUND_LOCATION)
            } else {
                listOf(Manifest.permission.ACCESS_FINE_LOCATION)
            }

            "notifications" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                listOf(Manifest.permission.POST_NOTIFICATIONS)
            } else {
                emptyList()
            }

            "contacts" -> listOf(Manifest.permission.READ_CONTACTS)
            "phone" -> listOf(Manifest.permission.READ_PHONE_STATE)
            "calendar" -> listOf(
                Manifest.permission.READ_CALENDAR,
                Manifest.permission.WRITE_CALENDAR,
            )

            "bluetooth" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                listOf(
                    Manifest.permission.BLUETOOTH_SCAN,
                    Manifest.permission.BLUETOOTH_CONNECT,
                )
            } else {
                listOf(Manifest.permission.BLUETOOTH)
            }

            "bluetoothScan" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                listOf(Manifest.permission.BLUETOOTH_SCAN)
            } else {
                listOf(Manifest.permission.BLUETOOTH)
            }

            "bluetoothConnect" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                listOf(Manifest.permission.BLUETOOTH_CONNECT)
            } else {
                listOf(Manifest.permission.BLUETOOTH)
            }

            else -> emptyList()
        }
    }

    private fun getDeclaredManifestPermissions(): Set<String> {
        return try {
            val packageInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                packageManager.getPackageInfo(
                    packageName,
                    PackageManager.PackageInfoFlags.of(PackageManager.GET_PERMISSIONS.toLong()),
                )
            } else {
                @Suppress("DEPRECATION")
                packageManager.getPackageInfo(packageName, PackageManager.GET_PERMISSIONS)
            }
            packageInfo.requestedPermissions?.toSet() ?: emptySet()
        } catch (_: Exception) {
            emptySet()
        }
    }

    private fun wasPermissionRequestedBefore(permissionName: String): Boolean {
        return getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getBoolean("$PREF_REQUESTED_PREFIX$permissionName", false)
    }

    private fun markPermissionRequested(permissionName: String) {
        getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putBoolean("$PREF_REQUESTED_PREFIX$permissionName", true)
            .apply()
    }

    private fun openAppSettings(): Boolean {
        return try {
            val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                data = Uri.fromParts("package", packageName, null)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
    }
}
