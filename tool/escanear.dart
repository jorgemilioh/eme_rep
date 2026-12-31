import 'package:reproductor/src/rust/api/library.dart';

/// Escanea una carpeta suelta, para las pruebas.
Stream<ScanEvent> scanFolder(Library library, String path) async* {
  await library.addRoot(path: path);
  yield* library.scan();
}
