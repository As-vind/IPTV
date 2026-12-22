// Fonctions sans interface encore peu couvertes : formats, réglages, choix du flux, stabilité, guide TV,
// cache, modèles, sécurité de l'administration web.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/core/admin.dart';
import 'package:iptv_player/core/channels.dart';
import 'package:iptv_player/core/downloads.dart';
import 'package:iptv_player/core/imgcache.dart';
import 'package:iptv_player/core/meta.dart';
import 'package:iptv_player/core/models.dart';
import 'package:iptv_player/core/store.dart';
import 'package:iptv_player/core/text.dart';

void main() {
  test('formats : durées, dates, initiales, tailles', () {
    expect(fmtMs(-5), '00:00');
    expect(fmtMs(65000), '01:05');
    expect(fmtMs(3723000), '1:02:03');
    expect(fmtRuntime(45), '45 min');
    expect(fmtRuntime('125'), '2 h 05');
    expect(fmtRuntime(null), '');
    expect(fmtDate('2024-03-09T10:00'), '09/03/2024');
    expect(fmtDate('2024'), '2024');
    expect(fmtDate(null), '');
    expect(fmtDate('abcdefghijk'), 'abcdefghijk');
    expect(fmtHm(DateTime(2024, 1, 1, 7, 5)), '07:05');
    expect(initials('Canal Plus'), 'CP');
    expect(initials('arte'), 'ART');
    expect(initials(''), 'TV');
    expect(clampD(5, 0, 1), 1);
    expect(clampD(-5, 0, 1), 0);
    expect(fmtSize(512 * 1024), '512 Ko');
    expect(fmtSize(3 * 1024 * 1024), '3 Mo');
    expect(fmtSize(1.5 * (1 << 30)), '1,50 Go');
    expect(fmtSecs(-3), '0:00');
    expect(fmtSecs(75), '1:15');
    expect(fmtSecs(3720), '1 h 02');
    expect(safeFileName('a/b:c*?"<>|.'), 'a b c');
    expect(safeFileName('...'), 'video');
    expect(safeFileName('x' * 200).length, 120);
    expect(hires('https://image.tmdb.org/t/p/w300/a.jpg'), 'https://image.tmdb.org/t/p/w1280/a.jpg');
    expect(hires('https://autre/a.jpg'), 'https://autre/a.jpg');
    expect(hires(''), '');
  });

  test('catégories lisibles et titres propres', () {
    expect(prettyGroup('VOD| ACTION'), 'Action');
    expect(prettyGroup('FR| GÉNÉRALISTES'), 'Généralistes');
    expect(prettyGroup(null), '');
    expect(cleanTitle('FR - Inception (2010) [4K]'), ('Inception', '2010'));
    expect(cleanTitle('Dune - 2021'), ('Dune', '2021'));
    expect(cleanTitle(null).$1, '');
    expect(stripLeadTags('|FR| TF1'), 'TF1');
    expect(stripLeadTags('XYZ: TF1'), 'XYZ: TF1');
  });

  test('réglages : validation des valeurs reçues', () {
    expect(coerceSetting('dedupe', 'oui'), isTrue);
    expect(coerceSetting('dedupe', false), isFalse);
    expect(coerceSetting('brightness', 500), 100);
    expect(coerceSetting('c_live_cache', '2.345'), 2.3);
    expect(coerceSetting('quality', 'fhd'), 'fhd');
    expect(() => coerceSetting('quality', '8k'), throwsFormatException);
    expect(() => coerceSetting('brightness', 'abc'), throwsFormatException);
    expect(() => coerceSetting('inconnu', 1), throwsFormatException);
  });

  test('profils de lecture et cache automatique', () {
    final cfg = <String, dynamic>{};
    final auto = effectiveProfile({'profile': 'auto'}, cfg, 'low');
    expect(auto.mode, 'auto');
    expect(auto.vodCache, 6);
    final perf = effectiveProfile({'profile': 'performance', 'reconnect': false}, cfg, 'mid');
    expect(perf.liveCache, 1.0);
    expect(perf.maxRetries, 0);
    final custom = effectiveProfile({'profile': 'custom', 'c_live_cache': 5, 'fallback': false}, cfg, 'mid');
    expect(custom.liveCache, 5.0);
    expect(custom.fallback, isFalse);
    expect(autoCacheAfterStall(cfg), 7.0);
    expect(autoCacheAfterStall(cfg), 10.0);
    expect(autoCacheAfterStall(cfg), 10.0);
    expect(autoCacheRelax(cfg), isFalse); // stable depuis trop peu de temps
    cfg['auto_stable_since'] = 0;
    expect(autoCacheRelax(cfg), isTrue);
    expect(cfg['auto_live_cache'], 7.0);
    final (cores, _, tier) = hardware();
    expect(cores, greaterThan(0));
    expect(['low', 'mid', 'high'], contains(tier));
  });

  test('choix du flux : préférence, débit, flux en panne', () {
    const vs = [
      Variant(url: 'sd', name: 'SD', q: 1),
      Variant(url: 'hd', name: 'HD', q: 2),
      Variant(url: 'fhd', name: 'FHD', q: 3),
      Variant(url: '4k', name: '4K', q: 4),
    ];
    expect(pickVariant(const []), 0);
    expect(pickVariant(vs), 3);
    expect(pickVariant(vs, cap: 2), 1);
    expect(pickVariant(vs, pref: 'fhd'), 2);
    expect(pickVariant(vs.sublist(0, 2), pref: '4k'), 1);
    expect(pickVariant(vs.sublist(2), pref: 'sd'), 0);
    expect(pickVariant(vs, below: 3), 1);
    expect(pickVariant(vs, exclude: {'4k'}), 2);
    expect(pickVariant(vs, exclude: {'sd', 'hd', 'fhd', '4k'}), 3);
    final st = StreamStats({});
    st.fail('4k');
    st.fail('4k');
    expect(st.dead('4k'), isTrue);
    expect(pickVariant(vs, stats: st), 2);
    expect(networkCap(0), isNull);
    expect(networkCap(5000000), 4);
    expect(networkCap(600000), 2);
    expect(networkCap(10), 1);
  });

  test('stabilité des flux : compteurs, score, taille limitée', () {
    final st = StreamStats({});
    st.ok('a');
    st.ok('a');
    st.stall('a');
    expect(st.row('a').sublist(0, 3), [2, 0, 1]);
    expect(st.score('a'), 1.0);
    st.fail('b');
    expect(st.score('b'), lessThan(-50));
    expect(st.row('inconnu'), [0, 0, 0, 0, 0]);
    // relu depuis la configuration (JSON) : lignes valides gardées, lignes abîmées remplacées
    final st2 = StreamStats(jsonDecode(jsonEncode(st.d)) as Map<String, dynamic>);
    expect(st2.row('a')[0], 2);
    st2.d[urlId('c')] = 'abîmé';
    st2.ok('c');
    expect(st2.row('c')[0], 1);
    final big = StreamStats({});
    for (var i = 0; i < 5002; i++) {
      big.d[urlId('u$i')] = [1, 0, 0, 0, i];
    }
    big.ok('dernier');
    expect(big.d.length, lessThanOrEqualTo(4503));
    expect(big.d.containsKey(urlId('dernier')), isTrue);
  });

  test('favoris retrouvés après une actualisation (liens changés)', () {
    final old = Item.make('FR: TF1 HD', 'http://old/1', country: 'FR')..ckey = 'FR|tf1';
    final key = stableKey(old)!;
    final now = Item.make('FR: TF1 HD', 'http://new/1', country: 'FR')..ckey = 'FR|tf1';
    final (urls, map, changed) = remapUrls(['http://old/1', 'http://gone'], {'http://old/1': key}, [now]);
    expect(urls, ['http://new/1', 'http://gone']);
    expect(map['http://new/1'], key);
    expect(changed, 1);
    final m = Item.make('Dune', 'http://m', kind: 'movie')
      ..title = 'Dune'
      ..year = '2021';
    expect(stableKey(m), 'movie|dune|2021');
    expect(stableKey(Item.make('', 'http://z', kind: 'movie')..title = '!!'), isNull);
  });

  test('guide TV : heures XMLTV, programmes à venir par identifiant ou par nom', () {
    expect(xmltvTime('20240101120000 +0100'), DateTime.utc(2024, 1, 1, 11).millisecondsSinceEpoch ~/ 1000);
    expect(xmltvTime('20240101120000'), DateTime.utc(2024, 1, 1, 12).millisecondsSinceEpoch ~/ 1000);
    expect(xmltvTime('n/a'), 0);
    expect(guideEpg(null, Item.make('x', 'u')), isEmpty);
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final g = {
      'progs': {
        'tf1.fr': [
          [now - 7200, now - 3600, 'Fini', ''],
          for (var i = 0; i < 6; i++) [now + i * 600, now + (i + 1) * 600, 'P$i', 'd'],
        ]
      },
      'names': {'tf1': 'tf1.fr'},
    };
    final byId = guideEpg(g, Item.make('X', 'u', tvgId: 'tf1.fr'));
    expect(byId.map((p) => p['title']), ['P0', 'P1', 'P2', 'P3']);
    final byName = guideEpg(g, Item.make('FR: TF1 HD', 'u'));
    expect(byName.first['title'], 'P0');
    // guide compressé
    final xml = '<tv><channel id="c"><display-name>Ma Chaîne</display-name></channel>'
        '<programme start="${_ts(now)}" stop="${_ts(now + 3600)}" channel="c"><title>A &amp; B</title><desc><![CDATA[<b>x</b>]]></desc></programme></tv>';
    final p = parseXmltv(gzip.encode(utf8.encode(xml)));
    expect((p['names'] as Map)['machaine'], 'c');
    final l = ((p['progs'] as Map)['c'] as List).single as List;
    expect(l[2], 'A & B');
    expect(l[3], 'x');
  });

  test('nettoyage du cache : vieux fichiers puis plus anciens au-delà de la taille', () async {
    final dir = await Directory.systemTemp.createTemp('iptv_cache');
    try {
      final old = File('${dir.path}/old')..writeAsBytesSync(List.filled(10, 0));
      old.setLastModifiedSync(DateTime.now().subtract(const Duration(days: 90)));
      for (var i = 0; i < 3; i++) {
        File('${dir.path}/f$i').writeAsBytesSync(List.filled(600 * 1024, 0));
        File('${dir.path}/f$i').setLastModifiedSync(DateTime.now().subtract(Duration(minutes: 10 - i)));
      }
      final (n, freed) = await cleanCache([dir, Directory('${dir.path}/absent')], 1);
      expect(n, 3); // le vieux fichier + les deux plus anciens (1 Mo maximum)
      expect(freed, 10 + 2 * 600 * 1024);
      expect(File('${dir.path}/f2').existsSync(), isTrue);
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('flux testé : réponse vidéo, page web, erreur', () async {
    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    srv.listen((r) async {
      if (r.uri.path == '/html') r.response.headers.contentType = ContentType.html;
      if (r.uri.path == '/404') r.response.statusCode = 404;
      r.response.add(List.filled(100, 1));
      await r.response.close();
    });
    try {
      final b = 'http://127.0.0.1:${srv.port}';
      expect((await probeStream('$b/ok', 'UA')).$1, isTrue);
      expect(await probeStream('$b/html', 'UA'), (false, 'page web au lieu d’une vidéo'));
      expect(await probeStream('$b/404', 'UA'), (false, 'HTTP 404'));
      expect((await probeStream('http://127.0.0.1:1/x', 'UA', timeout: const Duration(seconds: 2))).$1, isFalse);
    } finally {
      await srv.close(force: true);
    }
  });

  test('pochettes : préchargement dans le cache disque, sans doublon ni retéléchargement', () async {
    var hits = 0;
    const png = [0x89, 0x50, 0x4E, 0x47, 13, 10, 26, 10, 0, 0, 0, 13];
    final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    srv.listen((r) async {
      hits++;
      if (r.uri.path == '/vide') {
        await r.response.close();
        return;
      }
      r.response.add(png);
      await r.response.close();
    });
    final dir = await Directory.systemTemp.createTemp('iptv_img');
    try {
      final b = 'http://127.0.0.1:${srv.port}';
      DiskImage.dir = '';
      expect(await DiskImage.prefetch(['$b/a']), 0);
      DiskImage.dir = '${dir.path}/images';
      expect(await DiskImage.prefetch(['$b/a', '$b/a', '$b/b', '$b/vide', 'pas-http']), 2);
      expect(hits, 3);
      expect(File('${dir.path}/images/${fnv('$b/a')}.img').readAsBytesSync(), png);
      expect(await DiskImage.prefetch(['$b/a', '$b/b']), 0);
      expect(hits, 3);
      expect(const DiskImage('x'), const DiskImage('x'));
      expect(const DiskImage('x').hashCode, 'x'.hashCode);
    } finally {
      DiskImage.dir = '';
      await srv.close(force: true);
      await dir.delete(recursive: true);
    }
  });

  test('administration web : code comparé en temps constant, noms d’hôte refusés (DNS rebinding)', () {
    expect(AdminServer.sameSecret('123456', '123456'), isTrue);
    expect(AdminServer.sameSecret('123456', '123457'), isFalse);
    expect(AdminServer.sameSecret('12345', '123456'), isFalse);
    for (final h in [
      null,
      '',
      '192.168.1.20:8080',
      '127.0.0.1',
      'localhost:8081',
      'tv-salon.local:8080',
      '[fe80::1]:8080',
      '[::1]'
    ]) {
      expect(AdminServer.hostAllowed(h), isTrue, reason: h);
    }
    for (final h in ['evil.example.com', 'evil.example.com:8080', '192.168.1.20.evil.com', '[pas-une-ip]']) {
      expect(AdminServer.hostAllowed(h), isFalse, reason: h);
    }
  });

  test('modèles : aller-retour JSON des chaînes, épisodes et lectures', () {
    final it = Item.make('  ', 'http://x/s',
        group: ' ', kind: 'series', streamId: '1', seriesId: '2', rating: '8', added: '17', tvgId: 't', opts: ['o'])
      ..episodes = {
        '1': [Ep(name: 'E1', number: 1, url: 'http://x/e1', plot: 'p', runtime: 40, still: 's', rating: '7', airDate: '2020')]
      };
    expect(it.name, 'Sans nom');
    expect(it.group, 'Sans catégorie');
    expect(it.addedInt, 17);
    final back = Item.fromJson(jsonDecode(jsonEncode(it.toJson())) as Map<String, dynamic>);
    expect(back.toJson(), it.toJson());
    expect(back.copy().toJson(), it.toJson());
    expect(Item.fromJson({}).group, 'Sans catégorie');
    final p = PlayItem(name: 'n', url: 'u', kind: 'episode', series: {'season': 1}, opts: const ['a']);
    final pb = PlayItem.fromJson(jsonDecode(jsonEncode(p.toJson())) as Map<String, dynamic>);
    expect(pb.toJson(), p.toJson());
    final live = Item.make('FR: TF1', 'u')..title = 'TF1';
    expect(PlayItem.of(live).name, 'TF1');
    expect(PlayItem.of(Item.make('Film', 'u', kind: 'movie')..title = 'x').name, 'Film');
  });

  test('bibliothèque : derniers ajouts, empreinte, profil enfant et catégories masquées', () {
    final its = [
      for (var i = 0; i < 5; i++) Item.make('Film $i', 'http://m/$i', kind: 'movie', added: '${100 - i}'),
      Item.make('XXX adulte', 'http://m/x', kind: 'movie', group: 'Adultes'),
      Item.make('Caché', 'http://m/h', kind: 'movie', group: 'Masquée'),
    ];
    expect(recentOf(its, 2).map((i) => i.url), ['http://m/0', 'http://m/1']);
    expect(recentOf([Item.make('a', '1'), Item.make('b', '2')], 1).single.url, '2');
    expect(libFingerprint(its), libFingerprint([...its]));
    expect(libFingerprint(its), isNot(libFingerprint(its.sublist(1))));
    final prep = prepareLibrary((its, true, {'Masquée'}, true));
    expect(prep.items.map((i) => i.url), isNot(contains('http://m/x')));
    expect(prep.items.map((i) => i.url), isNot(contains('http://m/h')));
    expect(prep.titles['movie']!.containsKey('film0'), isTrue);
    expect(prep.recent['movie']!.first.url, 'http://m/0');
  });
}

String _ts(int unix) {
  final d = DateTime.fromMillisecondsSinceEpoch(unix * 1000, isUtc: true);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${d.year}${two(d.month)}${two(d.day)}${two(d.hour)}${two(d.minute)}${two(d.second)} +0000';
}
