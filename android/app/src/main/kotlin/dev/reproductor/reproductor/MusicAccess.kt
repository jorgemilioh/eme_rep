package dev.reproductor.reproductor

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.os.Build
import android.provider.MediaStore
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlin.concurrent.thread

/** Permiso para leer la música por su ruta. */
class MusicAccess(private val activity: Activity) {
    private val waiting = mutableListOf<MethodChannel.Result>()

    private val permission =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Manifest.permission.READ_MEDIA_AUDIO
        } else {
            Manifest.permission.READ_EXTERNAL_STORAGE
        }

    private val granted
        get() = activity.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    fun attach(messenger: BinaryMessenger) {
        MethodChannel(messenger, "reproductor/musica").setMethodCallHandler { call, result ->
            when (call.method) {
                "permiso" -> request(result)
                "canciones" -> list(result)
                else -> result.notImplemented()
            }
        }
    }

    /** Rutas de la música del móvil. Deja fuera tonos, alarmas y notas de voz. */
    private fun list(result: MethodChannel.Result) {
        thread(name = "canciones") {
            val found = runCatching { query() }
            activity.runOnUiThread {
                found.fold(result::success) { result.error("canciones", it.message, null) }
            }
        }
    }

    private fun query(): List<String> {
        val paths = mutableListOf<String>()
        activity.contentResolver.query(
            MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
            arrayOf(MediaStore.Audio.Media.DATA),
            "${MediaStore.Audio.Media.IS_MUSIC} != 0",
            null,
            null,
        )?.use { while (it.moveToNext()) it.getString(0)?.let(paths::add) }
        return paths
    }

    private fun request(result: MethodChannel.Result) {
        if (granted) return result.success(true)
        waiting += result
        if (waiting.size == 1) activity.requestPermissions(arrayOf(permission), REQUEST)
    }

    fun onResult(code: Int) {
        if (code != REQUEST) return
        waiting.forEach { it.success(granted) }
        waiting.clear()
    }

    private companion object {
        const val REQUEST = 7001
    }
}
