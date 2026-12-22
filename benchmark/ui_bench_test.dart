// Temps de réponse de l'interface, en temps réel : touche de la télécommande et changement d'interface.
// N=60000 STYLES=classic,mosaic flutter test benchmark/ui_bench_test.dart   (mode test, sans carte graphique : sert à comparer)
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/core/store.dart';
import 'package:iptv_player/main.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/fonts.dart';

void main() {
  final n = int.parse(Platform.environment['N'] ?? '60000');
  final styles = (Platform.environment['STYLES'] ?? 'classic,mosaic,immersive,magazine').split(',');
  late Directory dir;
  late AppState s;
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadFonts();
    dir = await Directory.systemTemp.createTemp('uib');
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (c) async => dir.path);
    s = AppState();
    await s.init();
    s.sys.isTv = true;
    final b = StringBuffer('#EXTM3U\n');
    for (var i = 0; i < n; i++) {
      final kind = i % 10 < 2 ? 'live' : (i % 10 < 7 ? 'movie' : 'series');
      b.writeln('#EXTINF:-1 tvg-logo="" group-title="${kind.toUpperCase()} G${i % 97}",$kind titre $i${kind == 'series' ? ' S01 E01' : ' (2024)'}');
      b.writeln('http://x/$kind/$i.${kind == 'live' ? 'ts' : 'mkv'}');
    }
    final f = File('${dir.path}/l.m3u')..writeAsStringSync('$b');
    s.addSource({'id': 'a', 'type': 'm3u', 'name': 'T', 'url': f.path});
    for (var i = 0; i < 1500 && (s.items.isEmpty || s.loading); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  });
  tearDownAll(() async {
    s.dispose();
    await dir.delete(recursive: true);
  });

  testWidgets('mesures', (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 2;
    s.setSetting('ui_style', styles.last);
    await t.pumpWidget(IptvApp(state: s));
    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
    }

    await settle();
    for (final round in [1, 2]) {
      for (final st in styles) {
        final w = Stopwatch()..start();
        s.setSetting('ui_style', st);
        await t.pump();
        final change = w.elapsedMicroseconds;
        await settle();
        final keys = <int>[];
        for (final k in [for (var r = 0; r < 6; r++) ...[LogicalKeyboardKey.arrowDown, LogicalKeyboardKey.arrowRight, LogicalKeyboardKey.arrowRight]]) {
          w.reset();
          await t.sendKeyEvent(k);
          await t.pump();
          keys.add(w.elapsedMicroseconds);
          await settle();
        }
        keys.sort();
        // ignore: avoid_print
        print('$round $st : changement ${(change / 1000).toStringAsFixed(0)} ms, touche médiane '
            '${(keys[keys.length ~/ 2] / 1000).toStringAsFixed(1)} ms, pire ${(keys.last / 1000).toStringAsFixed(1)} ms');
      }
    }
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 200));
  });
}
