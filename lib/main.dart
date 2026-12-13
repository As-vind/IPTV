import 'dart:async';
import 'dart:io';

import 'dart:ui' show PlatformDispatcher;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import 'core/desktop.dart';
import 'core/net.dart';
import 'core/store.dart';
import 'ui/layout.dart';
import 'ui/profiles.dart';
import 'ui/scope.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';

/// Messages courts affichés hors de tout écran (listes déposées ou ouvertes avec l'application).
final messengerKey = GlobalKey<ScaffoldMessengerState>();

void _say(String msg) => messengerKey.currentState
  ?..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(msg), duration: const Duration(seconds: 4)));

/// Ajoute des listes M3U (fichiers déposés sur la fenêtre, ou ouverts avec l'application).
Future<void> importPlaylistFiles(AppState state, List<String> paths) async {
  for (final p in paths) {
    try {
      final name = await state.importPlaylistFile(p);
      _say('Liste « $name » ajoutée ✓');
    } catch (e) {
      _say('Impossible d’ajouter ${File(p).uri.pathSegments.last} : ${e is FormatException ? e.message : e}');
    }
  }
}

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  await Desktop.init();
  MediaKit.ensureInitialized();
  HttpOverrides.global = LaxHttpOverrides();
  final state = AppState();
  await state.init();
  // Erreurs : notées dans le journal (Paramètres → Journal, administration web) au lieu de passer inaperçues.
  FlutterError.onError = (d) {
    state.log('Erreur : ${d.exceptionAsString()}${d.library != null ? ' (${d.library})' : ''}');
    FlutterError.presentError(d);
  };
  PlatformDispatcher.instance.onError = (e, st) {
    state.log('Erreur : $e');
    return true;
  };
  // Mémoire des images limitée selon l'appareil (les TV ont souvent peu de mémoire)
  final ic = PaintingBinding.instance.imageCache;
  final low = state.hwTier == 'low' || state.sys.lowRam || (state.sys.totalMb > 0 && state.sys.totalMb < 2600);
  ic.maximumSizeBytes = (low ? 40 : state.sys.isTv ? 70 : 120) << 20;
  ic.maximumSize = low ? 600 : 1000; // images décodées à leur taille d'affichage : bien plus nombreuses dans le même budget
  // activité de l'utilisateur : les tâches lourdes (actualisation automatique) attendent qu'il soit au repos
  HardwareKeyboard.instance.addHandler((e) {
    state.lastInput = DateTime.now();
    return Desktop.onKey(e); // F11 : plein écran (ordinateur)
  });
  GestureBinding.instance.pointerRouter.addGlobalRoute((_) => state.lastInput = DateTime.now());
  runApp(IptvApp(state: state));
  // double-clic sur un fichier .m3u, ou « Ouvrir avec IPTV Player » (ordinateur)
  final files = playlistArgs(args);
  if (files.isNotEmpty) {
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(importPlaylistFiles(state, files)));
  }
}

class IptvApp extends StatefulWidget {
  final AppState state;
  const IptvApp({super.key, required this.state});

  /// Thème choisi : sombre, clair, ou automatique (suit le réglage de l'appareil).
  static bool wantsLight(AppState s) {
    final v = '${s.pset['ui_theme'] ?? 'dark'}';
    if (v == 'light') return true;
    if (v == 'auto') return PlatformDispatcher.instance.platformBrightness == Brightness.light;
    return false;
  }

  /// L'interface « Magazine » a sa propre palette claire, couleur papier.
  static bool wantsPaper(AppState s) => '${s.pset['ui_style'] ?? 'classic'}' == 'magazine';

  @override
  State<IptvApp> createState() => _IptvAppState();
}

/// L'application n'est reconstruite que si le thème change vraiment (et non à chaque mise à jour de l'état :
/// sinon tout l'écran se redessine sans arrêt et la navigation à la télécommande devient lourde).
class _IptvAppState extends State<IptvApp> {
  late bool _light;
  late bool _paper;
  late ThemeData _theme;

  @override
  void initState() {
    super.initState();
    _apply(IptvApp.wantsLight(widget.state), IptvApp.wantsPaper(widget.state));
    widget.state.addListener(_onState);
  }

  @override
  void dispose() {
    widget.state.removeListener(_onState);
    super.dispose();
  }

  void _apply(bool light, bool paper) {
    _paper = paper;
    _light = light || paper;
    _theme = buildTheme(light: light, paper: paper); // active aussi la palette (setPalette)
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: light ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: kBar,
      systemNavigationBarIconBrightness: light ? Brightness.dark : Brightness.light,
    ));
  }

  void _onState() {
    final l = IptvApp.wantsLight(widget.state), p = IptvApp.wantsPaper(widget.state);
    if ((l || p) != _light || p != _paper) setState(() => _apply(l, p));
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      state: widget.state,
      child: Shortcuts(
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.select): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.gameButtonA): ActivateIntent(),
        },
        child: MaterialApp(
          key: ValueKey('$_light-$_paper'),
          title: kAppTitle,
          debugShowCheckedModeBanner: false,
          theme: _theme,
          themeAnimationDuration: Duration.zero,
          scaffoldMessengerKey: messengerKey,
          builder: (context, child) {
            final ui = UiScale(child: child ?? const SizedBox());
            return isDesktop ? PlaylistDrop(state: widget.state, child: ui) : ui;
          },
          home: const RootGate(),
        ),
      ),
    );
  }
}

class RootGate extends StatelessWidget {
  const RootGate({super.key});
  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return s.profile == null ? const ProfilesScreen() : const Shell();
  }
}

/// Taille de l'interface : réduite automatiquement sur TV (sinon tout paraît énorme sur un grand écran).
class UiScale extends StatelessWidget {
  final Widget child;
  const UiScale({super.key, required this.child});
  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final v = '${s.pset['ui_scale'] ?? 'auto'}';
    final f = v == 'auto' ? autoUiScale(context) : (int.tryParse(v) ?? 100) / 100;
    if ((f - 1).abs() < .01) return child;
    final mq = MediaQuery.of(context);
    final size = mq.size / f;
    return MediaQuery(
      data: mq.copyWith(
        size: size,
        devicePixelRatio: mq.devicePixelRatio * f,
        padding: mq.padding / f,
        viewPadding: mq.viewPadding / f,
        viewInsets: mq.viewInsets / f,
      ),
      child: FittedBox(
        fit: BoxFit.fill,
        alignment: Alignment.topLeft,
        child: SizedBox(width: size.width, height: size.height, child: child),
      ),
    );
  }
}

/// Ordinateur : une liste M3U glissée sur la fenêtre est ajoutée aux sources.
class PlaylistDrop extends StatefulWidget {
  final AppState state;
  final Widget child;
  const PlaylistDrop({super.key, required this.state, required this.child});
  @override
  State<PlaylistDrop> createState() => _PlaylistDropState();
}

class _PlaylistDropState extends State<PlaylistDrop> {
  bool _over = false;

  @override
  Widget build(BuildContext context) {
    return DropTarget(
      onDragEntered: (_) => setState(() => _over = true),
      onDragExited: (_) => setState(() => _over = false),
      onDragDone: (d) {
        setState(() => _over = false);
        final paths = [for (final f in d.files) f.path];
        final ok = paths.where(playlistFileRe.hasMatch).toList();
        if (ok.isEmpty) {
          _say('Déposez un fichier de liste .m3u, .m3u8 ou .txt');
          return;
        }
        unawaited(importPlaylistFiles(widget.state, ok));
      },
      child: Stack(fit: StackFit.expand, children: [
        widget.child,
        if (_over)
          IgnorePointer(
            child: Container(
              color: const Color(0xCC0B183E),
              alignment: Alignment.center,
              child: const Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.playlist_add, size: 72, color: Colors.white),
                SizedBox(height: 12),
                Text('Déposez la liste M3U pour l’ajouter',
                    style: TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800)),
              ]),
            ),
          ),
      ]),
    );
  }
}
