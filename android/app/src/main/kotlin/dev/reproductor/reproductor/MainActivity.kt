package dev.reproductor.reproductor

import android.content.Intent
import android.os.Bundle
import android.os.Process
import android.os.SystemClock
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val music = MusicAccess(this)
    private val lyrics = LyricsFolder(this)
    private val volume = DeviceVolume(this)
    private val themes = ThemeFiles(this)
    private val songs = SongFiles(this)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        music.attach(flutterEngine.dartExecutor.binaryMessenger)
        lyrics.attach(flutterEngine.dartExecutor.binaryMessenger)
        volume.attach(flutterEngine.dartExecutor.binaryMessenger)
        themes.attach(flutterEngine.dartExecutor.binaryMessenger)
        songs.attach(flutterEngine.dartExecutor.binaryMessenger)
        // Solo lo pide la copia de prueba, que mide lo que tarda en abrir.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "reproductor/medidas")
            .setMethodCallHandler { _, result ->
                result.success(SystemClock.uptimeMillis() - Process.getStartUptimeMillis())
            }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Al recrearse, el que la abrió ya se atendió.
        if (savedInstanceState == null) themes.onIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        themes.onIntent(intent)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        music.onResult(requestCode)
    }

    @Deprecated("La alternativa pide una actividad de androidx, y FlutterActivity no lo es.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        lyrics.onResult(requestCode, data)
        themes.onResult(requestCode, data)
        songs.onResult(requestCode, resultCode, data)
    }
}
