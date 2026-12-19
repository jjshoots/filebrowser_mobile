package com.filebrowser_quantum_mobile

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.text.format.Formatter
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.text.NumberFormat

class TransferNotificationService : Service() {
    private val notifications by lazy { getSystemService(NotificationManager::class.java) }
    private val openApp by lazy {
        val intent = Intent.makeMainActivity(ComponentName(this, MainActivity::class.java))
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        PendingIntent.getActivity(this, 0, intent, PendingIntent.FLAG_IMMUTABLE)
    }
    private var displayed: Progress? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val initial = pendingStart
        pendingStart = null
        if (intent == null) {
            stopSelf(startId)
            return START_NOT_STICKY
        }

        val current = bridge?.progress
        // Android requires promotion even if the transfer ends before it delivers the start.
        val progress = current ?: initial ?: Progress(0, 0, -1, 0)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            notifications.createNotificationChannel(
                NotificationChannel(
                    CHANNEL_ID,
                    getString(R.string.transfer_notification_channel),
                    NotificationManager.IMPORTANCE_LOW,
                ).apply {
                    setSound(null, null)
                    enableVibration(false)
                },
            )
        }
        val promoted = try {
            ServiceCompat.startForeground(
                this,
                NOTIFICATION_ID,
                notification(progress, immediate = current != null),
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
            )
            true
        } catch (_: IllegalStateException) {
            false
        } catch (_: SecurityException) {
            false
        }
        if (promoted) {
            running = this
            displayed = progress
            if (current == null) finish()
        } else {
            bridge?.launchDeferred = true
            finish()
        }
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        suspendTransfers()
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        suspendTransfers()
    }

    private fun suspendTransfers() {
        val recipient = bridge
        recipient?.suspendUntilIdle()
        finish()
        recipient?.channel?.invokeMethod("timeout", null)
    }

    override fun onDestroy() {
        clearForeground()
        super.onDestroy()
    }

    private fun finish() {
        clearForeground()
        stopSelf()
    }

    private fun clearForeground() {
        if (running !== this) return
        running = null
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
    }

    private fun publish(progress: Progress, force: Boolean = false) {
        if (!force && displayed == progress) return
        notifications.notify(NOTIFICATION_ID, notification(progress, immediate = true))
        displayed = progress
    }

    private fun notification(progress: Progress, immediate: Boolean): Notification {
        val uploads = resources.getQuantityString(R.plurals.transfer_notification_uploads,
            progress.uploads, progress.uploads)
        val downloads = resources.getQuantityString(R.plurals.transfer_notification_downloads,
            progress.downloads, progress.downloads)
        val percent = if (progress.percent < 0) {
            getString(R.string.transfer_notification_unknown_progress)
        } else {
            NumberFormat.getPercentInstance().format(progress.percent / 100.0)
        }
        val speed = Formatter.formatShortFileSize(this, progress.bytesPerSecond)
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_transfer_notification)
            .setContentTitle(getString(R.string.transfer_notification_title, uploads, downloads))
            .setContentText(getString(R.string.transfer_notification_status, percent, speed))
            .setProgress(100, progress.percent.coerceAtLeast(0), progress.percent < 0)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setContentIntent(openApp)
            .setShowWhen(false)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .apply {
                if (immediate) setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            }
            .build()
    }

    private data class Progress(
        val uploads: Int,
        val downloads: Int,
        val percent: Int,
        val bytesPerSecond: Long,
    ) {
        val active: Boolean get() = uploads > 0 || downloads > 0

        companion object {
            fun parse(arguments: Any?): Progress? {
                val fields = arguments as? Map<*, *> ?: return null
                val uploads = fields.integer("uploads") ?: return null
                val downloads = fields.integer("downloads") ?: return null
                val percent = fields.integer("percent") ?: return null
                val speed = fields.integer("bytesPerSecond") ?: return null
                if (uploads !in 0L..Int.MAX_VALUE.toLong() ||
                    downloads !in 0L..Int.MAX_VALUE.toLong() || percent !in -1L..100L || speed < 0
                ) return null
                return Progress(uploads.toInt(), downloads.toInt(), percent.toInt(), speed)
            }

            private fun Map<*, *>.integer(key: String): Long? = when (val value = this[key]) {
                is Int -> value.toLong()
                is Long -> value
                else -> null
            }
        }
    }

    private class Bridge(val activity: FlutterFragmentActivity, messenger: BinaryMessenger) :
        DefaultLifecycleObserver {
        val channel = MethodChannel(messenger, METHOD_CHANNEL)
        var progress: Progress? = null
            private set
        var launchDeferred = false
        private var suspended = false
        private val permissionLauncher = activity.activityResultRegistry.register(
            "$METHOD_CHANNEL/permission", ActivityResultContracts.RequestPermission(),
        ) { granted ->
            if (granted) progress?.let { running?.publish(it, force = true) }
        }

        fun attach() {
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "update" -> {
                        val update = Progress.parse(call.arguments)
                        if (update == null) {
                            result.error(
                                "invalid_arguments",
                                "Provide valid transfer counts, progress, and speed.",
                                null,
                            )
                        } else {
                            if (!update.active) stop()
                            else if (!suspended) {
                                progress = update
                                show()
                            }
                            result.success(null)
                        }
                    }
                    "stop" -> {
                        stop()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
            activity.lifecycle.addObserver(this)
        }

        fun detach() {
            activity.lifecycle.removeObserver(this)
            channel.setMethodCallHandler(null)
            permissionLauncher.unregister()
            stop()
        }

        fun suspendUntilIdle() {
            progress = null
            suspended = true
        }

        override fun onResume(owner: LifecycleOwner) {
            launchDeferred = false
            show()
        }

        override fun onDestroy(owner: LifecycleOwner) {
            unregister(activity)
        }

        private fun stop() {
            progress = null
            suspended = false
            launchDeferred = false
            running?.finish()
        }

        private fun show() {
            val current = progress ?: return
            running?.let {
                it.publish(current)
                return
            }
            if (pendingStart != null || launchDeferred || activity.isFinishing ||
                !activity.lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)
            ) return

            pendingStart = current
            val context = activity.applicationContext
            val intent = Intent(context, TransferNotificationService::class.java)
            val started = try {
                val component = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
                component != null
            } catch (_: IllegalStateException) {
                false
            } catch (_: SecurityException) {
                false
            }
            if (!started) {
                pendingStart = null
                launchDeferred = true
                return
            }
            requestNotificationsOnce()
        }

        private fun requestNotificationsOnce() {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
            val permission = Manifest.permission.POST_NOTIFICATIONS
            if (activity.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED ||
                activity.shouldShowRequestPermissionRationale(permission)
            ) return
            val preferences = activity.getSharedPreferences(CHANNEL_ID, MODE_PRIVATE)
            if (preferences.getBoolean(PERMISSION_REQUESTED, false)) return
            // Save the attempt before the dialog can outlive the activity.
            if (!preferences.edit().putBoolean(PERMISSION_REQUESTED, true).commit()) return
            permissionLauncher.launch(permission)
        }
    }

    companion object {
        private const val METHOD_CHANNEL = "net.ametsuyu.files/transfers"
        private const val CHANNEL_ID = "transfer_progress"
        private const val NOTIFICATION_ID = 0x46494c45
        private const val PERMISSION_REQUESTED = "notification_permission_requested"

        // Android dispatches the service lifecycle and this channel on the main thread.
        private var bridge: Bridge? = null
        private var pendingStart: Progress? = null
        private var running: TransferNotificationService? = null

        fun register(activity: FlutterFragmentActivity, messenger: BinaryMessenger) {
            bridge?.detach()
            bridge = Bridge(activity, messenger).also { it.attach() }
        }

        fun unregister(activity: FlutterFragmentActivity) {
            val current = bridge ?: return
            if (current.activity !== activity) return
            bridge = null
            current.detach()
        }
    }
}
