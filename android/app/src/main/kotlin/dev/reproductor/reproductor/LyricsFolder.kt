package dev.reproductor.reproductor

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.view.WindowManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlin.concurrent.thread

/** Los `.lrc` no entran en el permiso de música: se leen de una carpeta que elige el usuario. */
class LyricsFolder(private val activity: Activity) {
    private val folder = ChosenFolder(activity, "letras", writes = false)
    private var waiting: MethodChannel.Result? = null

    fun attach(messenger: BinaryMessenger) {
        MethodChannel(messenger, "reproductor/letras").setMethodCallHandler { call, result ->
            when (call.method) {
                "carpeta" -> result.success(folder.name)
                "dejar" -> {
                    folder.leave()
                    result.success(null)
                }
                "elegir" -> choose(result)
                "leer" -> read(call.arguments as String, result)
                "pantalla" -> {
                    val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                    activity.window.run {
                        if (call.arguments == true) addFlags(flag) else clearFlags(flag)
                    }
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun choose(result: MethodChannel.Result) {
        waiting?.success(null)
        waiting = result
        val picker = folder.picker("primary:Music")
        runCatching { activity.startActivityForResult(picker, REQUEST) }.onFailure {
            waiting = null
            result.error("elegir", it.message, null)
        }
    }

    fun onResult(code: Int, data: Intent?) {
        if (code != REQUEST) return
        val result = waiting ?: return
        waiting = null
        val chosen = data?.data ?: return result.success(null)
        runCatching { folder.keep(chosen) }
            .fold({ result.success(folder.name) }) { result.error("elegir", it.message, null) }
    }

    private fun read(song: String, result: MethodChannel.Result) {
        val tree = folder.tree ?: return result.success(null)
        thread(name = "letra") {
            val bytes = candidates(song, DocumentsContract.getTreeDocumentId(tree))
                .firstNotNullOfOrNull { open(DocumentsContract.buildDocumentUriUsingTree(tree, it)) }
            activity.runOnUiThread { result.success(bytes) }
        }
    }

    /** Al lado de la canción o, si no, suelta en la carpeta elegida. */
    private fun candidates(song: String, root: String): List<String> {
        val base = song.substringBeforeLast('.')
        val inTree = if (root.endsWith(":")) root else "$root/"
        val beside = documentId(base)?.takeIf { it.startsWith(inTree) }
        return listOfNotNull(beside, inTree + base.substringAfterLast('/'))
            .distinct()
            .flatMap { listOf("$it.lrc", "$it.txt") }
    }

    /** `/storage/emulated/0/Music/a` es `primary:Music/a`; en una tarjeta, `ABCD-1234:Music/a`. */
    private fun documentId(path: String): String? {
        val inner = "/storage/emulated/0/"
        if (path.startsWith(inner)) return "primary:" + path.removePrefix(inner)
        val rest = path.removePrefix("/storage/")
        if (rest == path || '/' !in rest) return null
        return rest.substringBefore('/') + ":" + rest.substringAfter('/')
    }

    private fun open(document: Uri): ByteArray? = runCatching {
        activity.contentResolver.openInputStream(document)?.use {
            it.readNBytesCompat(MAX_BYTES)
        }
    }.getOrNull()

    /** `readNBytes` no existe en Android 11. */
    private fun java.io.InputStream.readNBytesCompat(max: Int): ByteArray {
        val out = java.io.ByteArrayOutputStream()
        val buffer = ByteArray(16 * 1024)
        while (out.size() < max) {
            val n = read(buffer)
            if (n < 0) break
            out.write(buffer, 0, n)
        }
        return out.toByteArray()
    }

    private companion object {
        const val REQUEST = 7002
        const val MAX_BYTES = 1024 * 1024
    }
}
