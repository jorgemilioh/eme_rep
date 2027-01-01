// Reúne en un archivo las licencias de todo lo que lleva dentro un APK, para publicarlo a su lado:
//   dart run tool/avisos.dart <archivo.apk> <salida.txt>
// Sin archivos, pone al día las de Rust que enseña la app, en assets/licencias.txt. Hace falta al
// cambiar rust/Cargo.lock o core/Cargo.toml.
// ignore_for_file: implementation_imports
import 'dart:convert';
import 'dart:io';

import 'package:mpv_audio_kit/src/internals/libmpv_licenses.dart';
import 'package:mpv_audio_kit/src/internals/libmpv_release.dart';

void main(List<String> args) {
  if (args.isEmpty) return _inApp();
  final out = StringBuffer('''
Avisos de terceros de Eme Rep

Eme Rep es software libre, con la licencia GPL-3.0. Su código está en
https://github.com/jorgemilioh/eme_rep

Usa libmpv (mpv y FFmpeg), con la licencia LGPL, versión 3 o posterior, como biblioteca aparte. Es la
$libmpvRelease de https://github.com/ales-drnz/libmpv-scripts, sin modificar; ahí, y en
https://github.com/ales-drnz/mpv_audio_kit/releases, están su código y el de lo que incluye.

Lo que sigue son las licencias de cada parte: 1) libmpv, 2) bibliotecas de Rust, 3) letras,
4) Flutter y paquetes de Dart.
''');
  void part(String title, String text) => out.write('\n${'=' * 80}\n$title\n${'=' * 80}\n\n${text.trim()}\n');

  for (final (names, text) in libmpvLicenses) {
    part('1. libmpv: ${names.join(', ')}', text);
  }
  for (final (title, text) in _crates(['aarch64-linux-android'])) {
    part('2. Rust: $title', text);
  }
  part('3. Letras', File('assets/letras/OFL.txt').readAsStringSync());
  part('4. Flutter y paquetes de Dart', _flutter(args[0]));
  File(args[1]).writeAsStringSync('$out');
}

/// Como el NOTICES de Flutter: los nombres, una línea vacía y el texto. Muchas comparten el mismo.
void _inApp() {
  final byText = <String, List<String>>{};
  for (final (title, text) in _crates(['aarch64-linux-android', 'x86_64-pc-windows-msvc'])) {
    (byText[text] ??= []).add(title.split(' ').first);
  }
  File('assets/licencias.txt').writeAsStringSync([
    for (final MapEntry(key: text, value: names) in byText.entries) '${names.join('\n')}\n\n$text',
  ].join('\n${'-' * 80}\n'));
}

Iterable<(String, String)> _crates(List<String> targets) sync* {
  String cargo(List<String> args) {
    final run = Process.runSync('cargo', [...args, '--offline', '--manifest-path', 'rust/Cargo.toml'],
        stdoutEncoding: utf8, stderrEncoding: utf8);
    if (run.exitCode != 0) throw run.stderr as String;
    return run.stdout as String;
  }

  // Solo lo que acaba en el APK, sin lo que hace falta para compilar o probar.
  final used = {
    for (final target in targets)
      for (final line in const LineSplitter().convert(cargo(
          ['tree', '--target', target, '-e', 'normal', '--prefix', 'none', '-f', '{p}'])))
        line.split(' ').take(2).join(' '),
  };
  final all = (jsonDecode(cargo(['metadata', '--format-version', '1'])) as Map)['packages'] as List;
  final name = RegExp(r'^(licen[cs]e|copying|unlicense|notice)', caseSensitive: false);
  for (final Map crate in all) {
    final title = '${crate['name']} v${crate['version']}';
    if (crate['source'] == null || !used.contains(title)) continue;
    final texts = [
      for (final file in File(crate['manifest_path'] as String).parent.listSync().whereType<File>())
        if (name.hasMatch(file.uri.pathSegments.last)) file.readAsStringSync().trim(),
    ];
    final license = 'Licencia: ${crate['license']}';
    yield (
      title,
      targets.length == 1 || texts.isEmpty
          ? [license, 'Código: ${crate['repository']}', ...texts].join('\n\n')
          : [license, ...texts].join('\n\n'),
    );
  }
}

String _flutter(String apk) {
  final run = Process.runSync('tar', ['-xOf', apk, 'assets/flutter_assets/NOTICES.Z'], stdoutEncoding: null);
  if (run.exitCode != 0) throw run.stderr as Object;
  return utf8.decode(gzip.decode(run.stdout as List<int>));
}
