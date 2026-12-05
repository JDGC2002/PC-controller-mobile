package net.pccontroller.pc_controller

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec

internal fun configureMonitorAudio(messenger: BinaryMessenger) {
    val player = MonitorAudioPlayer()
    val worker = messenger.makeBackgroundTaskQueue()
    MethodChannel(messenger, "pc_controller/monitor_audio", StandardMethodCodec.INSTANCE, worker)
        .setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "start" -> player.start((call.arguments as Number).toInt())
                    "write" -> player.write(call.arguments as ByteArray)
                    "stop" -> player.stop()
                    else -> {
                        result.notImplemented()
                        return@setMethodCallHandler
                    }
                }
                result.success(null)
            } catch (_: Exception) {
                player.stop()
                result.error("monitor_audio", "No se pudo reproducir el sonido del PC", null)
            }
        }
}

private class MonitorAudioPlayer {
    private var track: AudioTrack? = null

    fun start(rate: Int) {
        stop()
        require(rate in 8000..192000)
        val channels = AudioFormat.CHANNEL_OUT_STEREO
        val encoding = AudioFormat.ENCODING_PCM_16BIT
        val minimum = AudioTrack.getMinBufferSize(rate, channels, encoding)
        require(minimum > 0)
        val player = AudioTrack.Builder()
            .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC).build())
            .setAudioFormat(AudioFormat.Builder().setSampleRate(rate).setChannelMask(channels)
                .setEncoding(encoding).build())
            .setTransferMode(AudioTrack.MODE_STREAM)
            .setBufferSizeInBytes(maxOf(minimum, rate * 4 / 10))
            .build()
        track = player
        player.play()
    }

    fun write(bytes: ByteArray) {
        val player = track ?: return
        require(bytes.size in 4..256000 && bytes.size % 4 == 0)
        check(player.write(bytes, 0, bytes.size, AudioTrack.WRITE_NON_BLOCKING) >= 0)
    }

    fun stop() {
        val player = track ?: return
        track = null
        runCatching { player.pause() }
        runCatching { player.flush() }
        player.release()
    }
}
