// Cache préparé : même contenu après relecture, vitrine, anciennes versions, fichiers abîmés, identifiants cachés.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/core/library.dart';
import 'package:iptv_player/core/m3u.dart';
import 'package:iptv_player/core/models.dart';
import 'package:iptv_player/core/store.dart';
import 'package:iptv_player/core/sync.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'cleanup.dart';

List<Item> _raw({int films = 5000}) => [
      for (final q in ['SD', 'HD', '4K'])
        Item.make('FR: Télé Élan $q', 'http://srv/live/bob/s%20ecret/$q.ts', group: 'FR | INFO', kind: 'live', logo: 'http://i/t.png', tvgId: 'elan')
          ..opts = ['http-user-agent=X'],
      for (var i = 0; i < films; i++)
        Item.make('FR - Le film 電影 $i (${1990 + i % 30})', 'http://srv/movie/bob/s%20ecret/$i.mkv',
            group: i.isEven ? 'VOD| ACTION' : 'DRAME', kind: 'movie', logo: 'http://i/$i.jpg', rating: '${i % 10}', added: '${1000 + i * 7 % 5000}'),
      Item.make('Une série', 'http://srv/series/1', kind: 'series', group: 'SÉRIES')
        ..episodes = {'1': [Ep(name: 'Pilote', number: 1, url: 'http://srv/series/bob/s%20ecret/9.mkv')]},
    ];

const _src = {'id': 'abc', 'type': 'xtream', 'user': 'bob', 'password': 's ecret'};

String _dump(Prepared p) => jsonEncode({
      'items': [
        for (final i in p.items)
          [i.toJson(), i.title, i.year, i.sub, i.ratingStr, i.qlabels, i.grouped, i.q, [for (final v in i.variants) v.toJson()]],
      ],
      for (final (k, m) in [('n', p.newest), ('t', p.top), ('r', p.recent)])
        k: {for (final e in m.entries) e.key: [for (final i in e.value) i.url]},
      'g': {for (final e in p.groups.entries) e.key: {for (final g in e.value.entries) g.key: g.value.length}},
      'c': '${p.cats} ${p.rawCats.map((k, v) => MapEntry(k, [for (final c in v) (c.$1, c.$2)]))} ${p.topCountry} ${p.counts} ${p.fp} ${p.info}',
    });

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('lib'));
  tearDown(() => wipe(dir));

  test('une bibliothèque relue est identique, sans identifiants dans les fichiers', () {
    const o = LibOptions(hidden: {'DRAME'});
    final sec = secretsOf(_src);
    final p = prepareLibrary((_raw(), false, o.hidden, true))..info = 'compte';
    final base = '${dir.path}/abc';
    writePrepared(base, p, o, {'http://srv/movie/bob/s%20ecret/4998.mkv'}, secrets: sec);
    writeRaw(base, _raw(), 'compte', p.fp, secrets: sec);
    expect(_dump(readLibrary('$base.lib', key: o.key, secrets: sec)!), _dump(p));
    expect(readRaw(base, secrets: sec)!.$1.map((e) => jsonEncode(e.toJson())), _raw().map((e) => jsonEncode(e.toJson())));
    for (final f in cacheFiles(base).where((f) => f.existsSync())) {
      expect(utf8.decode(f.readAsBytesSync(), allowMalformed: true).contains('ecret'), isFalse, reason: f.path);
    }
    final top = readLibrary('$base.top', key: o.key, secrets: sec)!;
    expect(top.partial, isTrue);
    expect(top.items.length, lessThan(600));
    expect(top.recent['movie']!.map((e) => e.url), p.recent['movie']!.take(200).map((e) => e.url));
    expect(top.byUrl, contains('http://srv/movie/bob/s%20ecret/4998.mkv'));
    expect(top.counts, p.counts);
    // réglage différent : le cache n'est pas utilisé
    expect(readLibrary('$base.lib', key: const LibOptions().key, secrets: sec), isNull);
  });

  test('fichier coupé ou abîmé : ignoré, puis refait depuis la liste brute', () {
    final base = '${dir.path}/abc';
    const o = LibOptions();
    writeRaw(base, _raw(films: 50), 'i', 'x');
    final p = openLibrary(LoadJob(base, o))!.$1;
    expect(p.byKind['movie'], hasLength(50));
    final f = File('$base.lib');
    f.writeAsBytesSync(f.readAsBytesSync().sublist(0, 900));
    expect(readLibrary(f.path, key: o.key), isNull);
    expect(openLibrary(LoadJob(base, o))!.$1.byKind['movie'], hasLength(50));
    File('$base.raw').writeAsStringSync('n’importe quoi');
    f.deleteSync();
    expect(openLibrary(LoadJob(base, o)), isNull);
  });

  test('cache des versions précédentes : repris, puis remplacé', () {
    final base = '${dir.path}/abc';
    File('$base.json').writeAsStringSync(
        '{"v":2,"info":"ancien"}\n${[for (final i in _raw(films: 20)) jsonEncode(i.toJson())].join('\n')}\n');
    final (p, _) = openLibrary(const LoadJob('', LibOptions()).at(base))!;
    expect(p.info, 'ancien');
    expect(p.byKind['movie'], hasLength(20));
    expect(p.byKind['series']!.single.episodes!['1']!.single.name, 'Pilote');
    expect(File('$base.json').existsSync(), isFalse);
    expect(File('$base.raw').existsSync(), isTrue);
  });

  test('une affiche changée par le fournisseur est bien une nouveauté', () {
    final a = _raw(films: 3), b = _raw(films: 3);
    expect(libFingerprint(a), libFingerprint(b));
    b[4] = Item.make(b[4].name, b[4].url, group: b[4].group, kind: 'movie', logo: 'http://i/nouvelle.jpg', rating: b[4].rating, added: b[4].added);
    expect(libFingerprint(a), isNot(libFingerprint(b)));
  });

  test('liste M3U inchangée sur le serveur : rien n’est retéléchargé (304)', () async {
    var sent = 0, asked = 0;
    final srv = await HttpServer.bind('127.0.0.1', 0);
    srv.listen((r) {
      asked++;
      if (r.headers.value('if-none-match') == '"v1"') {
        r.response.statusCode = 304;
      } else {
        sent++;
        r.response.headers.set('etag', '"v1"');
        r.response.write('#EXTM3U\n#EXTINF:-1 group-title="A",Film (2020)\nhttp://x/1.mkv\n');
      }
      r.response.close();
    });
    final src = <String, dynamic>{'id': 'm', 'type': 'm3u', 'url': 'http://127.0.0.1:${srv.port}/l.m3u'};
    Map<String, dynamic> args(String fp) => {'src': src, 'job': LoadJob('${dir.path}/m', const LibOptions()), 'oldFp': fp};
    final r1 = await refreshWorker(args(''));
    src.addAll(r1.patch);
    final r2 = await refreshWorker(args(r1.fp));
    expect((sent, asked, r2.prep), (1, 2, null));
    // adresse modifiée : on ne se fie plus à l'ancien repère
    src['url'] = '${src['url']}?autre';
    await refreshWorker(args(r1.fp));
    expect(sent, 2);
    await srv.close(force: true);
  });

  test('relance : premières pages prêtes dès l’ouverture, favoris compris, puis liste complète', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (c) async => dir.path);
    SharedPreferences.setMockInitialValues({});
    final list = File('${dir.path}/l.m3u')
      ..writeAsStringSync('#EXTM3U\n${[for (var i = 0; i < 3000; i++) '#EXTINF:-1 group-title="G${i % 9}",Film $i (2020)\nhttp://x/$i.mkv'].join('\n')}\n');
    Future<void> until(bool Function() ok) async {
      for (var i = 0; i < 400 && !ok(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      expect(ok(), isTrue);
    }

    final a = AppState();
    await a.init();
    a.addSource({'id': 'm', 'type': 'm3u', 'name': 'L', 'url': list.path});
    await until(() => a.items.length == 3000 && !a.loading);
    a.toggleFavorite('http://x/1234.mkv');
    await a.setSource('m', force: true);
    a.save(now: true);
    a.dispose();

    final b = AppState();
    await b.init();
    expect(b.partial, isTrue);
    expect(b.recent('movie', 40), hasLength(40));
    expect(b.categories('movie'), hasLength(9));
    final show = b.showVersion, first = b.recent('movie', 40).map((e) => e.url).toList();
    await until(() => !b.loading);
    expect(b.partial, isFalse);
    expect(b.items, hasLength(3000));
    expect(b.showVersion, show, reason: 'la liste complète ne doit rien remélanger');
    expect(b.recent('movie', 40).map((e) => e.url), first);
    expect(b.isFav('http://x/1234.mkv'), isTrue);
    b.dispose();
  });

  test('analyse M3U puis cache : flux regroupés gardés', () {
    final its = parseM3u('#EXTM3U\n#EXTINF:-1 group-title="FR",FR: TF1 HD\nhttp://x/1.ts\n#EXTINF:-1 group-title="FR",FR: TF1 4K\nhttp://x/2.ts\n');
    final p = prepareLibrary((its, false, const {}, true));
    writeLibrary('${dir.path}/x.lib', p);
    final it = readLibrary('${dir.path}/x.lib')!.items.single;
    expect(it.qlabels, p.items.single.qlabels);
    expect(listEquals([for (final v in it.variants) v.url], [for (final v in p.items.single.variants) v.url]), isTrue);
  });
}

extension on LoadJob {
  LoadJob at(String base) => LoadJob(base, opts);
}
