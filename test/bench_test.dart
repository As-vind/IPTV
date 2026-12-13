@Tags(['bench'])
library;

// Mesures de performance (CPU / mémoire) sur une grosse liste simulée : 100 000 éléments.
// Chaque mesure affiche « BENCH <nom> <ms> ms » ; la mémoire « BENCH rss_<nom> <Mo> Mo ».
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/core/channels.dart';
import 'package:iptv_player/core/m3u.dart';
import 'package:iptv_player/core/models.dart';
import 'package:iptv_player/core/net.dart';
import 'package:iptv_player/core/store.dart';
import 'package:iptv_player/core/text.dart';

const nMovies = 60000, nSeries = 10000, nLive = 30000;
final rnd = Random(42);
const words = ['the', 'last', 'night', 'dune', 'house', 'war', 'love', 'dark', 'city', 'king', 'blue', 'river', 'ghost', 'star'];
String title() => List.generate(2 + rnd.nextInt(3), (_) => words[rnd.nextInt(words.length)]).join(' ');

String bigM3u() {
  final b = StringBuffer('#EXTM3U\n');
  for (var i = 0; i < nLive; i++) {
    b.writeln('#EXTINF:-1 tvg-id="c$i.fr" tvg-logo="http://img/l$i.png" group-title="FR| Chaînes ${i % 40}",FR: Chaîne $i ${['HD', 'FHD', 'SD', '4K'][i % 4]}');
    b.writeln('http://srv:8080/live/u/p/$i.ts');
  }
  for (var i = 0; i < nMovies; i++) {
    b.writeln('#EXTINF:-1 tvg-logo="http://img/m$i.jpg" group-title="VOD | Films ${i % 60}",${title()} (${1980 + i % 46})');
    b.writeln('http://srv:8080/movie/u/p/$i.mkv');
  }
  for (var i = 0; i < nSeries; i++) {
    b.writeln('#EXTINF:-1 tvg-logo="http://img/s$i.jpg" group-title="Séries ${i % 30}",${title()} S01 E0${i % 9 + 1}');
    b.writeln('http://srv:8080/series/u/p/$i.mkv');
  }
  return b.toString();
}

List<int> bigXtreamJson() {
  final l = [
    for (var i = 0; i < nMovies; i++)
      {
        'num': i, 'name': '${title()} (${1980 + i % 46})', 'stream_type': 'movie', 'stream_id': i,
        'stream_icon': 'http://img/m$i.jpg', 'rating': '${(i % 90) / 10}', 'added': '${1600000000 + i}',
        'category_id': '${i % 60}', 'container_extension': 'mkv', 'custom_sid': '', 'direct_source': '',
      }
  ];
  return utf8.encode(jsonEncode(l));
}

double rssMb() => ProcessInfo.currentRss / 1048576;

Future<double> bench(String name, dynamic Function() f, {int runs = 3}) async {
  final ts = <int>[];
  for (var r = 0; r < runs; r++) {
    final sw = Stopwatch()..start();
    final v = f();
    if (v is Future) await v;
    ts.add(sw.elapsedMilliseconds);
  }
  ts.sort();
  final med = ts[ts.length ~/ 2].toDouble();
  // ignore: avoid_print
  print('BENCH $name ${med.toStringAsFixed(0)} ms');
  return med;
}

void main() {
  test('mesures de performance', () async {
    final rss0 = rssMb();
    late String text;
    await bench('gen_m3u_text', () => text = bigM3u(), runs: 1);
    late List<Item> its;
    await bench('parse_m3u_100k', () => its = parseM3u(text));
    // ignore: avoid_print
    print('BENCH items_parsed ${its.length}');
    expect(its.length, greaterThan(90000));
    // ignore: avoid_print
    print('BENCH rss_after_parse ${(rssMb() - rss0).toStringAsFixed(0)} Mo');

    final bytes = bigXtreamJson();
    await bench('xtream_json_stream_60k', () {
      final out = <Item>[];
      final sc = JsonObjectScanner((m) => out.add(Item.make('${m['name']}', 'http://srv/movie/u/p/${m['stream_id']}.mkv',
          logo: '${m['stream_icon']}', group: 'G${m['category_id']}', kind: 'movie', streamId: '${m['stream_id']}',
          rating: '${m['rating']}', added: '${m['added']}')));
      for (var i = 0; i < bytes.length; i += 65536) {
        sc.add(bytes.sublist(i, min(i + 65536, bytes.length)));
      }
      sc.close();
      expect(out.length, greaterThan(nMovies - 10));
    });

    late Prepared prep;
    await bench('prepare_library_dedupe', () => prep = prepareLibrary((its, false, <String>{}, true)));
    // ignore: avoid_print
    print('BENCH rss_after_prepare ${(rssMb() - rss0).toStringAsFixed(0)} Mo');
    await bench('prepare_library_kids', () => prepareLibrary((its, true, <String>{}, false)));
    await bench('fingerprint', () => libFingerprint(its));
    await bench('recent_movies', () => recentOf(prep.byKind['movie']!, 200));
    await bench('group_variants_live', () => groupVariants(its.where((i) => i.kind == 'live').toList()));

    final dir = await Directory.systemTemp.createTemp('bench');
    final path = '${dir.path}/cache.json';
    await bench('cache_save_100k', () => saveCacheFile(path, 'info', its));
    // ignore: avoid_print
    print('BENCH cache_file_size ${(File(path).lengthSync() / 1048576).toStringAsFixed(1)} Mo');
    await bench('cache_load_100k', () {
      final (l, _) = loadCacheFile(path);
      expect(l.length, greaterThan(90000));
    });

    final pool = prep.byKind['movie']!;
    await bench('search_x50', () {
      for (var k = 0; k < 50; k++) {
        final terms = norm('dark ${words[k % words.length]}').split(' ');
        pool.where((i) => terms.every(i.q.contains)).take(80).toList();
      }
    });
    // ignore: avoid_print
    print('BENCH rss_peak ${(ProcessInfo.maxRss / 1048576).toStringAsFixed(0)} Mo');
    await dir.delete(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 10)));
}
