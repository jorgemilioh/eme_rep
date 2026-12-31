package dev.reproductor.reproductor

import android.app.Activity
import android.app.PendingIntent
import android.content.ContentResolver
import android.content.ContentUris
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Process
import android.provider.MediaStore
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import kotlin.concurrent.thread

/** Guardar datos en las canciones, solo en las que el usuario acepte cada vez. */
class SongFiles(private val activity: Activity) {
    private val resolver: ContentResolver get() = activity.contentResolver
    private var waiting: MethodChannel.Result? = null

    /** La que se está tirando, borrando o recuperando. */
    private var binned: Uri? = null

    /** Lo que puede ocupar el archivo que se está eligiendo. */
    private var most = 0

    fun attach(messenger: BinaryMessenger) {
        MethodChannel(messenger, "reproductor/canciones").setMethodCallHandler { call, result ->
            when (call.method) {
                "permiso" -> work(result, { find((call.arguments as List<*>).toSet()).values }) {
                    ask(it, result)
                }
                "poner" -> work(
                    result,
                    {
                        put(
                            call.argument<String>("cancion")!!,
                            File(call.argument<String>("nuevo")!!),
                            File(call.argument<String>("copia")!!),
                        )
                    },
                ) { result.success(null) }
                // A la papelera, que Android vacía a los 30 días, o de vuelta.
                "tirar" -> work(result, { known(call.arguments as String) }) {
                    bin(it, result) { MediaStore.createTrashRequest(resolver, listOf(it), true) }
                }
                // Sin papelera: Android borra el archivo en cuanto el usuario acepta.
                "borrar" -> work(result, { known(call.arguments as String) }) {
                    bin(it, result) { MediaStore.createDeleteRequest(resolver, listOf(it)) }
                }
                "recuperar" -> Uri.parse(call.arguments as String).let {
                    bin(it, result) { MediaStore.createTrashRequest(resolver, listOf(it), false) }
                }
                "elegir" -> {
                    most = call.argument<Int>("maximo")!!
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
                        .setType(call.argument<String>("tipo")!!)
                        .addCategory(Intent.CATEGORY_OPENABLE)
                    start(result) { activity.startActivityForResult(intent, PICK) }
                }
                else -> result.notImplemented()
            }
        }
    }

    /** [job] fuera del hilo de la pantalla, y [done] otra vez en él. */
    private fun <T> work(result: MethodChannel.Result, job: () -> T, done: (T) -> Unit) {
        thread(name = "canciones") {
            val made = runCatching(job)
            activity.runOnUiThread {
                made.fold(done) { result.error("canciones", it.message, null) }
            }
        }
    }

    private fun start(result: MethodChannel.Result, open: () -> Unit) {
        waiting?.success(null)
        waiting = result
        runCatching(open).onFailure {
            waiting = null
            result.error("canciones", it.message, null)
        }
    }

    /** Android enseña cuál es y pregunta. */
    private fun bin(song: Uri, result: MethodChannel.Result, request: () -> PendingIntent) = start(result) {
        binned = song
        activity.startIntentSenderForResult(request().intentSender, TRASH, null, 0, 0, 0)
    }

    private fun known(path: String): Uri =
        checkNotNull(find(setOf(path))[path]) { "El sistema no conoce esa canción" }

    /** Las de esas rutas que conoce el sistema. */
    private fun find(paths: Set<Any?>): Map<String, Uri> {
        val one = paths.singleOrNull() as String?
        val found = mutableMapOf<String, Uri>()
        val all = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
        resolver.query(
            all,
            arrayOf(MediaStore.Audio.Media._ID, MediaStore.Audio.Media.DATA),
            one?.let { "${MediaStore.Audio.Media.DATA} = ?" },
            one?.let { arrayOf(it) },
            null,
        )?.use {
            while (it.moveToNext()) {
                val path = it.getString(1) ?: continue
                if (path in paths) found[path] = ContentUris.withAppendedId(all, it.getLong(0))
            }
        }
        return found
    }

    /** Android enseña qué canciones son y pregunta. */
    private fun ask(songs: Collection<Uri>, result: MethodChannel.Result) {
        if (songs.isEmpty()) return result.success(false)
        val left = songs.filter {
            activity.checkUriPermission(
                it,
                Process.myPid(),
                Process.myUid(),
                Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
            ) != PackageManager.PERMISSION_GRANTED
        }
        if (left.isEmpty()) return result.success(true)
        start(result) {
            val request = MediaStore.createWriteRequest(resolver, left)
            activity.startIntentSenderForResult(request.intentSender, WRITE, null, 0, 0, 0)
        }
    }

    fun onResult(code: Int, answer: Int, data: Intent?) {
        if (code != WRITE && code != PICK && code != TRASH) return
        val result = waiting ?: return
        waiting = null
        val yes = answer == Activity.RESULT_OK
        if (code == WRITE) return result.success(yes)
        if (code == TRASH) return result.success(if (yes) "$binned" else null)
        val chosen = data?.data ?: return result.success(null)
        val limit = most
        work(result, { read(chosen, limit) }, result::success)
    }

    /** Escribe encima. Si falla a la mitad, vuelve a poner la copia. */
    private fun put(path: String, fresh: File, copy: File) {
        // Abrir para escribir vacía la canción: la copia tiene que ser otro archivo.
        check(copy.canonicalPath != File(path).canonicalPath) { "Falta la copia" }
        val song = known(path)
        try {
            write(fresh, song)
        } catch (e: Exception) {
            runCatching { write(copy, song) }
            throw e
        }
    }

    private fun write(from: File, song: Uri) {
        checkNotNull(resolver.openFileDescriptor(song, "rwt")).use { descriptor ->
            FileOutputStream(descriptor.fileDescriptor).use { out ->
                from.inputStream().use { it.copyTo(out, CHUNK) }
                out.fd.sync()
            }
        }
        val same = checkNotNull(resolver.openInputStream(song)).use { a ->
            from.inputStream().use { b -> same(a, b) }
        }
        check(same) { "No se escribió bien" }
    }

    private fun same(a: InputStream, b: InputStream): Boolean {
        val (x, y) = ByteArray(CHUNK) to ByteArray(CHUNK)
        while (true) {
            val n = fill(a, x)
            if (n != fill(b, y)) return false
            if (n == 0) return true
            for (i in 0 until n) if (x[i] != y[i]) return false
        }
    }

    /** Llena [buffer] o llega al final. `readNBytes` no existe hasta Android 13. */
    private fun fill(from: InputStream, buffer: ByteArray): Int {
        var n = 0
        while (n < buffer.size) {
            val more = from.read(buffer, n, buffer.size - n)
            if (more < 0) break
            n += more
        }
        return n
    }

    private fun read(chosen: Uri, limit: Int): ByteArray =
        checkNotNull(resolver.openInputStream(chosen)).use {
            val bytes = ByteArrayOutputStream()
            val chunk = ByteArray(CHUNK)
            while (true) {
                val n = it.read(chunk)
                if (n < 0) break
                bytes.write(chunk, 0, n)
                check(bytes.size() <= limit) { "El archivo es demasiado grande" }
            }
            bytes.toByteArray()
        }

    private companion object {
        const val WRITE = 7006
        const val PICK = 7007
        const val TRASH = 7008
        const val CHUNK = 64 * 1024
    }
}
