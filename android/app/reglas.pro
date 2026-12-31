# El motor de audio usa Media3 para la notificación y no trae reglas propias. Su parte es
# pequeña: se guarda entera, para que un aviso del sistema no falte solo en la versión final.
-keep class com.alesdrnz.mpv_audio_kit.** { *; }

# Los nombres se conservan: ocupan poco y dejan leer un informe de error.
-dontobfuscate
