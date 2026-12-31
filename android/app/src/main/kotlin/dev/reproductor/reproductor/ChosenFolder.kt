package dev.reproductor.reproductor

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract

/** Una carpeta que elige el usuario: la app solo puede entrar en ella, y Android lo recuerda. */
class ChosenFolder(
    private val activity: Activity,
    private val key: String,
    private val writes: Boolean,
) {
    private val kept by lazy {
        activity.getSharedPreferences("carpetas", Context.MODE_PRIVATE)
    }
    private val held get() = activity.contentResolver.persistedUriPermissions

    /** `null` si no hay o si se ha retirado el permiso. */
    val tree: Uri?
        get() {
            val uri = kept.getString(key, null)?.let(Uri::parse)
                // Hasta la 0.8.0 solo se elegía la de letras, y no se apuntaba.
                ?: held.firstOrNull { !writes && !it.isWritePermission }?.uri
                ?: return null
            return uri.takeIf {
                held.any { it.uri == uri && it.isReadPermission && (it.isWritePermission || !writes) }
            }
        }

    /** `Reproductor/Temas`. */
    val name: String?
        get() = tree?.let {
            DocumentsContract.getTreeDocumentId(it).substringAfter(':').ifEmpty { "/" }
        }

    /** El selector del sistema, abierto en [start] si no hay una elegida. */
    fun picker(start: String): Intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
        .putExtra(Intent.EXTRA_LOCAL_ONLY, true)
        .putExtra(
            DocumentsContract.EXTRA_INITIAL_URI,
            tree?.let {
                DocumentsContract.buildDocumentUriUsingTree(
                    it,
                    DocumentsContract.getTreeDocumentId(it),
                )
            } ?: DocumentsContract.buildDocumentUri(STORAGE, start),
        )

    fun keep(chosen: Uri) {
        // Un acceso directo del selector, como «Descargas», no dice dónde está de verdad.
        check(chosen.authority == STORAGE) {
            "Elígela entrando por el almacenamiento del móvil, no por un acceso directo"
        }
        val old = tree
        activity.contentResolver.takePersistableUriPermission(
            chosen,
            if (writes) READ or WRITE else READ,
        )
        kept.edit().putString(key, chosen.toString()).apply()
        if (old != null && old != chosen) release(old)
    }

    fun leave() {
        val old = tree
        kept.edit().remove(key).apply()
        old?.let(::release)
    }

    /** Devuelve el permiso, salvo lo que use otra función con la misma carpeta. */
    private fun release(uri: Uri) {
        val shared = kept.all.values.contains(uri.toString())
        val modes = if (!shared) READ or WRITE else if (writes) WRITE else return
        runCatching { activity.contentResolver.releasePersistableUriPermission(uri, modes) }
    }

    companion object {
        const val STORAGE = "com.android.externalstorage.documents"
        private const val READ = Intent.FLAG_GRANT_READ_URI_PERMISSION
        private const val WRITE = Intent.FLAG_GRANT_WRITE_URI_PERMISSION
    }
}
