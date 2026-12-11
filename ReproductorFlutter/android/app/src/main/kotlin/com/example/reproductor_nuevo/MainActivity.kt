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
import android.os.SystemClock
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.provider.MediaStore
import android.view.KeyEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import kotlin.math.abs

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.example.reproductor_nuevo/metadata"
    private val CONTROLS_CHANNEL = "com.example.reproductor_nuevo/controls"
    private val MEDIA_CHANNEL = "com.example.reproductor_nuevo/media_session"

    private val volumePressTimes = ArrayDeque<Long>()
    private val tripleClickWindowMs = 1500L
    private val minVolumePressIntervalMs = 80L
    private var lastVoiceTriggerAt = 0L

    private var equalizer: Equalizer? = null
    private var equalizerSessionId: Int = 0
    private var mediaSession: MediaSession? = null
    private var currentAlbumArtBitmap: Bitmap? = null
    private var currentArtSourcePath: String? = null

    companion object {
        @Volatile
        var pendingControlsAction: ((String, Any?) -> Unit)? = null
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        pendingControlsAction = { method, args ->
            try {
                MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CONTROLS_CHANNEL)
                    .invokeMethod(method, args)
            } catch (_: Exception) {
                // Flutter side may not be ready.
            }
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
                    val positionMs = call.argument<Number>("positionMs")?.toLong() ?: PlaybackState.PLAYBACK_POSITION_UNKNOWN
                    updatePlaybackState(isPlaying, positionMs)
                    result.success(true)
                }
                "disposeMediaSession" -> {
                    disposeMediaSession()
                    stopMusicForegroundService()
                    result.success(true)
                }
                "getAudioSessionId" -> {
                    result.success(getOrCreateAudioSessionId())
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getMetadata" -> {
                    val path = call.argument<String>("path") ?: ""
                    result.success(getAudioMetadata(path))
                }
                "getAlbumArt" -> {
                    val path = call.argument<String>("path") ?: ""
                    result.success(saveAlbumArt(path))
                }
                "scanAudioDirectories" -> {
                    result.success(scanAudioDirectories())
                }
                "getEqualizerBands" -> {
                    val sessionId = call.argument<Int>("audioSessionId") ?: 0
                    result.success(getEqualizerBands(sessionId))
                }
                "setEqualizerBand" -> {
                    val band = call.argument<Int>("band") ?: 0
                    val level = call.argument<Double>("level") ?: 0.0
                    val sessionId = call.argument<Int>("audioSessionId") ?: 0
                    setEqualizerBand(band, level.toFloat(), sessionId)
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
            val now = SystemClock.uptimeMillis()
            val last = volumePressTimes.lastOrNull()
            if (last == null || now - last >= minVolumePressIntervalMs) {
                volumePressTimes.addLast(now)
            }
            while (volumePressTimes.isNotEmpty() && now - volumePressTimes.first() > tripleClickWindowMs) {
                volumePressTimes.removeFirst()
            }
            if (volumePressTimes.size >= 3) {
                volumePressTimes.clear()
                // Avoid double-triggering if system sends repeated events.
                if (now - lastVoiceTriggerAt > 1000L) {
                    lastVoiceTriggerAt = now
                    triggerVoiceAssistant()
                }
                return true
            }
        }
        return super.dispatchKeyEvent(event)
    }

    private fun triggerVoiceAssistant() {
        vibrateShort()
        sendControlToFlutter("volumeTripleClick")
    }

    private fun vibrateShort() {
        try {
            val vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                val vm = getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager
                vm.defaultVibrator
            } else {
                @Suppress("DEPRECATION")
                getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
            }
            if (!vibrator.hasVibrator()) return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                vibrator.vibrate(VibrationEffect.createOneShot(80, VibrationEffect.DEFAULT_AMPLITUDE))
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(80)
            }
        } catch (_: Exception) {
            // Vibration is best-effort.
        }
    }

    private fun sendControlToFlutter(method: String, args: Any? = null) {
        val engine = flutterEngine ?: return
        try {
            MethodChannel(engine.dartExecutor.binaryMessenger, CONTROLS_CHANNEL)
                .invokeMethod(method, args)
        } catch (_: Exception) {
        }
    }

    // --- MediaSession -------------------------------------------------------

    private fun initMediaSession() {
        if (mediaSession != null) return
        createNotificationChannel()

        val session = MediaSession(this, "MusicPlayerSession").apply {
            setCallback(object : MediaSession.Callback() {
                override fun onPlay() {
                    sendControlToFlutter("mediaPlay")
                }

                override fun onPause() {
                    sendControlToFlutter("mediaPause")
                }

                override fun onSkipToNext() {
                    sendControlToFlutter("mediaNext")
                }

                override fun onSkipToPrevious() {
                    sendControlToFlutter("mediaPrev")
                }

                override fun onStop() {
                    sendControlToFlutter("mediaPause")
                }
            })
            setFlags(MediaSession.FLAG_HANDLES_MEDIA_BUTTONS or MediaSession.FLAG_HANDLES_TRANSPORT_CONTROLS)
            isActive = true
        }

        val state = PlaybackState.Builder()
            .setState(PlaybackState.STATE_PAUSED, PlaybackState.PLAYBACK_POSITION_UNKNOWN, 1f)
            .setActions(supportedPlaybackActions())
            .build()
        session.setPlaybackState(state)

        mediaSession = session
        MusicState.mediaSessionToken = session.sessionToken
        syncMusicStateFromSession(isPlaying = false)
    }

    private fun supportedPlaybackActions(): Long {
        return PlaybackState.ACTION_PLAY or
            PlaybackState.ACTION_PAUSE or
            PlaybackState.ACTION_PLAY_PAUSE or
            PlaybackState.ACTION_SKIP_TO_NEXT or
            PlaybackState.ACTION_SKIP_TO_PREVIOUS or
            PlaybackState.ACTION_STOP
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                MusicForegroundService.CHANNEL_ID,
                "Reproductor",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Control de reproducci?n musical"
                setShowBadge(false)
                setSound(null, null)
                enableVibration(false)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.createNotificationChannel(channel)
        }
    }

    private fun updateMediaMetadata(title: String, artist: String, artPath: String?) {
        val session = mediaSession ?: run {
            initMediaSession()
            mediaSession
        } ?: return

        val bitmap = resolveAlbumArtBitmap(artPath)
        val safeTitle = title.ifBlank { "Reproduciendo" }
        val safeArtist = artist.ifBlank { "Desconocido" }

        session.setMetadata(
            MediaMetadata.Builder()
                .putString(MediaMetadata.METADATA_KEY_TITLE, safeTitle)
                .putString(MediaMetadata.METADATA_KEY_ARTIST, safeArtist)
                .putBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART, bitmap)
                .build()
        )

        MusicState.title = safeTitle
        MusicState.artist = safeArtist
        MusicState.albumArtBitmap = bitmap
        MusicState.mediaSessionToken = session.sessionToken

        // Refresh notification so metadata stays in sync.
        MusicForegroundService.requestUpdate(this)
    }

    private fun updatePlaybackState(isPlaying: Boolean, positionMs: Long) {
        val session = mediaSession ?: run {
            initMediaSession()
            mediaSession
        } ?: return

        val state = if (isPlaying) PlaybackState.STATE_PLAYING else PlaybackState.STATE_PAUSED
        session.setPlaybackState(
            PlaybackState.Builder()
                .setState(state, positionMs, 1f)
                .setActions(supportedPlaybackActions())
                .build()
        )
        session.isActive = true

        syncMusicStateFromSession(isPlaying)
        MusicForegroundService.requestUpdate(this)
    }

    private fun syncMusicStateFromSession(isPlaying: Boolean) {
        val meta = mediaSession?.controller?.metadata
        MusicState.title = meta?.getString(MediaMetadata.METADATA_KEY_TITLE) ?: MusicState.title
        MusicState.artist = meta?.getString(MediaMetadata.METADATA_KEY_ARTIST) ?: MusicState.artist
        MusicState.albumArtBitmap = currentAlbumArtBitmap ?: MusicState.albumArtBitmap
        MusicState.isPlaying = isPlaying
        MusicState.mediaSessionToken = mediaSession?.sessionToken
    }

    private fun resolveAlbumArtBitmap(artPath: String?): Bitmap? {
        val path = artPath?.trim().orEmpty()
        if (path.isEmpty()) return currentAlbumArtBitmap
        if (path == currentArtSourcePath && currentAlbumArtBitmap != null) {
            return currentAlbumArtBitmap
        }
        val decoded = loadBitmap(path)
        if (decoded != null) {
            currentAlbumArtBitmap = decoded
            currentArtSourcePath = path
            return decoded
        }
        return currentAlbumArtBitmap
    }

    private fun stopMusicForegroundService() {
        try {
            val intent = Intent(this, MusicForegroundService::class.java).apply {
                action = MusicForegroundService.ACTION_STOP
            }
            startService(intent)
        } catch (_: Exception) {
        }
    }

    private fun loadBitmap(path: String): Bitmap? {
        return try {
            val file = File(path)
            if (!file.exists() || !file.isFile) return null

            // Decode bounds first to sample large artwork and avoid OOM.
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(path, bounds)
            val srcW = bounds.outWidth
            val srcH = bounds.outHeight
            if (srcW <= 0 || srcH <= 0) return null

            val maxSize = 512
            var sample = 1
            while ((srcW / sample) > maxSize || (srcH / sample) > maxSize) {
                sample *= 2
            }

            val options = BitmapFactory.Options().apply {
                inSampleSize = sample
                inPreferredConfig = Bitmap.Config.RGB_565
            }
            BitmapFactory.decodeFile(path, options)
        } catch (_: Exception) {
            null
        } catch (_: OutOfMemoryError) {
            null
        }
    }

    private fun disposeMediaSession() {
        try {
            mediaSession?.isActive = false
            mediaSession?.setPlaybackState(
                PlaybackState.Builder()
                    .setState(PlaybackState.STATE_STOPPED, PlaybackState.PLAYBACK_POSITION_UNKNOWN, 0f)
                    .setActions(0)
                    .build()
            )
            mediaSession?.release()
        } catch (_: Exception) {
        } finally {
            mediaSession = null
            MusicState.mediaSessionToken = null
            MusicState.isPlaying = false
        }
        try {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            nm.cancel(MusicForegroundService.NOTIFICATION_ID)
        } catch (_: Exception) {
        }
    }

    override fun onDestroy() {
        pendingControlsAction = null
        disposeMediaSession()
        releaseEqualizer()
        super.onDestroy()
    }

    // --- Scan ---------------------------------------------------------------

    private fun scanAudioDirectories(): List<String> {
        val dirs = linkedSetOf<String>()
        try {
            val uri = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
            val projection = arrayOf(MediaStore.Audio.Media.DATA)
            val selection = "${MediaStore.Audio.Media.IS_MUSIC} != 0"
            val cursor = contentResolver.query(uri, projection, selection, null, null)
            cursor?.use {
                val dataIndex = it.getColumnIndex(MediaStore.Audio.Media.DATA)
                if (dataIndex < 0) return@use
                while (it.moveToNext()) {
                    val path = it.getString(dataIndex) ?: continue
                    val parent = File(path).parentFile ?: continue
                    if (parent.exists() && parent.isDirectory) {
                        dirs.add(parent.absolutePath)
                    }
                }
            }
        } catch (_: Exception) {
        }
        return dirs.toList()
    }

    // --- Equalizer ----------------------------------------------------------

    private fun getOrCreateAudioSessionId(): Int {
        if (equalizerSessionId != 0) return equalizerSessionId
        try {
            val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
            val generated = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
                am.generateAudioSessionId()
            } else {
                0
            }
            if (generated > 0) {
                equalizerSessionId = generated
            }
        } catch (_: Exception) {
        }
        return equalizerSessionId
    }

    private fun ensureEqualizer(sessionId: Int = 0): Equalizer? {
        val requested = when {
            sessionId > 0 -> sessionId
            equalizerSessionId > 0 -> equalizerSessionId
            else -> getOrCreateAudioSessionId()
        }
        if (requested <= 0) return null

        if (equalizer != null && equalizerSessionId == requested) {
            return equalizer
        }

        releaseEqualizer()
        return try {
            val eq = Equalizer(0, requested)
            eq.enabled = true
            equalizer = eq
            equalizerSessionId = requested
            eq
        } catch (_: Exception) {
            equalizer = null
            null
        }
    }

    private fun getEqualizerBands(sessionId: Int = 0): List<Map<String, Any>> {
        val eq = ensureEqualizer(sessionId) ?: return emptyList()
        val result = mutableListOf<Map<String, Any>>()
        return try {
            val bands = eq.numberOfBands.toInt()
            val range = eq.bandLevelRange
            val minLevel = range[0] / 100.0
            val maxLevel = range[1] / 100.0
            for (i in 0 until bands) {
                val bandIndex = i.toShort()
                val freq = eq.getCenterFreq(bandIndex) / 1000f
                val level = eq.getBandLevel(bandIndex) / 100.0
                result.add(
                    mapOf(
                        "band" to i,
                        "frequency" to freq,
                        "minLevel" to minLevel,
                        "maxLevel" to maxLevel,
                        "level" to level,
                    )
                )
            }
            result.sortBy { (it["frequency"] as Number).toFloat() }
            result
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun setEqualizerBand(band: Int, level: Float, sessionId: Int = 0) {
        val eq = ensureEqualizer(sessionId) ?: return
        try {
            val range = eq.bandLevelRange
            val min = range[0].toInt()
            val max = range[1].toInt()
            val target = (level * 100).toInt().coerceIn(min, max)
            eq.setBandLevel(band.toShort(), target.toShort())
        } catch (_: Exception) {
        }
    }

    private fun releaseEqualizer() {
        try {
            equalizer?.enabled = false
            equalizer?.release()
        } catch (_: Exception) {
        } finally {
            equalizer = null
        }
    }

    // --- Metadata -----------------------------------------------------------

    private fun getAudioMetadata(path: String): Map<String, String> {
        val mmr = MediaMetadataRetriever()
        return try {
            mmr.setDataSource(path)
            mapOf(
                "title" to (mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_TITLE) ?: ""),
                "artist" to (mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ARTIST) ?: ""),
                "album" to (mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ALBUM) ?: ""),
                "genre" to (mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_GENRE) ?: ""),
                "year" to (mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_YEAR) ?: ""),
            )
        } catch (_: Exception) {
            mapOf(
                "title" to "",
                "artist" to "",
                "album" to "",
                "genre" to "",
                "year" to ""
            )
        } finally {
            try {
                mmr.release()
            } catch (_: Exception) {
            }
        }
    }

    private fun saveAlbumArt(path: String): String? {
        val mmr = MediaMetadataRetriever()
        return try {
            mmr.setDataSource(path)
            val data = mmr.embeddedPicture ?: return null

            val name = File(path).nameWithoutExtension.ifBlank { "track" }
            val safeName = name.replace(Regex("[^A-Za-z0-9._-]"), "_").take(40)
            val key = abs(path.hashCode()).toString()
            val artFile = File(cacheDir, "album_art_${safeName}_$key.jpg")

            if (!artFile.exists() || artFile.length() == 0L) {
                FileOutputStream(artFile).use { fos ->
                    fos.write(data)
                    fos.flush()
                }
            }
            artFile.absolutePath
        } catch (_: Exception) {
            null
        } finally {
            try {
                mmr.release()
            } catch (_: Exception) {
            }
        }
    }
}

