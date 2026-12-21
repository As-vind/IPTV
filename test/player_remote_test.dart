// Lecteur vidéo à la télécommande (ExoPlayer simulé) : ← recule, → avance, OK met en pause, y compris pendant
// le chargement ; choix de reprendre où l'on en était.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/core/models.dart';
import 'package:iptv_player/core/store.dart';
import 'package:iptv_player/ui/exo.dart';
import 'package:iptv_player/ui/nav.dart';
import 'package:iptv_player/ui/player.dart';
import 'package:iptv_player/ui/scope.dart';
import 'package:iptv_player/ui/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fonts.dart';

const _codec = StandardMethodCodec();
final _film = PlayItem(name: 'Mon film', url: 'http://x/movie/1.mkv', kind: 'movie');
const _hour = Duration(hours: 1);

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;
  late AppState s;
  final calls = <MethodCall>[];
  int? view;

  setUpAll(() async {
    await loadFonts();
    final dir = await Directory.systemTemp.createTemp('iptv_player_test');
    SharedPreferences.setMockInitialValues({});
    messenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (c) async => dir.path);
    s = AppState();
    await s.init();
  });

  setUp(() {
    calls.clear();
    s.progress.clear();
    debugForceExo = true;
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (c) async {
      if (c.method == 'create') {
        view = (c.arguments as Map)['id'] as int;
        messenger.setMockMethodCallHandler(MethodChannel('asvind/exo_$view'), (c) async {
          calls.add(c);
          return null;
        });
      }
      return null;
    });
  });
  tearDown(() => debugForceExo = false);

  List<int> seeks() => [for (final c in calls) if (c.method == 'seek') (c.arguments as Map)['ms'] as int];

  Future<void> state(WidgetTester t, {Duration pos = Duration.zero, Duration? dur, bool want = true, bool buffering = false}) async {
    await messenger.handlePlatformMessage(
        'asvind/exo_$view',
        _codec.encodeMethodCall(MethodCall('state', {
          'pos': pos.inMilliseconds, 'dur': dur?.inMilliseconds ?? -1, 'buf': pos.inMilliseconds,
          'playing': want && !buffering, 'want': want, 'buffering': buffering, 'ended': false,
        })),
        null);
    await t.pump();
  }

  Future<void> start(WidgetTester t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(AppScope(
      state: s,
      child: MaterialApp(
        theme: buildTheme(),
        builder: (_, child) => FlipUi(child: child!),
        home: Builder(builder: (c) => TextButton(autofocus: true, onPressed: () => playItems(c, [_film], 0), child: const Text('ouvrir'))),
      ),
    ));
    await t.tap(find.text('ouvrir'));
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 12));
  }

  Future<void> press(WidgetTester t, LogicalKeyboardKey k, [int n = 1]) async {
    for (var i = 0; i < n; i++) {
      await t.sendKeyEvent(k);
      await t.pump(const Duration(milliseconds: 60));
    }
  }

  testWidgets('panneau affiché : → avance, ← recule, OK met en pause', (t) async {
    await start(t);
    await state(t, pos: const Duration(minutes: 10), dur: _hour);
    expect(find.byIcon(Icons.pause), findsOneWidget);
    await press(t, LogicalKeyboardKey.arrowRight);
    await t.pump(const Duration(milliseconds: 400));
    expect(seeks(), [610000]);
    await state(t, pos: const Duration(milliseconds: 610000), dur: _hour);
    await press(t, LogicalKeyboardKey.arrowLeft, 3);
    await t.pump(const Duration(milliseconds: 400));
    expect(seeks(), [610000, 580000]);
    await press(t, LogicalKeyboardKey.select);
    expect(calls.last.method, 'pause');
    expect(find.byIcon(Icons.play_arrow), findsOneWidget);
    await press(t, LogicalKeyboardKey.mediaPlay);
    expect(calls.last.method, 'play');
    await close(t);
  });

  testWidgets('panneau caché : les touches Avance / Retour / Pause agissent dès le premier appui', (t) async {
    await start(t);
    await state(t, pos: const Duration(minutes: 10), dur: _hour);
    await t.pump(const Duration(seconds: 7));
    await press(t, LogicalKeyboardKey.mediaFastForward);
    await t.pump(const Duration(milliseconds: 400));
    expect(seeks(), [630000]);
    await press(t, LogicalKeyboardKey.mediaPlayPause);
    expect(calls.last.method, 'pause');
    await close(t);
  });

  testWidgets('avance demandée avant la fin du chargement : gardée, puis envoyée dès que la durée est connue', (t) async {
    await start(t);
    await state(t, buffering: true);
    await press(t, LogicalKeyboardKey.arrowRight, 6);
    await t.pump(const Duration(milliseconds: 500));
    expect(seeks(), isEmpty);
    expect(find.text('01:00'), findsOneWidget); // la barre montre déjà l'arrivée
    await state(t, dur: _hour, buffering: true);
    expect(seeks(), [60000]);
    // toujours en chargement : un nouvel appui part de l'arrivée prévue, pas du début
    await t.pump(const Duration(seconds: 2));
    await press(t, LogicalKeyboardKey.arrowRight);
    await t.pump(const Duration(milliseconds: 500));
    expect(seeks(), [60000, 70000]);
    await close(t);
  });

  testWidgets('pause pendant le chargement', (t) async {
    await start(t);
    await state(t, buffering: true);
    expect(find.byIcon(Icons.pause), findsOneWidget);
    await press(t, LogicalKeyboardKey.select);
    expect(calls.last.method, 'pause');
    expect(find.byIcon(Icons.play_arrow), findsOneWidget);
    await close(t);
  });

  testWidgets('haut et bas mènent aux boutons, et on en revient', (t) async {
    await start(t);
    await state(t, pos: const Duration(minutes: 10), dur: _hour);
    String? tip() => primaryFocus?.context?.findAncestorWidgetOfExactType<IconButton>()?.tooltip;
    await press(t, LogicalKeyboardKey.arrowDown);
    expect(tip(), 'Audio');
    await press(t, LogicalKeyboardKey.arrowRight);
    expect(tip(), 'Sous-titres');
    await press(t, LogicalKeyboardKey.arrowUp);
    await press(t, LogicalKeyboardKey.arrowRight);
    await t.pump(const Duration(milliseconds: 400));
    expect(seeks(), [610000]);
    await press(t, LogicalKeyboardKey.arrowUp);
    await press(t, LogicalKeyboardKey.arrowRight);
    expect(tip(), 'Avancer de 10 s');
    await close(t);
  });

  testWidgets('menus retournés : les flèches suivent ce que l’on voit', (t) async {
    s.setSetting('player_flip', true);
    await start(t);
    await state(t, pos: const Duration(minutes: 10), dur: _hour);
    expect(flipUi.value, true);
    final left = t.getCenter(find.byIcon(Icons.fast_rewind)), right = t.getCenter(find.byIcon(Icons.fast_forward));
    expect(left.dx, greaterThan(right.dx));
    await press(t, LogicalKeyboardKey.arrowUp);
    await press(t, LogicalKeyboardKey.arrowRight);
    expect(primaryFocus?.context?.findAncestorWidgetOfExactType<IconButton>()?.tooltip, 'Avancer de 10 s');
    await close(t);
    expect(flipUi.value, false);
    s.setSetting('player_flip', false);
    await t.pump(const Duration(seconds: 3)); // enregistrement des réglages
  });

  for (final again in [true, false]) {
    testWidgets('film commencé : ${again ? 'reprendre' : 'depuis le début'}', (t) async {
      s.saveProgress(_film, 1500000, 3600000);
      await start(t);
      expect(find.text('Reprendre à 25:00'), findsOneWidget);
      if (!again) await press(t, LogicalKeyboardKey.arrowDown);
      await press(t, LogicalKeyboardKey.select);
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      final open = calls.firstWhere((c) => c.method == 'open');
      expect((open.arguments as Map)['start'], again ? 1500000 : 0);
      await close(t);
    });
  }
}
