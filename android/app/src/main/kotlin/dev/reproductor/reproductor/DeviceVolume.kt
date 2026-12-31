package dev.reproductor.reproductor

import android.app.Activity
import android.media.AudioManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlin.math.roundToInt

/** El volumen de la música del móvil, de 0 a 1. */
class DeviceVolume(private val activity: Activity) {
    private val audio get() = activity.getSystemService(AudioManager::class.java)

    fun attach(messenger: BinaryMessenger) {
        // Con la app delante, los botones mueven la música y no el timbre.
        activity.volumeControlStream = STREAM
        MethodChannel(messenger, "reproductor/volumen").setMethodCallHandler { call, result ->
            when (call.method) {
                // Algunos aparatos no dejan cambiarlo.
                "leer" -> result.success(if (audio.isVolumeFixed) null else level())
                "poner" -> {
                    set(call.arguments as Double)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun level() =
        audio.getStreamVolume(STREAM).toDouble() / audio.getStreamMaxVolume(STREAM)

    private fun set(level: Double) {
        val step = (level * audio.getStreamMaxVolume(STREAM)).roundToInt()
        // Sin la barra del sistema: la app enseña la suya.
        if (step != audio.getStreamVolume(STREAM)) audio.setStreamVolume(STREAM, step, 0)
    }

    private companion object {
        const val STREAM = AudioManager.STREAM_MUSIC
    }
}
