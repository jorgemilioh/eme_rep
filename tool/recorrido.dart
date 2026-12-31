import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:reproductor/app/settings.dart';
import 'package:reproductor/app/shell.dart';
import 'package:reproductor/app/theme_files.dart';
import 'package:reproductor/data/acoustid.dart';
import 'package:reproductor/data/data_model.dart';
import 'package:reproductor/data/edition.dart';
import 'package:reproductor/data/musicbrainz.dart';
import 'package:reproductor/data/song_files.dart';
import 'package:reproductor/library/library_model.dart';
import 'package:reproductor/app/web.dart';
import 'package:reproductor/lyrics/lrclib.dart';
import 'package:reproductor/lyrics/lyrics_model.dart';
import 'package:reproductor/main.dart';
import 'package:reproductor/player/audio_engine.dart';
import 'package:reproductor/player/player_model.dart';
import 'package:reproductor/player/volume_model.dart';
import 'package:reproductor/src/rust/api/library.dart';
import 'package:reproductor/theme/theme_model.dart';
import 'package:reproductor/src/rust/frb_generated.dart';

const music = String.fromEnvironment('MUSICA');
const _shots = String.fromEnvironment('CAPTURAS');

void prepare() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Si alguien minimiza la ventana, la prueba sigue: oculta, Flutter dejaría de pintar.
  SystemChannels.lifecycle.setMessageHandler((_) async => null);
}

/// Una copia de la música, para las pruebas que cambian los archivos.
Future<Directory> copyMusic() async {
  final to = await Directory.systemTemp.createTemp('musica');
  await for (final f in Directory(music).list(recursive: true)) {
    if (f is! File) continue;
    final path = '${to.path}${f.path.substring(music.length)}';
    await Directory(path).parent.create(recursive: true);
    await f.copy(path);
  }
  return to;
}

/// Si [copy] es idéntica a la música de la que salió.
Future<bool> sameMusic(Directory copy) async {
  final all = [
    await for (final f in copy.list(recursive: true))
      if (f is File) f,
  ];
  for (final f in all) {
    final from = File('$music${f.path.substring(copy.path.length)}');
    if (!await from.exists()) return false;
    if (!listEquals(await f.readAsBytes(), await from.readAsBytes())) {
      return false;
    }
  }
  return all.length ==
      await Directory(music)
          .list(recursive: true)
          .where((f) => f is File)
          .length;
}

/// Una carpeta de temas de mentira: las pruebas no tocan la del usuario ni abren ventanas.
class WalkFiles extends ThemeFiles {
  WalkFiles(this.folder);

  String folder;

  /// Como en Android: puede no haber carpeta.
  @override
  bool optional = false;
  bool has = true;

  /// Lo que devolverán los cuadros del sistema.
  String? chosen;
  List<String> opened = const [];
  final List<String> revealed = [];
  void Function(List<String>)? receive;

  @override
  Future<bool> hasFolder() async => has;
  @override
  Future<void> leaveFolder() async => has = false;

  @override
  Future<String> defaultFolder() async => folder;
  @override
  Future<String?> chooseFolder() async {
    has = has || chosen != null;
    return chosen;
  }

  @override
  Future<List<String>> open(String folder) async => opened;
  @override
  Future<void> reveal(String folder) async => revealed.add(folder);
  @override
  Future<void> listen(void Function(List<String> texts) onThemes) async =>
      receive = onThemes;
}

/// LRCLIB de mentira: las pruebas no salen a Internet.
class WalkLrclib extends Lrclib {
  FoundLyrics? same;
  List<FoundLyrics> similar = const [];

  /// Si está, todo falla con este aviso.
  String? fails;
  final List<String> searched = [];

  @override
  Future<FoundLyrics?> exact(Track track) async {
    if (fails case final f?) throw WebException(f);
    return same;
  }

  @override
  Future<List<FoundLyrics>> search(String words, Track track) async {
    searched.add(words);
    if (fails case final f?) throw WebException(f);
    return similar;
  }
}

/// MusicBrainz de mentira.
class WalkMusicBrainz extends MusicBrainz {
  List<Edition> Function(List<Track> tracks) finds = (_) => const [];
  Uint8List? art;
  String? fails;
  int asked = 0;
  Duration slow = Duration.zero;

  Future<List<Edition>> _find(List<Track> tracks) async {
    asked++;
    await Future<void>.delayed(slow);
    if (fails case final f?) throw WebException(f);
    return finds(tracks);
  }

  @override
  Future<List<Edition>> forSong(Track track, {String? words}) async =>
      _find([track]);
  @override
  Future<List<Edition>> forAlbum(List<Track> tracks, {String? words}) async =>
      _find(tracks);
  Edition? heard;
  @override
  Future<List<Edition>> forRecordings(Track track, List<String> ids) async => [
    ?heard,
  ];
  @override
  Future<Edition> complete(Edition e) async => e;
  Duration slowHas = Duration.zero;
  @override
  Future<bool> hasCover(String group) async {
    await Future<void>.delayed(slowHas);
    return art != null;
  }

  Duration slowArt = Duration.zero;
  @override
  Future<Uint8List?> cover(String group) async {
    await Future<void>.delayed(slowArt);
    return art;
  }
}

/// Un WAV con una nota distinta cada medio segundo.
Uint8List melody(int seconds) {
  const rate = 22050;
  final random = Random(5);
  final notes = [
    for (var i = 0; i < seconds * 2; i++) 220 * pow(2, random.nextInt(24) / 12),
  ];
  final size = seconds * rate * 2;
  final data = ByteData(44 + size)
    ..setUint32(4, 36 + size, Endian.little)
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, rate, Endian.little)
    ..setUint32(28, rate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little)
    ..setUint32(40, size, Endian.little);
  final bytes = data.buffer.asUint8List();
  for (final (at, name) in [
    (0, 'RIFF'),
    (8, 'WAVE'),
    (12, 'fmt '),
    (36, 'data'),
  ]) {
    bytes.setAll(at, name.codeUnits);
  }
  for (var i = 0; i < seconds * rate; i++) {
    final wave = sin(2 * pi * notes[i * 2 ~/ rate] * i / rate);
    data.setInt16(44 + i * 2, (wave * 9000).round(), Endian.little);
  }
  return bytes;
}

/// AcoustID de mentira. La huella sí se calcula.
class WalkAcoustId extends AcoustId {
  WalkAcoustId(super.dataDir) : super(app: 'apli');

  List<String> ids = const [];
  final List<String> prints = [];

  @override
  Future<List<String>> recordings(String print, {required int ms}) async {
    prints.add(print);
    return ids;
  }
}

/// Los archivos de música de verdad, sin las ventanas del sistema.
class WalkSongs extends SongFiles {
  /// Una carpeta hace de papelera, para no llenar la del usuario. Con
  /// `--dart-define=PAPELERA=true` se usa la de verdad.
  Directory? bin;

  /// Como en Android, que pregunta si a la papelera o para siempre.
  bool erases = false;

  @override
  bool get canErase => erases;

  @override
  Future<Discarded?> discard(
    Library library,
    Track song, {
    bool forever = false,
  }) async {
    if (forever) {
      await File(song.path).delete();
      return (gone: await library.discard(id: song.id, done: true), back: null);
    }
    if (const bool.fromEnvironment('PAPELERA')) {
      return super.discard(library, song);
    }
    await File(song.path)
        .rename('${bin!.path}/${song.path.split(RegExp(r'[\\/]')).last}');
    return (gone: await library.discard(id: song.id, done: true), back: null);
  }

  Uint8List? image;

  @override
  Future<Uint8List?> pickImage() async => image;

  Uint8List? words;

  @override
  Future<Uint8List?> pickLyrics() async => words;
}

/// La app entera con datos propios, para recorrerla como lo haría una persona.
class Walk {
  Walk._(this.tester, this._data, this.library);

  static Future<Walk> start(WidgetTester tester) async {
    await RustLib.init();
    final data = await Directory.systemTemp.createTemp('recorrido');
    final library = await Library.open(dataDir: data.path);
    final walk = Walk._(tester, data, library);
    await walk.open();
    return walk;
  }

  final WidgetTester tester;
  final Directory _data;
  final Library library;
  late MpvEngine engine;
  late LibraryModel model;
  late PlayerModel player;
  late Settings settings;
  late LyricsModel lyrics;
  late VolumeModel volume;
  late ThemeModel themes;
  late DataModel data;
  final music = WalkMusicBrainz();

  final web = WalkLrclib();
  final songs = WalkSongs();
  late WalkAcoustId sound;

  late final files = WalkFiles('${_data.path}/Temas');

  /// El volumen que se oiría: las pruebas van en silencio.
  double heard = 1;
  final _screen = GlobalKey();

  Future<void> open() async {
    final covers = '${_data.path}/caratulas';
    engine = await MpvEngine.start();
    // ignore: invalid_use_of_visible_for_testing_member
    await engine.player.setVolume(0);
    model = LibraryModel(library, covers);
    player = PlayerModel(engine, library, covers);
    settings = await Settings.load(library);
    lyrics = LyricsModel(library, player, settings, online: web);
    volume = VolumeModel.app(settings, (level) async => heard = level);
    await volume.restore();
    themes = ThemeModel(settings, files);
    sound = WalkAcoustId(_data.path);
    data = DataModel(
      model,
      player,
      music,
      songs,
      sound,
      rest: const Duration(seconds: 1),
    );
    await player.restore();
  }

  Future<void> show() async {
    await tester.pumpWidget(
      RepaintBoundary(
        key: _screen,
        child: App(
          library: model,
          player: player,
          settings: settings,
          lyrics: lyrics,
          volume: volume,
          themes: themes,
          data: data,
        ),
      ),
    );
    await model.start();
    await data.load();
  }

  /// Cierra la app, pero no la base de datos.
  Future<void> close() async {
    await player.flush();
    await tester.pumpWidget(const SizedBox());
    data.dispose();
    lyrics.dispose();
    volume.dispose();
    model.dispose();
    player.dispose();
    await engine.dispose();
  }

  Future<void> end() async {
    tester.view.reset();
    await close();
    library.dispose();
    try {
      await _data.delete(recursive: true);
    } on FileSystemException {
      // Windows puede tardar en soltar la base de datos.
    }
  }

  Future<void> size(double w, double h) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = Size(w * 2, h * 2);
    await tester.pump();
  }

  /// Pinta hasta que se cumpla: el escaneo y el sonido van a su ritmo.
  Future<void> until(bool Function() ok, String what) async {
    final clock = Stopwatch()..start();
    while (!ok()) {
      if (clock.elapsed > const Duration(seconds: 15)) fail('Espera: $what');
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pump(const Duration(milliseconds: 600));
  }

  /// Con [still] no se espera a las carátulas: sirve para pillar una animación.
  Future<void> shot(String name, {bool still = false}) async {
    if (_shots.isEmpty) return;
    // Las carátulas se leen fuera de la prueba.
    for (var i = 0; i < 10 && !still; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final box =
        _screen.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await box.toImage();
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    await File('$_shots/$name.png').writeAsBytes(png!.buffer.asUint8List());
  }

  bool shows(String text) => find.text(text).evaluate().isNotEmpty;

  Future<void> tap(Finder what) async {
    await tester.tap(what, warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 600));
  }

  /// Con la ventana en segundo plano, Windows no le daría el teclado.
  Future<void> _front() async {
    tester.binding.handleViewFocusChanged(
      ui.ViewFocusEvent(
        viewId: tester.view.viewId,
        state: ui.ViewFocusState.focused,
        direction: ui.ViewFocusDirection.undefined,
      ),
    );
    await tester.pump();
  }

  Future<void> press(LogicalKeyboardKey key) async {
    await _front();
    await tester.sendKeyEvent(key);
  }

  /// Toca [field] y escribe en él.
  Future<void> write(Finder field, String text) async {
    await _front();
    await tap(field);
    await tester.enterText(field, text);
    await tester.pump(const Duration(milliseconds: 600));
  }

  Future<void> tapText(String text) => tap(find.text(text).last);
  Future<void> go(Section s) => tap(find.byIcon(s.icon).last);
}
