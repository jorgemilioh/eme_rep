/// Textos con números, en español.
String songs(int n) => n == 1 ? '1 canción' : '${number(n)} canciones';

String folders(int n) => n == 1 ? '1 carpeta' : '${number(n)} carpetas';

String albums(int n) => n == 1 ? '1 álbum' : '${number(n)} álbumes';

/// 9999 → «9999», 12345 → «12.345».
String number(int n) => n < 10000
    ? '$n'
    : '$n'.replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => '.');

/// 3:05, 1:02:03.
String length(int ms) {
  final s = ms ~/ 1000;
  String two(int v) => '$v'.padLeft(2, '0');
  return s < 3600
      ? '${s ~/ 60}:${two(s % 60)}'
      : '${s ~/ 3600}:${two(s ~/ 60 % 60)}:${two(s % 60)}';
}

/// Une lo que no esté vacío.
String joined(Iterable<String?> parts) =>
    parts.where((p) => p != null && p.isNotEmpty).join(' · ');
