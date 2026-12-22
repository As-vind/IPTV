// Serveur Xtream simulé : réseau (texte, JSON, flux d'objets, fichier), client Xtream et refresh complet.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/core/net.dart';
import 'package:iptv_player/core/store.dart';
import 'package:iptv_player/core/xtream.dart';

void main() {
  late HttpServer srv;
  late String base;

  setUp(() async {
    srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${srv.port}';
    srv.listen((req) async {
      final q = req.uri.queryParameters;
      final r = req.response;
      Object? body;
      switch (req.uri.path) {
        case '/bom.txt':
          r.add([0xEF, 0xBB, 0xBF, ...utf8.encode('Télé')]);
          await r.close();
          return;
        case '/latin1.txt':
          r.add(latin1.encode('Télé'));
          await r.close();
          return;
        case '/missing':
          r.statusCode = 404;
          r.headers.set('Retry-After', '5');
          await r.close();
          return;
        case '/empty':
          await r.close();
          return;
        case '/echo':
          body = {'got': jsonDecode(await utf8.decoder.bind(req).join()), 'ct': req.headers.contentType?.mimeType};
        case '/player_api.php':
          if (!{'bob', 'eve'}.contains(q['username']) || q['password'] != 'p w') {
            body = {
              'user_info': {'auth': 0}
            };
            break;
          }
          switch (q['action']) {
            case null:
              body = {
                'user_info': {'auth': 1, 'status': 'Active', 'exp_date': '1893456000', 'max_connections': '2'}
              };
            case 'get_live_categories':
              body = [
                {'category_id': '1', 'category_name': 'FR | INFO'}
              ];
            case 'get_vod_categories':
              body = {
                'a': {'category_id': '2', 'category_name': 'VOD| ACTION'}
              };
            case 'get_series_categories':
              r.statusCode = 500;
            case 'get_live_streams':
              body = [
                {
                  'name': 'FR: BFM TV HD',
                  'stream_id': 10,
                  'category_id': '1',
                  'stream_icon': 'http://i/1.png',
                  'epg_channel_id': 'bfm.fr'
                },
                {'name': 'FR: BFM TV SD', 'stream_id': 11, 'category_id': '1'},
              ];
            case 'get_vod_streams':
              body = [
                {
                  'name': 'Inception (2010)',
                  'stream_id': 20,
                  'category_id': '2',
                  'container_extension': 'mkv',
                  'rating': '8.8',
                  'added': '1700000000'
                },
                {'name': 'Sans extension', 'stream_id': 21, 'category_id': '9'},
              ];
            case 'get_series':
              // bob : rubrique en panne (3 essais) ; eve : aucune série
              if (q['username'] == 'bob') {
                r.statusCode = 503;
              } else {
                body = [];
              }
            case 'get_vod_info':
              body = {
                'info': {'name': 'Inception'},
                'movie_data': {'stream_id': q['vod_id']}
              };
            case 'get_series_info':
              body = [1, 2];
            case 'get_short_epg':
              body = {
                'epg_listings': [
                  {
                    'title': base64.encode(utf8.encode('Journal')),
                    'description': 'pas du base64 !',
                    'start_timestamp': '100',
                    'stop_timestamp': '200'
                  },
                  'ignoré',
                ]
              };
          }
      }
      if (body != null) {
        r.headers.contentType = ContentType.json;
        r.write(jsonEncode(body));
      }
      await r.close();
    });
  });

  tearDown(() => srv.close(force: true));

  test('réseau : BOM, latin-1, erreurs HTTP, JSON vide, POST', () async {
    expect(await getText('$base/bom.txt'), 'Télé');
    expect(await getText('$base/latin1.txt'), 'Télé');
    expect(await getBytes('$base/latin1.txt'), latin1.encode('Télé'));
    expect(await getJson('$base/empty'), isNull);
    await expectLater(getText('$base/missing'),
        throwsA(isA<HttpStatusError>().having((e) => e.code, 'code', 404).having((e) => e.retryAfter, 'retry', '5')));
    await expectLater(getBytes('$base/missing'), throwsA(isA<HttpStatusError>()));
    final echo = await postJson('$base/echo', {'a': 1}) as Map;
    expect(echo['got'], {'a': 1});
    expect(echo['ct'], 'application/json');
    await expectLater(postJson('$base/missing', {}), throwsA(isA<HttpStatusError>()));
  });

  test('réseau : téléchargement vers un fichier et lecture JSON au fil de l’eau', () async {
    final dir = await Directory.systemTemp.createTemp('iptv_net');
    try {
      final f = '${dir.path}/x.txt';
      await downloadToFile('$base/bom.txt', f);
      expect(await File(f).readAsBytes(), [0xEF, 0xBB, 0xBF, ...utf8.encode('Télé')]);
      await expectLater(downloadToFile('$base/missing', f), throwsA(isA<HttpStatusError>()));
    } finally {
      await dir.delete(recursive: true);
    }
    final seen = <String>[];
    final n = await streamJsonObjects(
        '$base/player_api.php?username=bob&password=p%20w&action=get_live_streams', (o) => seen.add('${o['name']}'));
    expect(n, 2);
    expect(seen, ['FR: BFM TV HD', 'FR: BFM TV SD']);
    await expectLater(streamJsonObjects('$base/empty', (_) {}), throwsFormatException);
    await expectLater(streamJsonObjects('$base/missing', (_) {}), throwsA(isA<HttpStatusError>()));
  });

  test('certificats : refusés pour TMDB, tolérés pour les serveurs IPTV', () {
    expect(acceptBadCertificate('api.themoviedb.org'), isFalse);
    expect(acceptBadCertificate('IMAGE.TMDB.ORG'), isFalse);
    expect(acceptBadCertificate('mon-serveur.iptv'), isTrue);
    final c = LaxHttpOverrides().createHttpClient(null);
    expect(c.connectionTimeout, const Duration(seconds: 20));
    c.close();
  });

  test('sémaphore : jamais plus de N tâches à la fois', () async {
    final sem = Semaphore(2);
    var running = 0, peak = 0;
    await Future.wait([
      for (var i = 0; i < 8; i++)
        sem.run(() async {
          running++;
          if (running > peak) peak = running;
          await Future<void>.delayed(const Duration(milliseconds: 5));
          running--;
          return i;
        })
    ]);
    expect(peak, 2);
  });

  test('Xtream : adresse du serveur normalisée', () {
    expect(XtreamClient('srv.tv:8080/', 'u', 'p').base, 'http://srv.tv:8080');
    expect(XtreamClient('https://srv.tv/player_api.php?username=a', 'u', 'p').base, 'https://srv.tv');
    expect(XtreamClient('HTTP://srv.tv/get.php', 'u', 'p').base, 'HTTP://srv.tv');
    final c = XtreamClient.of({'server': 'srv.tv', 'user': ' a b ', 'password': 'p/w', 'live_ext': 'm3u8'});
    expect(c.liveExt, 'm3u8');
    expect(c.episodeUrl('7', ''), 'http://srv.tv/series/a%20b/p%2Fw/7.mp4');
    expect(c.episodeUrl('7', 'mkv'), endsWith('/7.mkv'));
    expect(XtreamClient.list({'x': 1}), [1]);
    expect(XtreamClient.list([2]), [2]);
    expect(XtreamClient.list('z'), isEmpty);
  });

  test('Xtream : catalogue complet, rubrique en échec signalée, fiches et guide', () async {
    final c = XtreamClient(base, 'bob', 'p w');
    final (items, info) = await c.loadAll();
    expect(info, contains('Statut : Active'));
    expect(info, contains('Expire le'));
    expect(info, contains('Connexions max : 2'));
    final live = items.where((i) => i.kind == 'live').toList();
    expect(live.map((i) => i.url), ['$base/live/bob/p%20w/10.ts', '$base/live/bob/p%20w/11.ts']);
    expect(live.first.group, 'FR | INFO');
    expect(live.first.tvgId, 'bfm.fr');
    final movies = items.where((i) => i.kind == 'movie').toList();
    expect(movies.first.url, endsWith('/movie/bob/p%20w/20.mkv'));
    expect(movies.first.group, 'VOD| ACTION');
    expect(movies[1].url, endsWith('/21.mp4'));
    expect(movies[1].group, 'Sans catégorie');
    expect(c.failed.keys, ['series']);
    expect(await c.vodInfo('20'), containsPair('info', {'name': 'Inception'}));
    expect(await c.seriesInfo('1'), isEmpty);
    final epg = await c.shortEpg('10');
    expect(epg, hasLength(1));
    expect(epg.first['title'], 'Journal');
    expect(epg.first['desc'], 'pas du base64 !');
    expect(epg.first['start_ts'], 100);
  });

  test('Xtream : identifiants refusés', () async {
    await expectLater(XtreamClient(base, 'bob', 'faux').loadAll(), throwsException);
  });

  test('actualisation complète dans l’isolat : cache écrit, relu, et « rien de neuf » détecté', () async {
    final dir = await Directory.systemTemp.createTemp('iptv_refresh');
    try {
      final cache = '${dir.path}/src.json';
      final args = {
        'src': {'type': 'xtream', 'server': base, 'user': 'eve', 'password': 'p w'},
        'cache': cache,
        'oldFp': '',
        'kids': false,
        'hidden': <String>[],
        'dedupe': true,
      };
      final r1 = await refreshWorker(args);
      inWorker = false;
      expect(r1.count, 4);
      expect(r1.failed, isEmpty);
      expect(r1.prep, isNotNull);
      // les deux BFM (HD / SD) regroupées en une chaîne
      expect(r1.prep!.byKind['live'], hasLength(1));
      expect(r1.prep!.byKind['live']!.first.qlabels, 'HD · SD');
      expect(File('${dir.path}/src.raw').existsSync(), isTrue);
      expect(File('${dir.path}/src.lib').existsSync(), isTrue);
      final r2 = await refreshWorker({...args, 'oldFp': r1.fp});
      inWorker = false;
      expect(r2.prep, isNull);
      expect(r2.count, 4);
    } finally {
      await dir.delete(recursive: true);
    }
  });

  test('actualisation d’une liste M3U téléchargée ou locale', () async {
    final dir = await Directory.systemTemp.createTemp('iptv_m3u');
    try {
      final f = File('${dir.path}/l.m3u')
        ..writeAsStringSync('#EXTM3U\n#EXTINF:-1 group-title="FR | INFO",TF1 HD\nhttp://x/1.ts\n');
      final args = {
        'src': {'type': 'm3u', 'url': f.path},
        'cache': '${dir.path}/c.json',
        'oldFp': '',
        'kids': true,
        'hidden': <String>[],
        'dedupe': false
      };
      final r = await refreshWorker(args);
      inWorker = false;
      expect(r.count, 1);
      expect(r.head, startsWith('#EXTM3U'));
      final bad = File('${dir.path}/bad.m3u')..writeAsStringSync('pas une liste');
      await expectLater(
          refreshWorker({
            ...args,
            'src': {'type': 'm3u', 'url': bad.path}
          }),
          throwsException);
      await expectLater(
          refreshWorker({
            ...args,
            'src': {'type': 'm3u', 'url': '${dir.path}/absent.m3u'}
          }),
          throwsException);
      await expectLater(
          refreshWorker({
            ...args,
            'src': {'type': 'm3u', 'url': '$base/missing'}
          }),
          throwsA(isA<HttpStatusError>()));
      inWorker = false;
    } finally {
      await dir.delete(recursive: true);
    }
  });
}
