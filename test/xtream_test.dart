// Chargement d'un catalogue Xtream complet contre un faux serveur local (aucun accès Internet).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/core/xtream.dart';

/// Faux fournisseur Xtream : [failSeriesOnce] fait échouer la 1re demande de séries, [vod403] refuse les films.
Future<(HttpServer, Map<String, int>)> fakeServer({bool failSeriesOnce = false, bool vod403 = false, bool auth = true}) async {
  final calls = <String, int>{};
  final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  srv.listen((rq) async {
    final a = rq.uri.queryParameters['action'] ?? '';
    calls[a] = (calls[a] ?? 0) + 1;
    Object body;
    var code = 200;
    switch (a) {
      case '':
        body = {'user_info': {'auth': auth ? 1 : 0, 'status': 'Active', 'exp_date': '1893456000', 'max_connections': '2'}};
      case 'get_live_categories':
        body = [{'category_id': '1', 'category_name': 'FR| Info'}];
      case 'get_live_streams':
        body = [
          {'name': 'France Info', 'stream_id': 5, 'stream_icon': 'http://l/5.png', 'epg_channel_id': 'fi.fr', 'category_id': '1'},
          {'name': 'Chaîne {spéciale}', 'stream_id': 6, 'category_id': '9'},
        ];
      case 'get_vod_categories':
        body = {'10': {'category_id': '10', 'category_name': 'Action'}};
      case 'get_vod_streams':
        if (vod403) {
          code = 403;
          body = {'error': 'interdit'};
        } else {
          body = [
            {'name': 'Dune (2021)', 'stream_id': 77, 'container_extension': 'mkv', 'rating': '8.1', 'added': '1700000000', 'category_id': '10'},
            {'name': 'Sans extension', 'stream_id': 78, 'container_extension': '', 'category_id': '10'},
          ];
        }
      case 'get_series_categories':
        body = [{'category_id': '20', 'category_name': 'Drame'}];
      case 'get_series':
        if (failSeriesOnce && calls[a] == 1) {
          code = 500;
          body = 'panne';
        } else {
          body = [{'name': 'Ma Série', 'series_id': 300, 'cover': 'http://c/300.jpg', 'last_modified': '1700000001', 'category_id': '20'}];
        }
      default:
        body = [];
    }
    rq.response.statusCode = code;
    rq.response.write(body is String ? body : jsonEncode(body));
    await rq.response.close();
  });
  return (srv, calls);
}

void main() {
  test('catalogue complet, identifiants encodés, nouvel essai après une panne', () async {
    final (srv, calls) = await fakeServer(failSeriesOnce: true);
    final port = srv.port;
    final c = XtreamClient('127.0.0.1:$port/get.php', 'moi@x', 'p/ss');
    final (items, info) = await c.loadAll();
    await srv.close(force: true);
    expect(info, contains('Statut : Active'));
    expect(info, contains('Connexions max : 2'));
    expect(c.failed, isEmpty);
    expect(calls['get_series'], 2); // 1 panne + 1 nouvel essai réussi
    final live = items.where((i) => i.kind == 'live').toList();
    final movies = items.where((i) => i.kind == 'movie').toList();
    final series = items.where((i) => i.kind == 'series').toList();
    expect(live.length, 2);
    expect(live.first.url, 'http://127.0.0.1:$port/live/moi%40x/p%2Fss/5.ts');
    expect(live.first.group, 'FR| Info');
    expect(live.first.tvgId, 'fi.fr');
    expect(live[1].group, 'Sans catégorie');
    expect(movies.first.url, endsWith('/movie/moi%40x/p%2Fss/77.mkv'));
    expect(movies[1].url, endsWith('/78.mp4'));
    expect(movies.first.rating, '8.1');
    expect(series.single.seriesId, '300');
    expect(series.single.url, 'xtream-series:300');
    expect(c.episodeUrl('9', ''), endsWith('/series/moi%40x/p%2Fss/9.mp4'));
  }, timeout: const Timeout(Duration(seconds: 60)));

  test("rubrique refusée : notée en échec, sans le mot de passe dans l'erreur", () async {
    final (srv, _) = await fakeServer(vod403: true);
    final c = XtreamClient('http://127.0.0.1:${srv.port}', 'u', 'tr3sS3cret');
    final (items, _) = await c.loadAll();
    await srv.close(force: true);
    expect(items.where((i) => i.kind == 'movie'), isEmpty);
    expect(items.where((i) => i.kind == 'live').length, 2);
    expect(c.failed.keys, ['movie']);
    expect(c.failed['movie'], contains('403'));
    expect(c.failed['movie'], isNot(contains('tr3sS3cret')));
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('identifiants refusés', () async {
    final (srv, _) = await fakeServer(auth: false);
    final c = XtreamClient('http://127.0.0.1:${srv.port}', 'u', 'p');
    await expectLater(c.loadAll(), throwsException);
    await srv.close(force: true);
  });

  test('listes Xtream : tableau ou objet', () {
    expect(XtreamClient.list([1, 2]), [1, 2]);
    expect(XtreamClient.list({'a': 1}), [1]);
    expect(XtreamClient.list(null), isEmpty);
  });
}
