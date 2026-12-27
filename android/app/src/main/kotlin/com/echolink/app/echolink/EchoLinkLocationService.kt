package com.echolink.app.echolink

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Bundle
import android.os.IBinder
import android.os.Looper
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedReader
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.random.Random

/**
 * Native Android foreground service (`foregroundServiceType="location"`) that keeps
 * EchoLink's adaptive GPS sharing alive across Home, app switching, screen lock,
 * and Recent-apps removal while preserving explicit user consent and Stop controls.
 */
class EchoLinkLocationService : Service() {

    companion object {
        private const val TAG = "EchoLinkLocation"
        const val CHANNEL_ID = "echolink_live_location"
        const val NOTIFICATION_ID = 4102
        const val PREFS_NAME = "echolink_location_prefs"

        const val KEY_IS_SHARING = "is_sharing"
        const val KEY_PAIR_ID = "pair_id"
        const val KEY_TRANSMITTER_UID = "transmitter_user_id"
        const val KEY_WORKER_BASE_URL = "worker_base_url"
        const val KEY_ID_TOKEN = "id_token"
        const val KEY_SESSION_GENERATION = "session_generation"
        const val KEY_LAST_UPLOADED_AT = "last_uploaded_at"
        const val KEY_LAST_RECORD_JSON = "last_record_json"

        const val ACTION_START = "com.echolink.app.action.START_LOCATION"
        const val ACTION_STOP = "com.echolink.app.action.STOP_LOCATION"
        const val ACTION_STOP_FROM_NOTIFICATION = "com.echolink.app.action.STOP_LOCATION_NOTIFICATION"
        const val ACTION_UPDATE_TOKEN = "com.echolink.app.action.UPDATE_LOCATION_TOKEN"
        const val ACTION_FLUSH = "com.echolink.app.action.FLUSH_LOCATION"

        const val BROADCAST_LOCATION_STOP_REQUESTED = "com.echolink.app.broadcast.LOCATION_STOP_REQUESTED"
        const val BROADCAST_LOCATION_STATE = "com.echolink.app.broadcast.LOCATION_STATE"

        const val EXTRA_PAIR_ID = "pairId"
        const val EXTRA_TRANSMITTER_UID = "transmitterUserId"
        const val EXTRA_WORKER_BASE_URL = "workerBaseUrl"
        const val EXTRA_ID_TOKEN = "idToken"
        const val EXTRA_SESSION_GENERATION = "sessionGeneration"

        private const val MIN_TIME_MS = 5000L
        private const val MIN_DISTANCE_M = 5.0f

        @Volatile
        var isServiceRunning: Boolean = false
            private set

        fun start(
            context: Context,
            pairId: String,
            transmitterUserId: String,
            workerBaseUrl: String,
            idToken: String,
            sessionGeneration: Int = 0,
        ) {
            val intent = Intent(context, EchoLinkLocationService::class.java).apply {
                action = ACTION_START
                putExtra(EXTRA_PAIR_ID, pairId)
                putExtra(EXTRA_TRANSMITTER_UID, transmitterUserId)
                putExtra(EXTRA_WORKER_BASE_URL, workerBaseUrl)
                putExtra(EXTRA_ID_TOKEN, idToken)
                putExtra(EXTRA_SESSION_GENERATION, sessionGeneration)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun updateToken(context: Context, idToken: String) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            prefs.edit().putString(KEY_ID_TOKEN, idToken).apply()
            if (isServiceRunning && prefs.getBoolean(KEY_IS_SHARING, false)) {
                val intent = Intent(context, EchoLinkLocationService::class.java).apply {
                    action = ACTION_UPDATE_TOKEN
                    putExtra(EXTRA_ID_TOKEN, idToken)
                }
                context.startService(intent)
            }
        }

        fun flush(context: Context) {
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            if (isServiceRunning && prefs.getBoolean(KEY_IS_SHARING, false)) {
                val intent = Intent(context, EchoLinkLocationService::class.java).apply {
                    action = ACTION_FLUSH
                }
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            isServiceRunning = false
            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            prefs.edit().putBoolean(KEY_IS_SHARING, false).apply()
            context.stopService(Intent(context, EchoLinkLocationService::class.java))
        }

        fun isSharingActive(context: Context): Boolean {
            return isServiceRunning && context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .getBoolean(KEY_IS_SHARING, false)
        }
    }

    private val ioExecutor = Executors.newSingleThreadExecutor()
    private val isFlushing = AtomicBoolean(false)
    private var locationManager: LocationManager? = null
    private var connectivityManager: ConnectivityManager? = null
    private var networkCallback: ConnectivityManager.NetworkCallback? = null
    private var dbHelper: LocationQueueDbHelper? = null
    private var lastRecordedMs: Long = 0L
    private var lastError: String? = null

    private val locationListener = object : LocationListener {
        override fun onLocationChanged(location: Location) {
            handleNativeLocation(location)
        }

        @Deprecated("Deprecated in Java")
        override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
        override fun onProviderEnabled(provider: String) {}
        override fun onProviderDisabled(provider: String) {}
    }

    override fun onCreate() {
        super.onCreate()
        dbHelper = LocationQueueDbHelper(applicationContext)
        locationManager = getSystemService(Context.LOCATION_SERVICE) as LocationManager
        connectivityManager = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

        when (intent?.action) {
            ACTION_STOP_FROM_NOTIFICATION -> {
                Log.i(TAG, "Service stop requested from notification.")
                prefs.edit().putBoolean(KEY_IS_SHARING, false).apply()
                stopLocationUpdates()
                unregisterNetworkMonitor()
                sendBroadcast(Intent(BROADCAST_LOCATION_STOP_REQUESTED).setPackage(packageName))
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                return START_NOT_STICKY
            }

            ACTION_STOP -> {
                Log.i(TAG, "Service stop requested via ACTION_STOP.")
                prefs.edit().putBoolean(KEY_IS_SHARING, false).apply()
                stopLocationUpdates()
                unregisterNetworkMonitor()
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                return START_NOT_STICKY
            }

            ACTION_UPDATE_TOKEN -> {
                val token = intent.getStringExtra(EXTRA_ID_TOKEN) ?: ""
                if (token.isNotEmpty()) {
                    Log.i(TAG, "Received refreshed Firebase ID token from Flutter.")
                    prefs.edit().putString(KEY_ID_TOKEN, token).apply()
                    ioExecutor.execute { flushPendingInternal() }
                }
                return START_STICKY
            }

            ACTION_FLUSH -> {
                Log.i(TAG, "Manual pending location flush requested.")
                ioExecutor.execute { flushPendingInternal() }
                return START_STICKY
            }

            ACTION_START -> {
                val pairId = intent.getStringExtra(EXTRA_PAIR_ID) ?: ""
                val transmitterUid = intent.getStringExtra(EXTRA_TRANSMITTER_UID) ?: ""
                val workerBaseUrl = intent.getStringExtra(EXTRA_WORKER_BASE_URL) ?: ""
                val idToken = intent.getStringExtra(EXTRA_ID_TOKEN) ?: ""
                val sessionGeneration = intent.getIntExtra(EXTRA_SESSION_GENERATION, 0)
                if (pairId.isEmpty() || transmitterUid.isEmpty()) {
                    Log.w(TAG, "ACTION_START missing pairId or transmitterUid; stopping.")
                    enterMinimalForegroundBeforeStop()
                    stopForeground(STOP_FOREGROUND_REMOVE)
                    stopSelf()
                    return START_NOT_STICKY
                }
                Log.i(TAG, "Service starting (ACTION_START) for pairId=$pairId")
                prefs.edit()
                    .putBoolean(KEY_IS_SHARING, true)
                    .putString(KEY_PAIR_ID, pairId)
                    .putString(KEY_TRANSMITTER_UID, transmitterUid)
                    .putString(KEY_WORKER_BASE_URL, workerBaseUrl)
                    .putString(KEY_ID_TOKEN, idToken)
                    .putInt(KEY_SESSION_GENERATION, sessionGeneration)
                    .apply()

                if (!promoteToForeground()) {
                    return START_NOT_STICKY
                }
                startLocationUpdates()
                registerNetworkMonitor()
                ioExecutor.execute { flushPendingInternal() }
                return START_STICKY
            }

            else -> {
                // Process/service recreation by Android: resume ONLY if user did not stop.
                val isSharing = prefs.getBoolean(KEY_IS_SHARING, false)
                Log.i(TAG, "onStartCommand(null/recreate): isSharing=$isSharing")
                if (!isSharing) {
                    enterMinimalForegroundBeforeStop()
                    stopForeground(STOP_FOREGROUND_REMOVE)
                    stopSelf()
                    return START_NOT_STICKY
                }
                val pairId = prefs.getString(KEY_PAIR_ID, "") ?: ""
                val transmitterUid = prefs.getString(KEY_TRANSMITTER_UID, "") ?: ""
                if (pairId.isEmpty() || transmitterUid.isEmpty()) {
                    prefs.edit().putBoolean(KEY_IS_SHARING, false).apply()
                    enterMinimalForegroundBeforeStop()
                    stopForeground(STOP_FOREGROUND_REMOVE)
                    stopSelf()
                    return START_NOT_STICKY
                }
                if (!promoteToForeground()) {
                    return START_NOT_STICKY
                }
                startLocationUpdates()
                registerNetworkMonitor()
                ioExecutor.execute { flushPendingInternal() }
                return START_STICKY
            }
        }
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        val isSharing = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getBoolean(KEY_IS_SHARING, false)
        Log.i(TAG, "onTaskRemoved: app swiped from Recents (isSharing=$isSharing)")
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        isServiceRunning = false
        Log.i(TAG, "Service onDestroy() called.")
        stopLocationUpdates()
        unregisterNetworkMonitor()
        ioExecutor.shutdownNow()
        dbHelper?.close()
        super.onDestroy()
    }

    private fun enterMinimalForegroundBeforeStop() {
        val hasFine = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.ACCESS_FINE_LOCATION
        ) == PackageManager.PERMISSION_GRANTED
        val hasCoarse = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.ACCESS_COARSE_LOCATION
        ) == PackageManager.PERMISSION_GRANTED
        if (!hasFine && !hasCoarse) {
            Log.w(TAG, "Skipping location foreground service start: location permission not granted.")
            return
        }
        try {
            ensureChannel()
            val notification = buildNotification()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } catch (e: Exception) {
            Log.w(TAG, "Could not enter minimal location foreground before stop: ${e.message}")
        }
    }

    private fun promoteToForeground(): Boolean {
        val hasFine = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.ACCESS_FINE_LOCATION
        ) == PackageManager.PERMISSION_GRANTED
        val hasCoarse = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.ACCESS_COARSE_LOCATION
        ) == PackageManager.PERMISSION_GRANTED

        if (!hasFine && !hasCoarse) {
            Log.w(TAG, "Cannot start location FGS: location permission not granted.")
            getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putBoolean(KEY_IS_SHARING, false)
                .apply()
            lastError = "Location permission is required to share GPS."
            broadcastState()
            stopSelf()
            return false
        }

        ensureChannel()
        val notification = buildNotification()
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION
                )
                Log.i(TAG, "Foreground notification started (id=$NOTIFICATION_ID, type=location).")
            } else {
                startForeground(NOTIFICATION_ID, notification)
                Log.i(TAG, "Foreground notification started (id=$NOTIFICATION_ID, legacy).")
            }
            isServiceRunning = true
            true
        } catch (se: SecurityException) {
            Log.e(TAG, "SecurityException starting location FGS: ${se.message}")
            isServiceRunning = false
            getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putBoolean(KEY_IS_SHARING, false)
                .apply()
            lastError = "Open EchoLink and tap Share GPS to start location sharing."
            broadcastState()
            stopSelf()
            false
        } catch (e: Exception) {
            Log.e(TAG, "Failed to start location FGS: ${e.message}")
            isServiceRunning = false
            getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putBoolean(KEY_IS_SHARING, false)
                .apply()
            lastError = "Unable to start location sharing in background; tap Share GPS while app is open."
            broadcastState()
            stopSelf()
            false
        }
    }

    private fun startLocationUpdates() {
        val hasFine = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.ACCESS_FINE_LOCATION
        ) == PackageManager.PERMISSION_GRANTED
        val hasCoarse = ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.ACCESS_COARSE_LOCATION
        ) == PackageManager.PERMISSION_GRANTED

        if (!hasFine && !hasCoarse) {
            lastError = "Location permission missing for background GPS."
            broadcastState()
            return
        }

        val lm = locationManager ?: return
        stopLocationUpdates()

        try {
            if (lm.isProviderEnabled(LocationManager.GPS_PROVIDER)) {
                lm.requestLocationUpdates(
                    LocationManager.GPS_PROVIDER,
                    MIN_TIME_MS,
                    MIN_DISTANCE_M,
                    locationListener,
                    Looper.getMainLooper()
                )
                Log.i(TAG, "Registered GPS_PROVIDER updates (minTime=${MIN_TIME_MS}ms, minDist=${MIN_DISTANCE_M}m).")
            }
            if (lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER)) {
                lm.requestLocationUpdates(
                    LocationManager.NETWORK_PROVIDER,
                    10000L,
                    10.0f,
                    locationListener,
                    Looper.getMainLooper()
                )
                Log.i(TAG, "Registered NETWORK_PROVIDER fallback updates.")
            }
            val lastKnown = lm.getLastKnownLocation(LocationManager.GPS_PROVIDER)
                ?: lm.getLastKnownLocation(LocationManager.NETWORK_PROVIDER)
            if (lastKnown != null && (System.currentTimeMillis() - lastKnown.time) <= 60_000L) {
                handleNativeLocation(lastKnown)
            } else if (lastKnown != null) {
                Log.i(TAG, "Skipping stale lastKnown location (ageMs=${System.currentTimeMillis() - lastKnown.time}).")
            }
        } catch (se: SecurityException) {
            Log.e(TAG, "SecurityException starting LocationManager updates: ${se.message}")
            lastError = se.message ?: "Location permission denied."
            broadcastState()
        }
    }

    private fun stopLocationUpdates() {
        try {
            locationManager?.removeUpdates(locationListener)
            Log.i(TAG, "Unregistered LocationManager updates.")
        } catch (_: Exception) {
        }
    }

    private fun handleNativeLocation(location: Location) {
        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (!prefs.getBoolean(KEY_IS_SHARING, false)) return

        val pairId = prefs.getString(KEY_PAIR_ID, "") ?: ""
        val transmitterUid = prefs.getString(KEY_TRANSMITTER_UID, "") ?: ""
        if (pairId.isEmpty() || transmitterUid.isEmpty()) return

        val lat = location.latitude
        val lng = location.longitude
        val accuracy = location.accuracy.toDouble()
        if (lat.isNaN() || lng.isNaN() || accuracy.isNaN() || accuracy < 0) return
        if (lat < -90.0 || lat > 90.0 || lng < -180.0 || lng > 180.0) return
        if (lat == 0.0 && lng == 0.0) return

        val fixMs = if (location.time > 0) location.time else System.currentTimeMillis()
        if (lastRecordedMs > 0L && kotlin.math.abs(fixMs - lastRecordedMs) < 900L) {
            return
        }
        lastRecordedMs = fixMs

        val isoTime = formatIsoUtc(fixMs)
        val hexRand = Random.nextInt(0x1000000).toString(16).padStart(6, '0')
        val recordId = "$fixMs-$hexRand"

        val recordJson = JSONObject().apply {
            put("id", recordId)
            put("pairId", pairId)
            put("transmitterUserId", transmitterUid)
            put("latitude", lat)
            put("longitude", lng)
            put("accuracy", accuracy)
            put("recordedAt", isoTime)
        }.toString()

        ioExecutor.execute {
            val helper = dbHelper ?: return@execute
            helper.insertPending(
                id = recordId,
                pairId = pairId,
                transmitterUserId = transmitterUid,
                latitude = lat,
                longitude = lng,
                accuracy = accuracy,
                recordedAt = isoTime
            )
            val pendingNow = helper.countPending(pairId)
            Log.i(
                TAG,
                "GPS fix persisted locally: provider=${location.provider} acc=${accuracy.toInt()}m ts=$isoTime pending=$pendingNow"
            )
            prefs.edit().putString(KEY_LAST_RECORD_JSON, recordJson).apply()
            broadcastState()
            flushPendingInternal()
        }
    }

    private fun flushPendingInternal() {
        if (!isFlushing.compareAndSet(false, true)) return
        try {
            val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val pairId = prefs.getString(KEY_PAIR_ID, "") ?: ""
            val baseUrl = (prefs.getString(KEY_WORKER_BASE_URL, "") ?: "").trimEnd('/')
            var idToken = prefs.getString(KEY_ID_TOKEN, "") ?: ""
            if (pairId.isEmpty() || baseUrl.isEmpty()) {
                Log.w(TAG, "flushPendingInternal skipped: missing pairId or workerBaseUrl.")
                return
            }
            if (idToken.isEmpty()) {
                idToken = refreshFirebaseIdTokenNatively() ?: ""
                if (idToken.isEmpty()) {
                    Log.w(TAG, "Authentication failure: no Firebase ID token available for upload.")
                    lastError = "Authentication token missing; sign in again."
                    broadcastState()
                    return
                }
            }
            if (!isNetworkAvailable()) {
                Log.i(TAG, "Network unavailable; keeping pending GPS fixes in SQLite.")
                lastError = "Offline; queued locally."
                broadcastState()
                return
            }

            val helper = dbHelper ?: return
            while (true) {
                val batch = helper.getPendingBatch(pairId, 50)
                if (batch.isEmpty()) break

                val recordsArray = JSONArray()
                val ids = mutableListOf<String>()
                for (row in batch) {
                    ids.add(row.id)
                    recordsArray.put(
                        JSONObject().apply {
                            put("id", row.id)
                            put("pairId", row.pairId)
                            put("transmitterUserId", row.transmitterUserId)
                            put("latitude", row.latitude)
                            put("longitude", row.longitude)
                            put("accuracy", row.accuracy)
                            put("recordedAt", row.recordedAt)
                        }
                    )
                }

                val sessionGeneration = prefs.getInt(KEY_SESSION_GENERATION, 0)
                val payload = JSONObject().apply {
                    put("pairId", pairId)
                    put("sessionGeneration", sessionGeneration)
                    put("records", recordsArray)
                }.toString()

                var uploadResult = postBatch("$baseUrl/location/batch", idToken, payload)
                if (uploadResult.code == 401) {
                    Log.w(TAG, "Upload received HTTP 401; attempting native Firebase token refresh.")
                    val refreshed = refreshFirebaseIdTokenNatively()
                    if (!refreshed.isNullOrEmpty()) {
                        idToken = refreshed
                        uploadResult = postBatch("$baseUrl/location/batch", idToken, payload)
                    }
                }
                if (!uploadResult.ok) {
                    if (uploadResult.code == 403 || uploadResult.code == 410) {
                        if (uploadResult.code == 410) {
                            Log.w(TAG, "Batch upload received HTTP 410 (history deleted by listener); clearing queue and stopping.")
                            helper.deletePairRecords(pairId)
                            lastError = "Location sharing stopped: partner deleted history."
                        } else {
                            Log.w(TAG, "Batch upload received HTTP 403 (unpaired/unauthorized); stopping location sharing.")
                            lastError = "Location sharing stopped: pair is no longer active."
                        }
                        prefs.edit().putBoolean(KEY_IS_SHARING, false).apply()
                        isServiceRunning = false
                        stopLocationUpdates()
                        unregisterNetworkMonitor()
                        broadcastState()
                        stopForeground(STOP_FOREGROUND_REMOVE)
                        stopSelf()
                        break
                    }
                    Log.w(TAG, "Batch upload failed (size=${batch.size}): ${uploadResult.error}")
                    lastError = uploadResult.error ?: "Upload deferred; pending records preserved."
                    broadcastState()
                    break
                }

                helper.markSynced(ids)
                val uploadedIso = formatIsoUtc(System.currentTimeMillis())
                prefs.edit().putString(KEY_LAST_UPLOADED_AT, uploadedIso).apply()
                lastError = null
                Log.i(TAG, "Batch upload succeeded: HTTP ${uploadResult.code}, synced=${ids.size} rows.")
                broadcastState()
            }
        } finally {
            isFlushing.set(false)
        }
    }

    private fun refreshFirebaseIdTokenNatively(): String? {
        return try {
            val authClass = Class.forName("com.google.firebase.auth.FirebaseAuth")
            val auth = authClass.getMethod("getInstance").invoke(null) ?: return null
            val user = authClass.getMethod("getCurrentUser").invoke(auth)
            if (user == null) {
                Log.w(TAG, "Native auth refresh failed: no signed-in FirebaseUser.")
                return null
            }
            val tokenTask = user.javaClass
                .getMethod("getIdToken", Boolean::class.javaPrimitiveType)
                .invoke(user, true)
            val tasksClass = Class.forName("com.google.android.gms.tasks.Tasks")
            val taskClass = Class.forName("com.google.android.gms.tasks.Task")
            val result = tasksClass
                .getMethod("await", taskClass, Long::class.javaPrimitiveType, TimeUnit::class.java)
                .invoke(null, tokenTask, 10L, TimeUnit.SECONDS)
            val freshToken = result?.javaClass?.getMethod("getToken")?.invoke(result) as? String
            if (!freshToken.isNullOrEmpty()) {
                getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                    .edit()
                    .putString(KEY_ID_TOKEN, freshToken)
                    .apply()
                Log.i(TAG, "Refreshed Firebase ID token natively.")
                freshToken
            } else {
                Log.w(TAG, "Native auth refresh returned empty token.")
                null
            }
        } catch (e: Exception) {
            Log.w(TAG, "Native Firebase token refresh failed: ${e.message}")
            null
        }
    }

    private data class UploadResult(val ok: Boolean, val code: Int, val error: String?)

    private fun postBatch(urlStr: String, idToken: String, body: String): UploadResult {
        var conn: HttpURLConnection? = null
        return try {
            val url = URL(urlStr)
            conn = (url.openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                connectTimeout = 10000
                readTimeout = 12000
                doOutput = true
                setRequestProperty("Authorization", "Bearer $idToken")
                setRequestProperty("Content-Type", "application/json")
            }
            OutputStreamWriter(conn.outputStream, Charsets.UTF_8).use { writer ->
                writer.write(body)
                writer.flush()
            }
            val code = conn.responseCode
            if (code in 200..299) {
                UploadResult(ok = true, code = code, error = null)
            } else {
                val errBody = try {
                    BufferedReader(InputStreamReader(conn.errorStream ?: conn.inputStream)).readText()
                } catch (_: Exception) {
                    ""
                }
                UploadResult(ok = false, code = code, error = "HTTP $code ${errBody.take(120)}")
            }
        } catch (e: Exception) {
            UploadResult(ok = false, code = 0, error = e.message ?: "Network error; queued locally.")
        } finally {
            conn?.disconnect()
        }
    }

    private fun isNetworkAvailable(): Boolean {
        val cm = connectivityManager ?: return false
        val network = cm.activeNetwork ?: return false
        val caps = cm.getNetworkCapabilities(network) ?: return false
        return caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
    }

    private fun registerNetworkMonitor() {
        if (networkCallback != null) return
        val cm = connectivityManager ?: return
        val cb = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                ioExecutor.execute { flushPendingInternal() }
            }
        }
        networkCallback = cb
        try {
            cm.registerDefaultNetworkCallback(cb)
        } catch (_: Exception) {
        }
    }

    private fun unregisterNetworkMonitor() {
        val cb = networkCallback ?: return
        networkCallback = null
        try {
            connectivityManager?.unregisterNetworkCallback(cb)
        } catch (_: Exception) {
        }
    }

    private fun broadcastState() {
        val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val pairId = prefs.getString(KEY_PAIR_ID, "") ?: ""
        val pendingCount = if (pairId.isNotEmpty()) dbHelper?.countPending(pairId) ?: 0 else 0
        val intent = Intent(BROADCAST_LOCATION_STATE).apply {
            setPackage(packageName)
            putExtra("isSharing", prefs.getBoolean(KEY_IS_SHARING, false))
            putExtra("pendingCount", pendingCount)
            putExtra("lastUploadedAt", prefs.getString(KEY_LAST_UPLOADED_AT, null))
            putExtra("lastRecordJson", prefs.getString(KEY_LAST_RECORD_JSON, null))
            putExtra("lastError", lastError)
        }
        sendBroadcast(intent)
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(NotificationManager::class.java)
            if (manager.getNotificationChannel(CHANNEL_ID) == null) {
                val channel = NotificationChannel(
                    CHANNEL_ID,
                    "EchoLink Live Location",
                    NotificationManager.IMPORTANCE_LOW
                ).apply {
                    description = "Shown while EchoLink is sharing your live GPS location."
                    setShowBadge(false)
                }
                manager.createNotificationChannel(channel)
            }
        }
    }

    private fun buildNotification(): Notification {
        val openAppIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val openPendingIntent = PendingIntent.getActivity(
            this,
            10,
            openAppIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val stopIntent = Intent(this, EchoLinkLocationService::class.java).apply {
            action = ACTION_STOP_FROM_NOTIFICATION
        }
        val stopPendingIntent = PendingIntent.getService(
            this,
            11,
            stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("EchoLink is sharing location")
            .setContentText("Adaptive GPS updates active for your paired partner")
            .setSmallIcon(android.R.drawable.ic_menu_mylocation)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(openPendingIntent)
            .addAction(
                android.R.drawable.ic_menu_close_clear_cancel,
                "Stop Sharing",
                stopPendingIntent
            )
            .build()
    }

    private fun formatIsoUtc(millis: Long): String {
        val fmt = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US)
        fmt.timeZone = TimeZone.getTimeZone("UTC")
        return fmt.format(Date(millis))
    }

    private data class QueuedLocationRow(
        val id: String,
        val pairId: String,
        val transmitterUserId: String,
        val latitude: Double,
        val longitude: Double,
        val accuracy: Double,
        val recordedAt: String,
    )

    /**
     * Shares the exact `echolink_locations.db` / `location_queue` schema with
     * Flutter's `LocalLocationDatabase` (`sqflite`).
     */
    private class LocationQueueDbHelper(context: Context) :
        SQLiteOpenHelper(context, "echolink_locations.db", null, 1) {

        override fun onCreate(db: SQLiteDatabase) {
            db.execSQL(
                """
                CREATE TABLE IF NOT EXISTS location_queue (
                    id TEXT PRIMARY KEY,
                    pair_id TEXT NOT NULL,
                    transmitter_user_id TEXT NOT NULL,
                    latitude REAL NOT NULL,
                    longitude REAL NOT NULL,
                    accuracy REAL NOT NULL,
                    recorded_at TEXT NOT NULL,
                    sync_status TEXT NOT NULL
                )
                """.trimIndent()
            )
            db.execSQL(
                """
                CREATE INDEX IF NOT EXISTS idx_location_queue_pending
                    ON location_queue (pair_id, sync_status, recorded_at ASC)
                """.trimIndent()
            )
        }

        override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {}

        fun insertPending(
            id: String,
            pairId: String,
            transmitterUserId: String,
            latitude: Double,
            longitude: Double,
            accuracy: Double,
            recordedAt: String,
        ) {
            val values = ContentValues().apply {
                put("id", id)
                put("pair_id", pairId)
                put("transmitter_user_id", transmitterUserId)
                put("latitude", latitude)
                put("longitude", longitude)
                put("accuracy", accuracy)
                put("recorded_at", recordedAt)
                put("sync_status", "pending")
            }
            writableDatabase.insertWithOnConflict(
                "location_queue",
                null,
                values,
                SQLiteDatabase.CONFLICT_IGNORE
            )
        }

        fun getPendingBatch(pairId: String, limit: Int): List<QueuedLocationRow> {
            val rows = mutableListOf<QueuedLocationRow>()
            readableDatabase.query(
                "location_queue",
                arrayOf("id", "pair_id", "transmitter_user_id", "latitude", "longitude", "accuracy", "recorded_at"),
                "pair_id = ? AND sync_status = ?",
                arrayOf(pairId, "pending"),
                null,
                null,
                "recorded_at ASC",
                limit.toString()
            ).use { cursor ->
                while (cursor.moveToNext()) {
                    rows.add(
                        QueuedLocationRow(
                            id = cursor.getString(0),
                            pairId = cursor.getString(1),
                            transmitterUserId = cursor.getString(2),
                            latitude = cursor.getDouble(3),
                            longitude = cursor.getDouble(4),
                            accuracy = cursor.getDouble(5),
                            recordedAt = cursor.getString(6),
                        )
                    )
                }
            }
            return rows
        }

        fun markSynced(ids: List<String>) {
            if (ids.isEmpty()) return
            val placeholders = ids.joinToString(",") { "?" }
            writableDatabase.execSQL(
                "DELETE FROM location_queue WHERE id IN ($placeholders) OR sync_status = 'synced'",
                ids.toTypedArray()
            )
        }

        fun deletePairRecords(pairId: String) {
            writableDatabase.execSQL(
                "DELETE FROM location_queue WHERE pair_id = ?",
                arrayOf(pairId)
            )
        }

        fun countPending(pairId: String): Int {
            readableDatabase.rawQuery(
                "SELECT COUNT(*) FROM location_queue WHERE pair_id = ? AND sync_status = ?",
                arrayOf(pairId, "pending")
            ).use { cursor ->
                return if (cursor.moveToFirst()) cursor.getInt(0) else 0
            }
        }
    }
}
