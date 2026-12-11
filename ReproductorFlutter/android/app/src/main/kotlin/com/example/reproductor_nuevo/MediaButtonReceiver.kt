package com.example.reproductor_nuevo

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.view.KeyEvent

class MediaButtonReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        // 1) Actions from our notification buttons
        val action = intent.action ?: ""
        val methodFromAction = when {
            action.endsWith(".PLAY") -> "mediaPlay"
            action.endsWith(".PAUSE") -> "mediaPause"
            action.endsWith(".NEXT") -> "mediaNext"
            action.endsWith(".PREV") -> "mediaPrev"
            else -> null
        }
        if (methodFromAction != null) {
            dispatch(methodFromAction)
            return
        }

        // 2) Hardware/bluetooth media button events
        val keyEvent = intent.getParcelableExtra<KeyEvent>(Intent.EXTRA_KEY_EVENT) ?: return
        if (keyEvent.action != KeyEvent.ACTION_DOWN) return

        val method = when (keyEvent.keyCode) {
            KeyEvent.KEYCODE_MEDIA_PLAY, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE -> {
                if (MusicState.isPlaying) "mediaPause" else "mediaPlay"
            }
            KeyEvent.KEYCODE_MEDIA_PAUSE -> "mediaPause"
            KeyEvent.KEYCODE_MEDIA_NEXT -> "mediaNext"
            KeyEvent.KEYCODE_MEDIA_PREVIOUS -> "mediaPrev"
            KeyEvent.KEYCODE_HEADSETHOOK -> {
                if (MusicState.isPlaying) "mediaPause" else "mediaPlay"
            }
            else -> null
        }
        if (method != null) dispatch(method)
    }

    private fun dispatch(method: String) {
        val invoke = MainActivity.pendingControlsAction
        if (invoke != null) {
            invoke(method, null)
        } else {
            // If Flutter/activity is not attached, keep state consistent for pause/stop requests.
            when (method) {
                "mediaPause" -> MusicState.isPlaying = false
                "mediaPlay" -> MusicState.isPlaying = true
            }
        }
    }
}
