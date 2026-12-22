package com.workbuddy.local_music_player

import android.content.Context
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * 原生媒体通知的 Flutter 通道（v0.16.7）。
 *
 * Dart → 原生：update / stop
 * 原生 → Dart：onPlay / onPause / onNext / onPrevious / onSeekTo / onStop
 */
object NativePlaybackBridge {
    private const val CHANNEL = "aricove/native_media"

    fun register(context: Context, messenger: BinaryMessenger) {
        val channel = MethodChannel(messenger, CHANNEL)
        NativePlaybackService.channel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "update" -> {
                    val args = call.arguments as? Map<*, *>
                    if (args == null) {
                        result.error("bad_args", "缺少参数", null)
                        return@setMethodCallHandler
                    }
                    NativePlaybackService.update(
                        ctx = context,
                        title = args["title"] as? String ?: "",
                        artist = args["artist"] as? String ?: "",
                        album = args["album"] as? String ?: "",
                        artPath = args["artPath"] as? String,
                        durationMs = (args["durationMs"] as? Number)?.toLong() ?: 0L,
                        positionMs = (args["positionMs"] as? Number)?.toLong() ?: 0L,
                        playing = args["playing"] as? Boolean ?: false,
                    )
                    result.success(true)
                }
                "stop" -> {
                    NativePlaybackService.stop(context)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }
}

