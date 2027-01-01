# Eme Rep

> **Hecho con ayuda de inteligencia artificial.** El código, las pruebas y esta documentación se han
> escrito con Claude Code, la herramienta de programación de Anthropic, siguiendo las ideas, las
> decisiones y las pruebas de su autor.

Reproductor de música local para Windows y Android. La interfaz es Flutter (`lib/`), la biblioteca
es Rust (`core/`, con el puente en `rust/`) y el sonido, libmpv.

## Descargar

El APK de cada versión está en [Releases](https://github.com/jorgemilioh/eme_rep/releases/latest), para
Android 11 o posterior en móviles de 64 bits (arm64). Cada versión se instala encima de la anterior y
conserva los datos. Android avisa de que la app es desconocida porque no viene de Google Play.

El nombre visible es Eme Rep; por dentro sigue siendo `reproductor`. El identificador de Android y
los campos CompanyName y ProductName de `windows/runner/Runner.rc` no se cambian: con otros, la
app empezaría de cero en cada equipo.

## Compilar

```sh
# Android
flutter build apk --release --target-platform android-arm64 --split-debug-info=build/simbolos \
  --dart-define-from-file=claves.json

# Una copia de prueba que se instala al lado y enseña sus medidas en Ajustes
flutter build apk --release --target-platform android-arm64 --split-debug-info=build/simbolos \
  --android-project-arg prueba=true --dart-define=PRUEBA=true --dart-define-from-file=claves.json

# Windows, y después su instalador con Inno Setup 6
flutter build windows --release --split-debug-info=build/simbolos --dart-define-from-file=claves.json
ISCC.exe /DVersion=0.16.0 "/DRuntime=<carpeta Microsoft.VC145.CRT>" windows/instalador.iss
```

Ese APK lleva la clave de pruebas de quien lo compila. Para repartirlo se firma con la de la app, que
solo tiene su autor; la primera vez, este programa la crea:

```powershell
powershell -ExecutionPolicy Bypass -File tool\firmar.ps1 -Apk <archivo>
```

`claves.json` no está en el repositorio: `{"ACOUSTID": "<clave de la aplicación>"}`, de
https://acoustid.org/my-applications. Sin ella la app funciona igual, pero no ofrece reconocer por
el sonido.

`build/simbolos` hace falta para leer un informe de error de esa misma compilación
(`flutter symbolize`).

Con cada APK se publican las licencias de lo que lleva dentro, que reúne
`dart run tool/avisos.dart <archivo.apk> <salida.txt>`.
En la app están en Ajustes, «Acerca de y licencias»: las de Rust salen de `assets/licencias.txt`, que se rehace
con `dart run tool/avisos.dart` al cambiar las dependencias.

## Temas y reproductores

Un tema es una entrada de `lib/theme/app_theme.dart`: los dieciocho incluidos solo son datos, y los
que hace el usuario se guardan como archivos `.tema`. Un reproductor es un archivo de
`lib/player/skins/`, apuntado en `PlayerSkin.all`.

Las letras de `assets/letras/` son de Google Fonts, con licencia OFL (`OFL.txt`). Solo se carga la del
tema en uso.

## Probar

```sh
flutter test test
cd core && cargo test
flutter test integration_test/<nombre>_test.dart -d windows --dart-define=MUSICA=<carpeta>
```

`tool/medir.dart` mide el arranque, el desplazamiento y lo que cuesta cada reproductor; `tool/iconos.dart` dibuja los iconos.

## Licencia

Copyright (C) 2026 jorgemilioh. Eme Rep es software libre, con la licencia GPL-3.0: el texto completo
está en [LICENSE](LICENSE). Lo que viene de otros conserva la suya: las letras de `assets/letras/`
(OFL) y `rust_builder/cargokit/`.
