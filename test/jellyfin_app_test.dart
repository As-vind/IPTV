// Jellyfin et IPTV ensemble dans l'application, avec un serveur Jellyfin simulé.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/core/jellyfin.dart';
import 'package:iptv_player/core/models.dart';
import 'package:iptv_player/core/store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'cleanup.dart';

/// Serveur Jellyfin réduit aux requêtes utilisées, avec pagination, jetons, favoris et reprises.
class FakeJellyfin {
  late HttpServer srv;
  final log = <String>[];
  var token = 'tokA', up = true, version = 1;
  final favs = <String>{'m2'};
  final reports = <Map<String, dynamic>>[];
  int movies = 1203; // plus de deux pages
  List<Map<String, dynamic>> resume = [];

  Future<void> start([int port = 0]) async {
    srv = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    srv.listen(_on);
  }

  String get url => 'http://127.0.0.1:${srv.port}';

  Map<String, dynamic> movie(int i) => {
        'Id': 'm$i', 'Name': i == 1 ? 'Dune' : 'Film maison $i', 'ProductionYear': i == 1 ? 2021 : 2000 + i % 25,
        'Genres': i.isEven ? ['Action', 'Drame'] : ['Comédie'], 'ImageTags': {'Primary': 'v$i'},
        'ProviderIds': {'Tmdb': '$i'}, 'CommunityRating': i % 10, 'DateCreated': '2026-01-${(i % 28 + 1).toString().padLeft(2, '0')}T10:00:00Z',
      };

  Future<void> _on(HttpRequest r) async {
    final p = r.uri.path, q = r.uri.queryParameters;
    log.add('${r.method} $p ${q['IncludeItemTypes'] ?? ''}${q['Filters'] ?? ''}');
    final text = await utf8.decoder.bind(r).join();
    Object? body;
    if (!up) {
      r.response.statusCode = 503;
    } else if (p == '/Users/AuthenticateByName') {
      body = {'AccessToken': token, 'User': {'Id': 'u'}};
    } else if (r.headers.value('X-Emby-Token') != token) {
      r.response.statusCode = 401;
    } else if (p == '/Users/u/Views') {
      body = {'Items': [
        {'Id': 'F', 'Name': 'Films', 'CollectionType': 'movies'}, {'Id': 'S', 'Name': 'Séries', 'CollectionType': 'tvshows'},
      ]};
    } else if (p == '/Users/u/Items/Resume') {
      body = {'Items': resume};
    } else if (p == '/Users/u/Items/m1') {
      body = {
        'Name': 'Dune', 'Overview': 'Le désert.', 'Genres': ['Action', 'Drame'], 'RunTimeTicks': 93000000000, 'OfficialRating': 'FR-10',
        'BackdropImageTags': ['bb'], 'ImageTags': {'Primary': 'v1', 'Logo': 'll'},
        'People': [
          {'Id': 'p1', 'Name': 'Timothée Chalamet', 'Role': 'Paul', 'Type': 'Actor', 'PrimaryImageTag': 'x'},
          {'Id': 'p2', 'Name': 'Denis Villeneuve', 'Type': 'Director'},
        ],
      };
    } else if (p == '/Users/u/Items') {
      final from = int.parse(q['StartIndex'] ?? '0'), n = int.parse(q['Limit'] ?? '999999');
      var all = <Map<String, dynamic>>[];
      if (q['Filters'] == 'IsFavorite') {
        all = [for (final f in favs) {'Id': f}];
      } else if (q['ParentId'] == null) {
        body = {'TotalRecordCount': movies, 'Items': [{'Id': 'm1', 'DateLastSaved': 'v$version'}]};
      } else if (q['ParentId'] == 'F') {
        all = [for (var i = 1; i <= movies; i++) movie(i)];
      } else if (q['IncludeItemTypes'] == 'Series') {
        all = [{'Id': 's1', 'Name': 'Ma série', 'Genres': ['Drame'], 'ImageTags': {}}];
      } else if (q['IncludeItemTypes'] == 'Episode') {
        all = [for (var i = 1; i <= 3; i++) {'Id': 'e$i', 'Name': 'Épisode n° $i', 'SeriesId': 's1', 'ParentIndexNumber': 1, 'IndexNumber': i}];
      }
      body ??= {'Items': all.skip(from).take(n).toList()};
    } else if (p.startsWith('/Users/u/FavoriteItems/')) {
      r.method == 'POST' ? favs.add(p.split('/').last) : favs.remove(p.split('/').last);
      body = {};
    } else if (p.startsWith('/Sessions/Playing')) {
      reports.add({'path': p, ...jsonDecode(text) as Map});
      r.response.statusCode = 204;
    } else {
      r.response.statusCode = 404;
    }
    if (body != null) r.response.write(jsonEncode(body));
    await r.response.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  late Directory dir;
  late FakeJellyfin jf;
  late File list;

  Future<void> until(bool Function() ok, [String why = '']) async {
    for (var i = 0; i < 400 && !ok(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(ok(), isTrue, reason: why);
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('jf');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (c) async => dir.path);
    SharedPreferences.setMockInitialValues({});
    jf = FakeJellyfin();
    await jf.start();
    list = File('${dir.path}/l.m3u')
      ..writeAsStringSync('#EXTM3U\n'
          '#EXTINF:-1 group-title="FR | INFO",TF1\nhttp://x/live/1.ts\n'
          '#EXTINF:-1 group-title="VOD | ACTION",FR - Dune (2021)\nhttp://x/movie/dune.mkv\n'
          '#EXTINF:-1 group-title="VOD | ACTION",FR - Dune (1984)\nhttp://x/movie/dune84.mkv\n'
          '#EXTINF:-1 group-title="VOD | WESTERN",Le Bon (1966)\nhttp://x/movie/bon.mkv\n');
  });
  tearDown(() async {
    await jf.srv.close(force: true);
    await wipe(dir);
  });

  Future<AppState> open({bool iptv = true}) async {
    final s = AppState();
    await s.init();
    s.setTmdbKey('');
    if (iptv && s.sources.isEmpty) s.addSource({'id': 'i', 'type': 'm3u', 'name': 'Liste', 'url': list.path});
    if (s.localSources.isEmpty) s.addSource({'id': 'j', 'type': 'jellyfin', 'name': 'Salon', 'server': jf.url, 'user': 'a', 'password': 'b'});
    await until(() => s.localItems.length == jf.movies + 1 && !s.loading && !s.localLoading && !s.partial, 'chargement');
    await until(() => s.localSources.first['favs'] != null, 'favoris');
    return s;
  }

  test('titres réunis : genres, tris, recherche, doublons, sans rien perdre', () async {
    final s = await open();
    expect(s.byKind['movie'], hasLength(jf.movies + 3));
    // genre de même nom réuni dans la catégorie IPTV, genres multiples pris en compte
    final cats = {for (final c in s.categories('movie')) c.name: c};
    expect(cats.keys, containsAll(['Action', 'Western', 'Comédie', 'Drame']));
    expect(cats['Action']!.group, 'VOD | ACTION');
    expect(s.inGroup('movie', 'VOD | ACTION'), hasLength(2 + jf.movies ~/ 2));
    // le même film (même année) n'apparaît qu'une fois dans les listes communes ; l'autre version reste proposée
    final all = s.newestFirst('movie');
    expect(all.where((i) => i.title == 'Dune').map((i) => i.year).toSet(), {'2021', '1984'});
    expect(all, hasLength(jf.movies + 2));
    final mine = s.localItems.firstWhere((i) => i.title == 'Dune');
    expect(s.alternates(mine).single.url, 'http://x/movie/dune.mkv');
    expect(s.matchTitle('movie', 'Dune', '', '2021'), mine);
    expect(s.topRated('movie').first.ratingStr, '9.0');
    expect(s.search('film maison 12', 'movie', local: true), isNotEmpty);
    // réglage coupé : les deux versions sont affichées
    s.setSetting('merge_sources', false);
    expect(s.newestFirst('movie'), hasLength(jf.movies + 3));
    s.dispose();
  });

  test('serveur éteint : ses titres restent, la liste IPTV continue et sa version passe devant', () async {
    final a = await open();
    a.save(now: true);
    a.dispose();
    jf.up = false;
    final s = AppState();
    await s.init();
    expect(s.localItems, isNotEmpty); // vitrine : dès l'ouverture
    await until(() => s.localDown.contains('j') && !s.loading && !s.partial);
    expect(s.localItems, hasLength(jf.movies + 1));
    expect(s.byKind['live'], hasLength(1));
    expect(s.newestFirst('movie').where((i) => i.title == 'Dune' && i.year == '2021').single.url, 'http://x/movie/dune.mkv');
    s.dispose();
  });

  test('relance : médiathèque inchangée, une petite question au lieu de tout relire', () async {
    final s = await open();
    jf.log.clear();
    await s.loadLocal(force: true);
    expect(jf.log.where((l) => l.contains('Views')), isEmpty);
    jf
      ..version = 2
      ..movies = 1204;
    await s.loadLocal(force: true);
    expect(s.localItems, hasLength(1205));
    s.dispose();
  });

  test('favoris et reprises partagés dans les deux sens', () async {
    jf.resume = [
      {'Id': 'e2', 'SeriesId': 's1', 'RunTimeTicks': 36000000000, 'UserData': {'PlaybackPositionTicks': 9000000000, 'LastPlayedDate': '2026-12-20T20:00:00Z'}},
    ];
    final s = await open();
    final m2 = s.localItems.firstWhere((i) => i.streamId == 'jf:m2'), m4 = s.localItems.firstWhere((i) => i.streamId == 'jf:m4');
    expect(s.isFav(m2.url), isTrue);
    final e = s.continueItems().single;
    expect((e.title, e.sub.split(' ·').first), ('Ma série', 'S1 E2'));
    expect(s.progressOf(e.url)!['pos'], 900000);
    s.toggleFavorite(m4.url);
    s.toggleFavorite(m2.url);
    await until(() => jf.favs.contains('m4') && !jf.favs.contains('m2'));
    jf.favs.remove('m4'); // retiré depuis un autre appareil
    await s.loadLocal();
    expect(s.isFav(m4.url), isFalse);
    s.reportPlayback(PlayItem.of(m4), 65000, 'Progress');
    await until(() => jf.reports.isNotEmpty);
    expect(jf.reports.single, containsPair('PositionTicks', 650000000));
    // un autre profil garde ses propres favoris et ne touche pas au compte
    s.upsertProfile({'id': 'p2', 'name': 'B', 'kids': false});
    s.selectProfile('p2');
    s.toggleFavorite(m2.url);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(jf.favs, isEmpty);
    s.dispose();
  });

  test('jeton expiré : reconnexion, favoris et liens mis à jour', () async {
    final s = await open();
    final old = s.localItems.first.url;
    s.toggleFavorite(s.localItems.firstWhere((i) => i.streamId == 'jf:m6').url);
    await until(() => jf.favs.contains('m6'));
    jf.token = 'tokB';
    await s.loadLocal(force: true);
    expect(old, contains('api_key=tokA'));
    expect(s.localItems.where((i) => i.kind == 'movie').every((i) => i.url.contains('api_key=tokB')), isTrue);
    expect(s.isFav(s.localItems.firstWhere((i) => i.streamId == 'jf:m6').url), isTrue);
    expect(s.favorites.where((u) => u.contains('tokA')), isEmpty);
    s.dispose();
  });

  test('Jellyfin seul, sans liste IPTV : pages et fiche avec acteurs', () async {
    final s = await open(iptv: false);
    expect(s.items, hasLength(jf.movies + 1));
    expect(s.recent('movie', 40), hasLength(40));
    expect(s.categories('movie').map((c) => c.name).toSet(), {'Action', 'Drame', 'Comédie'});
    final m = (await s.meta(s.localItems.firstWhere((i) => i.streamId == 'jf:m1')))!;
    expect(m['overview'], 'Le désert.');
    expect((m['cast'] as List).single['name'], 'Timothée Chalamet');
    expect((m['cast'] as List).single['photo'], contains('/Items/p1/Images/Primary'));
    expect((m['director'], m['runtime'], m['age']), ('Denis Villeneuve', 155, '10'));
    expect(m['backdrop'], contains('/Images/Backdrop/0'));
    expect(s.titlesWithActor('timothee chalamet').single.title, 'Dune');
    s.dispose();
  });

  test('identifiant dans un lien', () {
    expect(jellyfinIdOf('http://h/Videos/abc/stream?static=true&api_key=t'), 'abc');
    expect(jellyfinIdOf('http://h/movie/u/p/1.mkv'), '');
  });
}
