package dev.reproductor.reproductor

import android.app.Activity
import android.content.ClipData
import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.concurrent.thread

/** La carpeta de temas, y temas que van y vienen de otras apps. */
class ThemeFiles(private val activity: Activity) {
    private val folder = ChosenFolder(activity, "temas", writes = true)
    private var waiting: MethodChannel.Result? = null
    private lateinit var channel: MethodChannel

    /** El que abrió la app, hasta que Dart lo pide. */
    private var pending = emptyList<Uri>()
    private var listening = false

    fun attach(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "reproductor/archivos")
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "carpeta" -> result.success(folder.name)
                "elegirCarpeta" -> ask(folder.picker(PLACE), FOLDER, result)
                "dejarCarpeta" -> {
                    folder.leave()
                    result.success(null)
                }
                "nombres" -> work(result) { children().values.toList() }
                "leer" -> work(result) {
                    val ending = call.arguments as String
                    children().filterValues { it.endsWith(ending, ignoreCase = true) }.entries
                        .associate { (id, name) -> name to read(inFolder(id)) }
                }
                "escribir" -> work(result) {
                    write(call.argument<String>("nombre")!!, call.argument<String>("texto")!!)
                }
                "borrar" -> work(result) {
                    find(call.arguments as String)
                        ?.let { DocumentsContract.deleteDocument(resolver, it) }
                }
                "abrir" -> {
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
                        // Android no conoce los .tema.
                        .setType("*/*")
                        .addCategory(Intent.CATEGORY_OPENABLE)
                        .putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
                        .putExtra(
                            DocumentsContract.EXTRA_INITIAL_URI,
                            DocumentsContract.buildDocumentUri(ChosenFolder.STORAGE, PLACE),
                        )
                    ask(intent, OPEN, result)
                }
                "pendientes" -> {
                    listening = true
                    val uris = pending
                    pending = emptyList()
                    read(uris, result::success)
                }
                "compartir" -> runCatching {
                    share(call.argument<String>("nombre")!!, call.argument<String>("texto")!!)
                }.fold({ result.success(null) }) { result.error("compartir", it.message, null) }
                else -> result.notImplemented()
            }
        }
    }

    // ── Selectores ───────────────────────────────────────────────────

    private fun ask(intent: Intent, code: Int, result: MethodChannel.Result) {
        waiting?.success(null)
        waiting = result
        runCatching { activity.startActivityForResult(intent, code) }.onFailure {
            waiting = null
            result.error("archivos", it.message, null)
        }
    }

    fun onResult(code: Int, data: Intent?) {
        if (code != FOLDER && code != OPEN) return
        val result = waiting ?: return
        waiting = null
        if (code == OPEN) return read(data?.let(::urisIn).orEmpty(), result::success)
        val chosen = data?.data ?: return result.success(null)
        runCatching { folder.keep(chosen) }
            .fold({ result.success(folder.name) }) { result.error("carpeta", it.message, null) }
    }

    // ── Los archivos de la carpeta ───────────────────────────────────

    private val resolver: ContentResolver get() = activity.contentResolver

    /** Fuera del hilo de la pantalla. A Dart solo le llegan listas y mapas. */
    private fun work(result: MethodChannel.Result, job: () -> Any?) {
        thread(name = "temas") {
            val done = runCatching(job)
            activity.runOnUiThread {
                done.fold({ result.success(it as? List<*> ?: it as? Map<*, *>) }) {
                    result.error("carpeta", it.message, null)
                }
            }
        }
    }

    private fun tree(): Uri = checkNotNull(folder.tree) { "Falta elegir la carpeta" }

    private fun inFolder(document: String): Uri =
        DocumentsContract.buildDocumentUriUsingTree(tree(), document)

    /** Los archivos que hay, con su nombre. */
    private fun children(): Map<String, String> {
        val tree = tree()
        val root = DocumentsContract.getTreeDocumentId(tree)
        // Una carpeta borrada se lista como si estuviera vacía: hay que mirar antes si está.
        val there = resolver.query(inFolder(root), COLUMNS, null, null, null)
            ?.use { it.moveToFirst() }
        check(there == true) { "Esa carpeta ya no está" }
        val list = DocumentsContract.buildChildDocumentsUriUsingTree(tree, root)
        val found = mutableMapOf<String, String>()
        checkNotNull(resolver.query(list, COLUMNS, null, null, null)).use {
            while (it.moveToNext()) {
                if (it.getString(2) == Document.MIME_TYPE_DIR) continue
                found[it.getString(0)] = it.getString(1) ?: continue
            }
        }
        return found
    }

    private fun find(name: String): Uri? =
        children().entries.firstOrNull { it.value.equals(name, ignoreCase = true) }
            ?.let { inFolder(it.key) }

    private fun write(name: String, text: String) {
        val file = find(name) ?: DocumentsContract.createDocument(
            resolver,
            inFolder(DocumentsContract.getTreeDocumentId(tree())),
            TYPE,
            name,
        )
        checkNotNull(resolver.openOutputStream(checkNotNull(file), "wt"))
            .use { it.write(text.toByteArray()) }
    }

    // ── De y para otras apps ─────────────────────────────────────────

    /** Un archivo tocado en otra app, o compartido con esta. */
    fun onIntent(intent: Intent) {
        // Abrir desde las recientes repite el último: ese ya se importó.
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        if (intent.action !in INCOMING) return
        // Solo lo que la otra app presta: nunca una ruta, que podría ser de esta.
        val uris = urisIn(intent).filter { it.scheme == ContentResolver.SCHEME_CONTENT }
        if (uris.isEmpty()) return
        if (!listening) {
            pending = uris
            return
        }
        read(uris) { channel.invokeMethod("recibidos", it) }
    }

    private fun urisIn(intent: Intent): List<Uri> {
        val clip = intent.clipData
        val many = clip?.let { (0 until it.itemCount).mapNotNull { i -> it.getItemAt(i).uri } }
        if (!many.isNullOrEmpty()) return many
        @Suppress("DEPRECATION")
        val stream = when (intent.action) {
            Intent.ACTION_SEND -> listOfNotNull(intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))
            Intent.ACTION_SEND_MULTIPLE ->
                intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM).orEmpty()
            else -> emptyList()
        }
        return stream.ifEmpty { listOfNotNull(intent.data) }
    }

    /** Lo que no se puede leer llega vacío: Dart dirá que no es un tema. */
    private fun read(uris: List<Uri>, done: (List<String>) -> Unit) {
        thread(name = "temas") {
            val texts = uris.take(MAX_FILES).map(::read)
            activity.runOnUiThread { done(texts) }
        }
    }

    /** Un tema ocupa menos de 1 kB: de algo más grande no se lee más. */
    private fun read(file: Uri): String = runCatching {
        resolver.openInputStream(file)!!.bufferedReader().use {
            val buffer = CharArray(MAX_CHARS)
            var size = 0
            while (size < MAX_CHARS) {
                val n = it.read(buffer, size, MAX_CHARS - size)
                if (n < 0) break
                size += n
            }
            String(buffer, 0, size)
        }
    }.getOrDefault("")

    private fun share(name: String, text: String) {
        val folder = File(activity.cacheDir, "compartir")
        // El anterior ya se envió.
        folder.deleteRecursively()
        folder.mkdirs()
        val file = File(folder, name).apply { writeText(text) }
        val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.temas", file)
        val send = Intent(Intent.ACTION_SEND)
            .setType(TYPE)
            .putExtra(Intent.EXTRA_STREAM, uri)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        send.clipData = ClipData.newRawUri(name, uri)
        val chooser = Intent.createChooser(send, name)
        // A uno mismo no hace falta.
        chooser.putExtra(Intent.EXTRA_EXCLUDE_COMPONENTS, arrayOf(activity.componentName))
        activity.startActivity(chooser)
    }

    private companion object {
        const val FOLDER = 7004
        const val OPEN = 7005
        const val PLACE = "primary:Reproductor/Temas"
        const val TYPE = "application/octet-stream"
        const val MAX_CHARS = 64 * 1024
        const val MAX_FILES = 100
        val COLUMNS = arrayOf(
            Document.COLUMN_DOCUMENT_ID,
            Document.COLUMN_DISPLAY_NAME,
            Document.COLUMN_MIME_TYPE,
        )
        val INCOMING =
            setOf(Intent.ACTION_VIEW, Intent.ACTION_SEND, Intent.ACTION_SEND_MULTIPLE)
    }
}
