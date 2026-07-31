package com.example.reproductor_nuevo

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import io.flutter.plugin.common.MethodChannel

class MediaButtonReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action ?: return
        val method = when {
            action.endsWith(".PLAY") -> "mediaPlay"
            action.endsWith(".PAUSE") -> "mediaPause"
            action.endsWith(".NEXT") -> "mediaNext"
            action.endsWith(".PREV") -> "mediaPrev"
            else -> return
        }
        MainActivity.pendingControlsAction?.let { invoke ->
            invoke(method, null)
        }
    }
}
