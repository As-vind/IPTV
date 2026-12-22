import 'dart:async';
import 'dart:io';

import 'dart:ui' show PlatformDispatcher;

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'core/desktop.dart';
import 'core/net.dart';
import 'core/store.dart';
import 'core/wallpaper.dart';
import 'ui/exo.dart';
import 'ui/focus_scroll.dart';
import 'ui/layout.dart';
import 'ui/profiles.dart';
import 'ui/scope.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';
import 'ui/update_card.dart';
import 'ui/wallpaper.dart';
import 'ui/widgets.dart';

/// Messages courts affichés hors de tout écran (listes déposées ou ouvertes avec l'application).
final messengerKey = GlobalKey<ScaffoldMessengerState>();

void _say(String msg) => messengerKey.currentState
  ?..hideCurrentSnackBar()
  ..showSnackBar(noticeBar(messengerKey.currentContext!, msg, seconds: 4));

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
  // nouvelle version publiée sur GitHub : proposée au démarrage (au plus deux fois par jour)
  unawaited(state.updater.autoCheck().then((ok) {
    if (!ok) return;
    final m = messengerKey.currentState;
    if (m == null) return;
    m.showSnackBar(noticeBar(m.context, 'Nouvelle version ${state.updater.latest!.version} disponible', seconds: 12,
        action: SnackBarAction(label: 'Installer', onPressed: () => unawaited(installUpdate(state, _say)))));
  }));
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

  /// « Magazine » (papier) et « Galerie » (mur peint) ont leur propre palette ; les autres suivent le thème choisi.
  static String ownLook(AppState s) => switch ('${s.pset['ui_style'] ?? 'classic'}') {
        'magazine' => 'paper',
        'gallery' => 'gallery',
        _ => '',
      };

  @override
  State<IptvApp> createState() => _IptvAppState();
}

/// L'application n'est reconstruite que si le thème change vraiment (et non à chaque mise à jour de l'état :
/// sinon tout l'écran se redessine sans arrêt et la navigation à la télécommande devient lourde).
class _IptvAppState extends State<IptvApp> {
  final _traversal = SmoothTraversalPolicy();
  late bool _light;
  late String _look;
  double? _veil;
  String _wall = '';
  late ThemeData _theme;

  String _wallKey() => '${widget.state.wallpaper}|${widget.state.cfg['wallpaper_file'] ?? ''}';

  /// Opacité du voile des pages quand un fond d'écran est choisi (null = pas de fond d'écran).
  double? _wantsVeil() {
    final s = widget.state;
    if (s.wallpaper == 'none') return null;
    return (((s.pset['wallpaper_dim'] as num?) ?? 55) / 100).clamp(0.0, 0.9).toDouble();
  }

  @override
  void initState() {
    super.initState();
    _apply(IptvApp.wantsLight(widget.state), IptvApp.ownLook(widget.state));
    widget.state.addListener(_onState);
  }

  @override
  void dispose() {
    widget.state.removeListener(_onState);
    super.dispose();
  }

  void _apply(bool light, String look) {
    _look = look;
    light = _light = look == 'paper' || (light && look.isEmpty);
    _veil = _wantsVeil();
    _wall = _wallKey();
    _theme = buildTheme(light: light, paper: look == 'paper', gallery: look == 'gallery', veil: _veil); // active aussi la palette (setPalette)
    SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: light ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: kBar,
      systemNavigationBarIconBrightness: light ? Brightness.dark : Brightness.light,
    ));
  }

  void _onState() {
    final l = IptvApp.wantsLight(widget.state), p = IptvApp.ownLook(widget.state);
    if ((p == 'paper' || (l && p.isEmpty)) != _light || p != _look || _wantsVeil() != _veil) {
      setState(() => _apply(l, p));
    } else if (_wallKey() != _wall) {
      setState(() => _wall = _wallKey()); // autre fond, ou image personnelle remplacée
    }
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
          key: ValueKey('$_light-$_look'),
          title: kAppTitle,
          debugShowCheckedModeBanner: false,
          theme: _theme,
          themeAnimationDuration: Duration.zero,
          scaffoldMessengerKey: messengerKey,
          scrollBehavior: const _AppScroll(),
          builder: (context, child) {
            Widget ui = UiScale(
              child: RemoteKeys(
                child: FocusKeeper(
                  changes: widget.state,
                  child: FocusTraversalGroup(policy: _traversal, child: child ?? const SizedBox()),
                ),
              ),
            );
            if (_veil != null) {
              ui = Stack(fit: StackFit.expand, children: [
                ColoredBox(color: kLight ? Colors.white : Colors.black),
                WallpaperLayer(state: widget.state),
                ui,
              ]);
            }
            return isDesktop ? PlaylistDrop(state: widget.state, child: ui) : FlipUi(child: ui);
          },
          home: const RootGate(),
        ),
      ),
    );
  }
}

/// Les rangées d'affiches se font aussi glisser à la souris (ordinateur).
class _AppScroll extends MaterialScrollBehavior {
  const _AppScroll();
  @override
  Set<PointerDeviceKind> get dragDevices => {...super.dragDevices, PointerDeviceKind.mouse};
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
        final img = paths.where(wallpaperFileRe.hasMatch).toList();
        if (img.isNotEmpty) {
          // une image glissée devient le fond d'écran, choisie aussitôt
          unawaited(() async {
            try {
              await widget.state.setCustomWallpaper(await File(img.first).readAsBytes(), img.first);
              _say("Fond d'écran appliqué ✓ (Paramètres → Affichage pour en changer)");
            } catch (e) {
              _say('Image impossible à utiliser : $e');
            }
          }());
        }
        final ok = paths.where(playlistFileRe.hasMatch).toList();
        if (ok.isEmpty) {
          if (img.isEmpty) _say('Déposez une liste .m3u / .m3u8 / .txt, ou une image pour le fond d’écran');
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
                Text('Déposez une liste M3U, ou une image pour le fond d’écran',
                    style: TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800)),
              ]),
            ),
          ),
      ]),
    );
  }
}
