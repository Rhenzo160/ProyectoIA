package com.example.reproductor_nuevo

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.MediaMetadataRetriever
import android.media.audiofx.Equalizer
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.MediaStore
import android.view.KeyEvent
import androidx.core.app.NotificationCompat
import androidx.media.app.NotificationCompat.MediaStyle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.example.reproductor_nuevo/metadata"
    private val CONTROLS_CHANNEL = "com.example.reproductor_nuevo/controls"
    private val MEDIA_CHANNEL = "com.example.reproductor_nuevo/media_session"

    private var volumePressTimes = mutableListOf<Long>()
    private val TRIPLE_CLICK_WINDOW = 1500L
    private var equalizer: Equalizer? = null
    private var vibrator: Vibrator? = null
    private var mediaSession: MediaSession? = null
    private var currentAlbumArtBitmap: Bitmap? = null

    companion object {
        var pendingControlsAction: ((String, Any?) -> Unit)? = null
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        pendingControlsAction = { method, args ->
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CONTROLS_CHANNEL)
                .invokeMethod(method, args)
        }

        vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val vm = getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager
            vm.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MEDIA_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "initMediaSession" -> {
                    initMediaSession()
                    result.success(true)
                }
                "updateMetadata" -> {
                    val title = call.argument<String>("title") ?: ""
                    val artist = call.argument<String>("artist") ?: ""
                    val artPath = call.argument<String>("artPath")
                    updateMediaMetadata(title, artist, artPath)
                    result.success(true)
                }
                "updatePlaybackState" -> {
                    val isPlaying = call.argument<Boolean>("isPlaying") ?: false
                    updatePlaybackState(isPlaying)
                    result.success(true)
                }
                "disposeMediaSession" -> {
                    disposeMediaSession()
                    stopMusicForegroundService()
                    result.success(true)
                }
                "getAudioSessionId" -> {
                    result.success(currentAudioSessionId)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getMetadata" -> {
                    val path = call.argument<String>("path") ?: ""
                    val metadata = getAudioMetadata(path)
                    result.success(metadata)
                }
                "getAlbumArt" -> {
                    val path = call.argument<String>("path") ?: ""
                    val artPath = saveAlbumArt(path)
                    result.success(artPath)
                }
                "scanAudioDirectories" -> {
                    val dirs = scanAudioDirectories()
                    result.success(dirs)
                }
                "getEqualizerBands" -> {
                    val sessionId = call.argument<Int>("audioSessionId") ?: 0
                    val bands = getEqualizerBands(sessionId)
                    result.success(bands)
                }
                "setEqualizerBand" -> {
                    val band = call.argument<Int>("band") ?: 0
                    val level = call.argument<Double>("level") ?: 0.0
                    setEqualizerBand(band, level.toFloat())
                    result.success(true)
                }
                "releaseEqualizer" -> {
                    releaseEqualizer()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun dispatchKeyEvent(event: KeyEvent?): Boolean {
        if (event?.action == KeyEvent.ACTION_DOWN && event.keyCode == KeyEvent.KEYCODE_VOLUME_UP) {
            val now = System.currentTimeMillis()
            volumePressTimes.add(now)
            volumePressTimes.removeAll { now - it > TRIPLE_CLICK_WINDOW }
            if (volumePressTimes.size >= 3) {
                volumePressTimes.clear()
                triggerVoiceAssistant()
                return true
            }
        }
        return super.dispatchKeyEvent(event)
    }

    private fun triggerVoiceAssistant() {
        vibrator?.let {
            if (it.hasVibrator()) {
                val effect = VibrationEffect.createOneShot(100, VibrationEffect.DEFAULT_AMPLITUDE)
                it.vibrate(effect)
            }
        }
        flutterEngine?.dartExecutor?.binaryMessenger?.let { messenger ->
            MethodChannel(messenger, CONTROLS_CHANNEL).invokeMethod("volumeTripleClick", null)
        }
    }

    // ─── MediaSession ──────────────────────────────────────────

    private fun initMediaSession() {
        if (mediaSession != null) return
        createNotificationChannel()

        val intent = packageManager.getLaunchIntentForPackage(packageName)
        val pendingIntent = PendingIntent.getActivity(
            this, 0, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        mediaSession = MediaSession(this, "MusicPlayerSession").apply {
            setCallback(object : MediaSession.Callback() {
                override fun onPlay() {
                    flutterEngine?.dartExecutor?.binaryMessenger?.let { messenger ->
                        MethodChannel(messenger, CONTROLS_CHANNEL).invokeMethod("mediaPlay", null)
                    }
                }
                override fun onPause() {
                    flutterEngine?.dartExecutor?.binaryMessenger?.let { messenger ->
                        MethodChannel(messenger, CONTROLS_CHANNEL).invokeMethod("mediaPause", null)
                    }
                }
                override fun onSkipToNext() {
                    flutterEngine?.dartExecutor?.binaryMessenger?.let { messenger ->
                        MethodChannel(messenger, CONTROLS_CHANNEL).invokeMethod("mediaNext", null)
                    }
                }
                override fun onSkipToPrevious() {
                    flutterEngine?.dartExecutor?.binaryMessenger?.let { messenger ->
                        MethodChannel(messenger, CONTROLS_CHANNEL).invokeMethod("mediaPrev", null)
                    }
                }
            })
            isActive = true
        }
    }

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

    private fun updateMediaMetadata(title: String, artist: String, artPath: String?) {
        mediaSession?.let { session ->
            val bitmap = artPath?.let { loadBitmap(it) }
            if (bitmap != null) currentAlbumArtBitmap = bitmap
            session.setMetadata(
                MediaMetadata.Builder()
                    .putString(MediaMetadata.METADATA_KEY_TITLE, title)
                    .putString(MediaMetadata.METADATA_KEY_ARTIST, artist)
                    .putBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART, bitmap ?: currentAlbumArtBitmap)
                    .build()
            )
        }
    }

    private fun updatePlaybackState(isPlaying: Boolean) {
        mediaSession?.let { session ->
            val meta = session.controller.metadata
            val title = meta?.getString(MediaMetadata.METADATA_KEY_TITLE) ?: ""
            val artist = meta?.getString(MediaMetadata.METADATA_KEY_ARTIST) ?: ""
            val state = if (isPlaying) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED
            val actions = PlaybackState.ACTION_PLAY or PlaybackState.ACTION_PAUSE or
                    PlaybackState.ACTION_SKIP_TO_NEXT or PlaybackState.ACTION_SKIP_TO_PREVIOUS
            session.setPlaybackState(
                PlaybackState.Builder()
                    .setState(state, PlaybackState.PLAYBACK_POSITION_UNKNOWN, 1f)
                    .setActions(actions)
                    .build()
            )
        }
        updateMusicState(
            mediaSession?.controller?.metadata?.getString(MediaMetadata.METADATA_KEY_TITLE) ?: "",
            mediaSession?.controller?.metadata?.getString(MediaMetadata.METADATA_KEY_ARTIST) ?: "",
            isPlaying
        )
        if (isPlaying) {
            startMusicForegroundService()
        } else {
            stopMusicForegroundService()
        }
    }

    private fun updateMusicState(title: String, artist: String, isPlaying: Boolean) {
        MusicState.title = title
        MusicState.artist = artist
        MusicState.albumArtBitmap = currentAlbumArtBitmap
        MusicState.isPlaying = isPlaying
    }

    private fun startMusicForegroundService() {
        val intent = Intent(this, MusicForegroundService::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(intent)
        } else {
            @Suppress("DEPRECATION")
            startService(intent)
        }
    }

    private fun stopMusicForegroundService() {
        val intent = Intent(this, MusicForegroundService::class.java)
        stopService(intent)
    }

    private fun loadBitmap(path: String): Bitmap? {
        return try {
            BitmapFactory.decodeFile(path)
        } catch (e: Exception) {
            null
        }
    }

    private fun disposeMediaSession() {
        mediaSession?.isActive = false
        mediaSession?.release()
        mediaSession = null
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.cancelAll()
    }

    override fun onDestroy() {
        pendingControlsAction = null
        disposeMediaSession()
        super.onDestroy()
    }

    // ─── Scan ──────────────────────────────────────────────────

    private fun scanAudioDirectories(): List<String> {
        val dirs = mutableSetOf<String>()
        try {
            val uri = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
            val projection = arrayOf(MediaStore.Audio.Media.DATA)
            val cursor = contentResolver.query(uri, projection, null, null, null)
            cursor?.use {
                val dataIndex = it.getColumnIndex(MediaStore.Audio.Media.DATA)
                while (it.moveToNext()) {
                    val path = it.getString(dataIndex)
                    val dir = File(path).parent
                    if (dir != null) dirs.add(dir)
                }
            }
        } catch (e: Exception) {
            e.printStackTrace()
        }
        return dirs.toList()
    }

    // ─── Equalizer ─────────────────────────────────────────────

    private var currentAudioSessionId: Int = 0

    private fun ensureEqualizer(sessionId: Int = 0): Equalizer? {
        if (equalizer == null || sessionId != 0) {
            equalizer?.release()
            try {
                var actualSessionId = sessionId
                if (actualSessionId == 0) {
                    if (currentAudioSessionId == 0) {
                        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                        currentAudioSessionId = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            am.generateAudioSessionId()
                        } else {
                            0
                        }
                    }
                    actualSessionId = currentAudioSessionId
                }
                equalizer = Equalizer(0, actualSessionId)
                equalizer?.enabled = true
            } catch (e: Exception) {
                e.printStackTrace()
                return null
            }
        }
        return equalizer
    }

    private fun getEqualizerBands(sessionId: Int = 0): List<Map<String, Any>> {
        val eq = ensureEqualizer(sessionId) ?: return emptyList()
        val result = mutableListOf<Map<String, Any>>()
        try {
            val bands = eq.numberOfBands
            val range = eq.bandLevelRange
            val minLevel = range[0] / 100.0
            val maxLevel = range[1] / 100.0
            for (i in 0 until bands) {
                val bi = i.toUShort().toShort()
                val freq = eq.getCenterFreq(bi) / 1000f
                val level = eq.getBandLevel(bi) / 100.0
                result.add(mapOf(
                    "band" to i,
                    "frequency" to freq,
                    "minLevel" to minLevel,
                    "maxLevel" to maxLevel,
                    "level" to level,
                ))
            }
            if (result.size >= 5) {
                result.sortBy { it["frequency"] as Float }
            }
        } catch (e: Exception) {
            e.printStackTrace()
        }
        return result
    }

    private fun setEqualizerBand(band: Int, level: Float) {
        val eq = ensureEqualizer() ?: return
        try {
            eq.setBandLevel(band.toUShort().toShort(), (level * 100).toInt().toUShort().toShort())
        } catch (e: Exception) {
            e.printStackTrace()
        }
    }

    private fun releaseEqualizer() {
        equalizer?.release()
        equalizer = null
    }

    // ─── Metadata ──────────────────────────────────────────────

    private fun getAudioMetadata(path: String): Map<String, String> {
        val mmr = MediaMetadataRetriever()
        try {
            mmr.setDataSource(path)
            return mapOf(
                "title" to (mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_TITLE) ?: ""),
                "artist" to (mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ARTIST) ?: ""),
                "album" to (mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ALBUM) ?: ""),
                "genre" to (mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_GENRE) ?: ""),
                "year" to (mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_YEAR) ?: ""),
            )
        } catch (e: Exception) {
            return mapOf(
                "title" to "", "artist" to "", "album" to "", "genre" to "", "year" to ""
            )
        } finally {
            mmr.release()
        }
    }

    private fun saveAlbumArt(path: String): String? {
        val mmr = MediaMetadataRetriever()
        try {
            mmr.setDataSource(path)
            val data = mmr.embeddedPicture
            if (data != null) {
                val cacheDir = cacheDir
                val name = File(path).nameWithoutExtension
                val artFile = File(cacheDir, "album_art_${name}.jpg")
                if (!artFile.exists()) {
                    FileOutputStream(artFile).use { fos ->
                        fos.write(data)
                    }
                }
                return artFile.absolutePath
            }
        } catch (e: Exception) {
            return null
        } finally {
            mmr.release()
        }
        return null
    }
}
