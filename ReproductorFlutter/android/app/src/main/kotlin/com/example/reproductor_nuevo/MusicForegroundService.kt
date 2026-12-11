package com.example.reproductor_nuevo

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.media.session.MediaSession
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.media.app.NotificationCompat.MediaStyle

class MusicForegroundService : Service() {

    companion object {
        const val CHANNEL_ID = "music_player_channel"
        const val NOTIFICATION_ID = 1
        const val ACTION_UPDATE = "com.example.reproductor_nuevo.action.UPDATE"
        const val ACTION_STOP = "com.example.reproductor_nuevo.action.STOP"

        fun requestUpdate(context: Context) {
            val intent = Intent(context, MusicForegroundService::class.java).apply {
                action = ACTION_UPDATE
            }
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    @Suppress("DEPRECATION")
                    context.startService(intent)
                }
            } catch (_: Exception) {
                // App may be in background with start restrictions; ignore.
            }
        }
    }

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                stopForegroundSafely()
                stopSelf()
                return START_NOT_STICKY
            }
            else -> {
                try {
                    val notification = buildNotification()
                    startForeground(NOTIFICATION_ID, notification)
                } catch (e: Exception) {
                    e.printStackTrace()
                    stopSelf()
                    return START_NOT_STICKY
                }
            }
        }
        return START_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onTaskRemoved(rootIntent: Intent?) {
        // Keep notification/service lifecycle controlled by playback state from activity.
        super.onTaskRemoved(rootIntent)
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Reproductor",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Control de reproducción musical"
                setShowBadge(false)
                setSound(null, null)
                enableVibration(false)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(): Notification {
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
            ?: Intent(this, MainActivity::class.java).apply {
                action = Intent.ACTION_MAIN
                addCategory(Intent.CATEGORY_LAUNCHER)
            }
        val pendingIntent = PendingIntent.getActivity(
            this, 0, launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        fun mediaPendingIntent(action: String, requestCode: Int): PendingIntent {
            val i = Intent(this, MediaButtonReceiver::class.java).apply {
                this.action = "com.example.reproductor_nuevo.$action"
            }
            return PendingIntent.getBroadcast(
                this, requestCode, i,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        }

        val stopPendingIntent = PendingIntent.getService(
            this,
            100,
            Intent(this, MusicForegroundService::class.java).apply { action = ACTION_STOP },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val state = MusicState
        val isPlaying = state.isPlaying
        val title = state.title.ifBlank { "Reproduciendo" }
        val artist = state.artist.ifBlank { "Música" }

        val style = MediaStyle().setShowActionsInCompactView(0, 1, 2)
        state.mediaSessionToken?.let { style.setMediaSession(it) }

        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText(artist)
            .setSubText(if (isPlaying) "Reproduciendo" else "En pausa")
            .setLargeIcon(state.albumArtBitmap)
            .setContentIntent(pendingIntent)
            .setOngoing(isPlaying)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_TRANSPORT)
            .setStyle(style)
            .addAction(
                android.R.drawable.ic_media_previous, "Anterior",
                mediaPendingIntent("PREV", 1)
            )
            .addAction(
                if (isPlaying) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play,
                if (isPlaying) "Pausa" else "Reproducir",
                mediaPendingIntent(if (isPlaying) "PAUSE" else "PLAY", 2)
            )
            .addAction(
                android.R.drawable.ic_media_next, "Siguiente",
                mediaPendingIntent("NEXT", 3)
            )
            .addAction(
                android.R.drawable.ic_menu_close_clear_cancel, "Cerrar",
                stopPendingIntent
            )
            .setDeleteIntent(stopPendingIntent)
            .build()
    }

    private fun stopForegroundSafely() {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
        } catch (_: Exception) {
        }
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.cancel(NOTIFICATION_ID)
    }

    override fun onDestroy() {
        stopForegroundSafely()
        super.onDestroy()
    }
}

object MusicState {
    @Volatile var title: String = ""
    @Volatile var artist: String = ""
    @Volatile var albumArtBitmap: Bitmap? = null
    @Volatile var isPlaying: Boolean = false
    @Volatile var mediaSessionToken: MediaSession.Token? = null
}
