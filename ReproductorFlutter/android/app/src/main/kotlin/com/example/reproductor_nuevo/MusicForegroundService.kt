package com.example.reproductor_nuevo

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.media.app.NotificationCompat.MediaStyle

class MusicForegroundService : Service() {

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            val notification = buildNotification()
            startForeground(1, notification)
        } catch (e: Exception) {
            e.printStackTrace()
            stopSelf()
        }
        return START_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                "music_player_channel",
                "Reproductor",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Control de reproducción musical"
                setShowBadge(false)
            }
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(): Notification {
        val intent = packageManager.getLaunchIntentForPackage(packageName)
            ?: Intent(this, MainActivity::class.java)
        val pendingIntent = PendingIntent.getActivity(
            this, 0, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        fun mediaPendingIntent(action: String): PendingIntent {
            val i = Intent(this, MediaButtonReceiver::class.java).apply {
                this.action = "com.example.reproductor_nuevo.$action"
            }
            return PendingIntent.getBroadcast(
                this, action.hashCode(), i,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
        }

        val state = MusicState
        val isPlaying = state.isPlaying

        return NotificationCompat.Builder(this, "music_player_channel")
            .setSmallIcon(
                if (isPlaying) android.R.drawable.ic_media_pause
                else android.R.drawable.ic_media_play
            )
            .setContentTitle(state.title.ifEmpty { "Reproduciendo" })
            .setContentText(state.artist.ifEmpty { "Música" })
            .setLargeIcon(state.albumArtBitmap)
            .setContentIntent(pendingIntent)
            .setOngoing(true)
            .setShowWhen(false)
            .setStyle(
                MediaStyle()
                    .setShowActionsInCompactView(0, 1, 2)
            )
            .addAction(
                android.R.drawable.ic_media_previous, "Anterior",
                mediaPendingIntent("PREV")
            )
            .addAction(
                if (isPlaying) android.R.drawable.ic_media_pause
                else android.R.drawable.ic_media_play,
                if (isPlaying) "Pausa" else "Reproducir",
                mediaPendingIntent(if (isPlaying) "PAUSE" else "PLAY")
            )
            .addAction(
                android.R.drawable.ic_media_next, "Siguiente",
                mediaPendingIntent("NEXT")
            )
            .build()
    }
}

object MusicState {
    var title: String = ""
    var artist: String = ""
    var albumArtBitmap: Bitmap? = null
    var isPlaying: Boolean = false
}
