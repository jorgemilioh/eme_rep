import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'app/scope.dart';
import 'app/settings.dart';
import 'app/shell.dart';
import 'app/theme_files.dart';
import 'app/trial.dart';
import 'app/version.dart';
import 'data/acoustid.dart';
import 'data/data_model.dart';
import 'data/sources.dart';
import 'data/song_files.dart';
import 'library/library_model.dart';
import 'lyrics/lrclib.dart';
import 'lyrics/lyrics_model.dart';
import 'player/audio_engine.dart';
import 'player/player_model.dart';
import 'player/volume_model.dart';
import 'src/rust/api/library.dart';
import 'src/rust/frb_generated.dart';
import 'theme/theme_model.dart';
import 'theme/tones.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await RustLib.init();
  final data = (await getApplicationSupportDirectory()).path;
  if (kDebugMode) debugPrint('Datos en $data');
  await launch(data);
  if (trial) unawaited(Measures.take());
}

/// Abre la app con los datos de esa carpeta. Lo que no hace falta para ver las canciones espera a
/// que se vean.
Future<LibraryModel> launch(String data) async {
  final covers = '$data/caratulas';
  final library = await Library.open(dataDir: data);
  final model = LibraryModel(library, covers);
  final (settings, _) = await (Settings.load(library), model.refresh()).wait;
  final engine = MpvEngine(
    after: WidgetsBinding.instance.waitUntilFirstFrameRasterized,
  );
  final player = PlayerModel(engine, library, covers);
  final lyrics = LyricsModel(library, player, settings, online: Lrclib());
  final volume = VolumeModel.device(engine, settings);
  final themes = ThemeModel(
    settings,
    ThemeFiles(),
    dark:
        WidgetsBinding.instance.platformDispatcher.platformBrightness ==
        Brightness.dark,
  );
  final songData = DataModel(
    model,
    player,
    Sources(),
    SongFiles.device(),
    AcoustId(data),
  );
  // Al ocultarse, Android puede cerrar la app sin avisar.
  AppLifecycleListener(
    onHide: () {
      player.hidden = true;
      unawaited(player.flush());
    },
    onShow: () => player.hidden = false,
    onResume: themes.sync,
    onExitRequested: () async {
      await player.flush();
      return AppExitResponse.exit;
    },
  );
  runApp(
    App(
      library: model,
      player: player,
      settings: settings,
      lyrics: lyrics,
      volume: volume,
      themes: themes,
      data: songData,
    ),
  );
  // Antes que la sesión: el volumen tiene que estar puesto cuando suene algo.
  unawaited(volume.restore());
  unawaited(player.restore());
  unawaited(model.start());
  unawaited(songData.load());
  return model;
}

class App extends StatefulWidget {
  const App({
    super.key,
    required this.library,
    required this.player,
    required this.settings,
    required this.lyrics,
    required this.volume,
    required this.themes,
    required this.data,
  });

  final LibraryModel library;
  final PlayerModel player;
  final Settings settings;
  final LyricsModel lyrics;
  final VolumeModel volume;
  final ThemeModel themes;
  final DataModel data;

  @override
  State<App> createState() => _AppState();
}

class _AppState extends State<App> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    widget.themes.addListener(_repaint);
    widget.player.addListener(_wear);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.themes.removeListener(_repaint);
    widget.player.removeListener(_wear);
    super.dispose();
  }

  void _wear() => widget.themes.wear(widget.player.current?.color);

  @override
  void didChangePlatformBrightness() => unawaited(
    widget.themes.follow(
      dark:
          WidgetsBinding.instance.platformDispatcher.platformBrightness ==
          Brightness.dark,
    ),
  );

  /// El tema se lee en todas partes sin pasarlo de mano en mano: al cambiar, se repinta todo.
  void _repaint() {
    void visit(Element e) {
      e
        ..markNeedsBuild()
        ..visitChildren(visit);
    }

    setState(() {});
    (context as Element).visitChildren(visit);
  }

  @override
  Widget build(BuildContext context) => Scope(
    library: widget.library,
    player: widget.player,
    settings: widget.settings,
    lyrics: widget.lyrics,
    volume: widget.volume,
    themes: widget.themes,
    data: widget.data,
    child: MaterialApp(
      title: appName,
      debugShowCheckedModeBanner: false,
      theme: appTheme(),
      themeAnimationDuration: Duration.zero,
      builder: (context, child) => AnnotatedRegion(
        value: systemBars,
        child: MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: ThemeScaler.over(MediaQuery.textScalerOf(context)),
          ),
          child: child!,
        ),
      ),
      home: const Shell(),
    ),
  );
}
