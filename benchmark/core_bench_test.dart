// Mesures de performance des traitements lourds (hors interface) sur des listes synthétiques réalistes.
// Lancer : flutter test benchmark/ -r expanded
// Les résultats (médiane de plusieurs passages, mémoire résidente) sont écrits dans build/bench.json.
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

const _countries = ['FR', 'BE', 'UK', 'DE', 'IT', 'ES', 'AR', 'US', 'PT', 'NL'];
const _quals = ['', ' HD', ' FHD', ' 4K', ' SD', ' HEVC'];
const _cats = ['GÉNÉRALISTES', 'SPORTS', 'INFO', 'CINÉMA', 'JEUNESSE', 'DOCUMENTAIRES', 'MUSIQUE'];

String _playlist({int live = 40000, int movies = 25000, int episodes = 15000}) {
  final r = Random(42);
  final b = StringBuffer('#EXTM3U url-tvg="http://epg.example/guide.xml"\n');
  for (var i = 0; i < live; i++) {
    final c = _countries[r.nextInt(_countries.length)];
    final g = '$c | ${_cats[r.nextInt(_cats.length)]}';
    final name = '$c: Chaîne ${i ~/ 4}${_quals[r.nextInt(_quals.length)]}';
    b.writeln(
        '#EXTINF:-1 tvg-id="ch${i ~/ 4}.${c.toLowerCase()}" tvg-name="$name" tvg-logo="http://img.example/$i.png" group-title="$g",$name');
    b.writeln('http://srv.example:8080/live/user/pass/$i.ts');
  }
  for (var i = 0; i < movies; i++) {
    final y = 1970 + r.nextInt(55);
    b.writeln(
        '#EXTINF:-1 tvg-logo="http://img.example/m$i.jpg" group-title="VOD| ${_cats[r.nextInt(_cats.length)]}",FR - Le Film numéro $i ($y) [${_quals[r.nextInt(_quals.length)].trim()}]');
    b.writeln('http://srv.example:8080/movie/user/pass/$i.mkv');
  }
  for (var i = 0; i < episodes; i++) {
    b.writeln('#EXTINF:-1 group-title="SÉRIES FR",Série ${i ~/ 30} S0${1 + (i ~/ 10) % 3} E${(i % 10) + 1} Titre');
    b.writeln('http://srv.example:8080/series/user/pass/$i.mkv');
  }
  return b.toString();
}

String _xmltv({int channels = 400, int progs = 60}) {
  final b = StringBuffer('<?xml version="1.0" encoding="UTF-8"?>\n<tv>\n');
  final t0 = DateTime.now().toUtc().subtract(const Duration(hours: 2));
  String ts(DateTime d) => '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}'
      '${d.hour.toString().padLeft(2, '0')}${d.minute.toString().padLeft(2, '0')}00 +0000';
  for (var c = 0; c < channels; c++) {
    b.writeln('<channel id="ch$c.fr"><display-name>Chaîne $c HD</display-name></channel>');
  }
  for (var c = 0; c < channels; c++) {
    for (var p = 0; p < progs; p++) {
      final st = t0.add(Duration(minutes: 30 * p));
      b.writeln('<programme start="${ts(st)}" stop="${ts(st.add(const Duration(minutes: 30)))}" channel="ch$c.fr">'
          '<title lang="fr">Émission &amp; $p</title><desc lang="fr"><![CDATA[Description du programme $p de la chaîne $c.]]></desc></programme>');
    }
  }
  b.writeln('</tv>');
  return b.toString();
}

/// Médiane de [runs] passages (après un passage de chauffe), en millisecondes.
double _time(void Function() f, {int runs = 5}) {
  f();
  final t = <int>[];
  for (var i = 0; i < runs; i++) {
    final sw = Stopwatch()..start();
    f();
    t.add(sw.elapsedMicroseconds);
  }
  t.sort();
  return t[t.length ~/ 2] / 1000.0;
}

void main() {
  test('mesures', () {
    final res = <String, dynamic>{};
    final text = _playlist();
    final rss0 = ProcessInfo.currentRss;

    late List<Item> items;
    res['parseM3u_80k_ms'] = _time(() => items = parseM3u(text), runs: 3);
    res['items'] = items.length;
    res['prepareLibrary_ms'] = _time(() => prepareLibrary((items, false, <String>{}, true)), runs: 3);
    res['prepareLibrary_kids_ms'] = _time(() => prepareLibrary((items, true, <String>{}, true)), runs: 3);
    final prep = prepareLibrary((items, false, <String>{}, true));
    res['grouped_items'] = prep.items.length;

    final urls = [for (final i in items.take(20000)) i.url];
    res['fnv_20k_ms'] = _time(() {
      for (final u in urls) {
        fnv(u);
      }
    });
    final titles = [for (final i in items.take(20000)) i.name];
    res['cleanTitle_titleKey_20k_ms'] = _time(() {
      for (final t in titles) {
        titleKey(cleanTitle(t).$1);
      }
    });
    res['libFingerprint_ms'] = _time(() => libFingerprint(items));

    final js = utf8.encode(jsonEncode([for (final i in items.take(30000)) i.toJson()]));
    res['jsonScanner_30k_ms'] = _time(() {
      var n = 0;
      final sc = JsonObjectScanner((_) => n++);
      for (var o = 0; o < js.length; o += 65536) {
        sc.add(js.sublist(o, min(o + 65536, js.length)));
      }
      sc.close();
    }, runs: 3);

    final xml = utf8.encode(_xmltv());
    late Map<String, dynamic> g;
    res['parseXmltv_24k_ms'] = _time(() => g = parseXmltv(xml), runs: 3);
    final live = prep.byKind['live']!.take(2000).toList();
    res['guideEpg_2k_ms'] = _time(() {
      for (final it in live) {
        guideEpg(g, it);
      }
    });

    final stats = StreamStats({});
    for (final i in items.take(5000)) {
      stats.ok(i.url);
    }
    final grouped = prep.byKind['live']!.where((i) => i.variants.length > 1).take(5000).toList();
    res['pickVariant_5k_ms'] = _time(() {
      for (final it in grouped) {
        pickVariant(it.variants, stats: stats);
      }
    });
    res['rss_delta_mb'] = ((ProcessInfo.currentRss - rss0) / 1048576).round();
    res['max_rss_mb'] = (ProcessInfo.maxRss / 1048576).round();

    final out = const JsonEncoder.withIndent('  ').convert(res);
    // ignore: avoid_print
    print(out);
    Directory('build').createSync(recursive: true);
    File(Platform.environment['BENCH_OUT'] ?? 'build/bench.json').writeAsStringSync(out);
  }, timeout: const Timeout(Duration(minutes: 10)));
}
