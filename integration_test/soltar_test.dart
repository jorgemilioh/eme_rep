// Soltar un archivo en la ventana de Windows: el mensaje del sistema llega a Dart.
// flutter test integration_test/soltar_test.dart -d windows
import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:reproductor/app/theme_files.dart';

final _user = DynamicLibrary.open('user32.dll');
final _kernel = DynamicLibrary.open('kernel32.dll');

final _next = _user
    .lookupFunction<
      IntPtr Function(IntPtr, IntPtr, Pointer<Uint16>, Pointer<Uint16>),
      int Function(int, int, Pointer<Uint16>, Pointer<Uint16>)
    >('FindWindowExW');
final _owner = _user
    .lookupFunction<
      Uint32 Function(IntPtr, Pointer<Uint32>),
      int Function(int, Pointer<Uint32>)
    >('GetWindowThreadProcessId');
final _style = _user
    .lookupFunction<IntPtr Function(IntPtr, Int32), int Function(int, int)>(
      'GetWindowLongPtrW',
    );
final _post = _user
    .lookupFunction<
      Int32 Function(IntPtr, Uint32, IntPtr, IntPtr),
      int Function(int, int, int, int)
    >('PostMessageW');
final _alloc = _kernel
    .lookupFunction<
      Pointer<Uint8> Function(Uint32, IntPtr),
      Pointer<Uint8> Function(int, int)
    >('GlobalAlloc');

/// Las ventanas de esta prueba que aceptan archivos, y de ninguna otra app.
List<int> _windows() {
  const acceptFiles = 0x10;
  final id = _alloc(0x40, 4).cast<Uint32>();
  final found = <int>[];
  for (
    var w = _next(0, 0, nullptr, nullptr);
    w != 0;
    w = _next(0, w, nullptr, nullptr)
  ) {
    _owner(w, id);
    if (id.value == pid && _style(w, -20) & acceptFiles != 0) found.add(w);
  }
  return found;
}

/// Lo que manda el explorador: una cabecera de 20 bytes y las rutas en UTF-16.
int _drop(List<String> paths) {
  final units = [
    for (final p in paths) ...[...p.codeUnits, 0],
    0,
  ];
  final memory = _alloc(0x40, 20 + units.length * 2);
  memory.cast<Uint32>()[0] = 20;
  memory.cast<Uint32>()[4] = 1;
  final text = (memory + 20).cast<Uint16>();
  for (final (i, u) in units.indexed) {
    text[i] = u;
  }
  return memory.address;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('los archivos soltados llegan leídos', (tester) async {
    final folder = await Directory.systemTemp.createTemp('soltar');
    final one = File('${folder.path}\\Ñandú 🎵.tema');
    await one.writeAsString('uno');
    final two = File('${folder.path}\\dos.json');
    await two.writeAsString('dos');

    final got = <List<String>>[];
    await ThemeFiles().listen(got.add);
    final window = _windows().single;
    const dropFiles = 0x233;
    _post(window, dropFiles, _drop([one.path]), 0);
    // Una carpeta entre medias no estropea lo demás.
    _post(window, dropFiles, _drop([two.path, folder.path, one.path]), 0);
    for (var i = 0; i < 100 && got.length < 2; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(got, [
      ['uno'],
      ['dos', '', 'uno'],
    ]);
    await folder.delete(recursive: true);
  });
}
