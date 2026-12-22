// Relance de l'application avec une grosse liste déjà enregistrée : temps avant le premier contenu,
// avant la bibliothèque complète, et plus long blocage de l'écran.
// Lancer : flutter test benchmark/startup_bench_test.dart   (N=… éléments, 150000 par défaut)
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/core/store.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _list(int n) {
  final r = Random(7);
  final b = StringBuffer('#EXTM3U\n');
  const cats = ['ACTION', 'COMÉDIE', 'DRAME', 'HORREUR', 'NETFLIX', 'ANIMATION', 'SCIENCE FICTION', 'DOCUMENTAIRE'];
  const c = ['FR', 'EN', 'AR', 'ES', 'DE', 'IT'];
  for (var i = 0; i < n * .3; i++) {
    b.writeln('#EXTINF:-1 tvg-id="c$i" tvg-logo="http://img.example/live/$i.png" group-title="${c[r.nextInt(6)]} | ${cats[r.nextInt(8)]} ${i % 40}",'
        '${c[r.nextInt(6)]}: Chaîne ${i ~/ 4} ${['HD', 'FHD', '4K', 'SD'][i % 4]}\nhttp://srv.example:8080/live/user/pass/$i.ts');
  }
  for (var i = 0; i < n * .7; i++) {
    b.writeln('#EXTINF:-1 tvg-logo="https://image.tmdb.org/t/p/w600_and_h900_bestv2/affiche$i.jpg" group-title="${c[r.nextInt(6)]}| ${cats[r.nextInt(8)]} ${i % 25}",'
        '${c[r.nextInt(6)]} - Le film numéro $i (${1980 + r.nextInt(46)})\nhttp://srv.example:8080/movie/user/pass/$i.mkv');
  }
  return b.toString();
}

void main() {
  test('relance', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final n = int.parse(Platform.environment['N'] ?? '150000');
    // DIR + STEP=prepare puis STEP=relance : deux processus séparés, pour une mesure de mémoire juste
    final step = Platform.environment['STEP'] ?? '';
    final keep = Platform.environment['DIR'];
    final dir = keep == null ? await Directory.systemTemp.createTemp('bench') : await Directory(keep).create(recursive: true);
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (c) async => dir.path);
    final f = File('${dir.path}/l.m3u');
    final prefs = File('${dir.path}/prefs.json');
    if (step == 'relance') {
      SharedPreferences.setMockInitialValues({'config': prefs.readAsStringSync()});
    } else {
    f.writeAsStringSync(_list(n));
    final a = AppState();
    await a.init();
    a.addSource({'id': 'a', 'type': 'm3u', 'name': 'T', 'url': f.path});
    while (a.items.isEmpty || a.loading) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    // une visite normale : les pages ont été ouvertes
    a.recent('movie', 40);
    a.categories('movie', limit: 80, special: true);
    a.save(now: true);
    await Future<void>.delayed(const Duration(seconds: 3));
    a.dispose();
    prefs.writeAsStringSync((await SharedPreferences.getInstance()).getString('config')!);
    if (step == 'prepare') return;
    }

    final rssStart = ProcessInfo.currentRss;
    var rssEnd = 0;
    final first = <int>[], full = <int>[], block = <int>[], init = <int>[];
    for (var run = 0; run < int.parse(Platform.environment['RUNS'] ?? '5'); run++) {
      final sw = Stopwatch()..start();
      var last = 0, worst = 0;
      final tick = Timer.periodic(const Duration(milliseconds: 4), (_) {
        worst = max(worst, sw.elapsedMilliseconds - last);
        last = sw.elapsedMilliseconds;
      });
      final s = AppState();
      await s.init();
      init.add(sw.elapsedMilliseconds);
      while (s.recent('movie', 40).isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      first.add(sw.elapsedMilliseconds);
      while (s.items.length < n ~/ 2 || s.loading) {
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      full.add(sw.elapsedMilliseconds);
      s.recent('movie', 40);
      s.categories('movie', limit: 80, special: true);
      s.topRated('movie');
      s.trendingChannels(24);
      block.add(max(worst, sw.elapsedMilliseconds - last));
      rssEnd = ProcessInfo.currentRss;
      tick.cancel();
      s.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    int med(List<int> l) => (l..sort())[l.length ~/ 2];
    final out = {
      'elements': n, 'init_ms': med(init), 'premier_contenu_ms': med(first), 'bibliotheque_complete_ms': med(full),
      'plus_long_blocage_ms': med(block), 'rss_max_mo': ProcessInfo.maxRss >> 20, 'rss_fin_mo': rssEnd >> 20, 'rss_debut_mo': rssStart >> 20,
      'cache_mo': [for (final e in Directory('${dir.path}/cache').listSync()) (e as File).lengthSync()].fold(0, (a, b) => a + b) >> 20,
    };
    // ignore: avoid_print
    print('BENCH ${jsonEncode(out)}');
    if (keep == null) await dir.delete(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 5)));
}
