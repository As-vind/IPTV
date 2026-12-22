// État global de l'application, de bout en bout : démarrage, liste M3U locale, favoris, reprise, recherche,
// catégories, profils, sauvegarde / restauration, arrêt.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/core/models.dart';
import 'package:iptv_player/core/store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'cleanup.dart';

const _m3u = '''#EXTM3U url-tvg="http://epg.example/guide.xml"
#EXTINF:-1 tvg-id="tf1.fr" group-title="FR | GÉNÉRALISTES",FR: TF1 HD
http://x/live/1.ts
#EXTINF:-1 group-title="FR | GÉNÉRALISTES",FR: TF1 SD
http://x/live/2.ts
#EXTINF:-1 group-title="FR | INFO",FR: BFM TV
http://x/live/3.ts
#EXTINF:-1 group-title="VOD| ACTION",Inception (2010)
http://x/movie/10.mkv
#EXTINF:-1 group-title="VOD| ACTION",Dune (2021)
http://x/movie/11.mkv
#EXTINF:-1 group-title="SÉRIES FR",Lupin S01 E01
http://x/series/20.mkv
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('iptv_state');
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (call) async => dir.path);
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), null);
    await wipe(dir);
  });

  Future<AppState> started() async {
    final s = AppState();
    await s.init();
    return s;
  }

  Future<void> until(bool Function() ok) async {
    for (var i = 0; i < 200 && !ok(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(ok(), isTrue);
  }

  test('démarrage, liste locale, bibliothèque, favoris, reprise et recherche', () async {
    final s = await started();
    expect(s.profiles, hasLength(1));
    expect(s.profile, isNotNull);
    expect(s.pset['dedupe'], isTrue);
    expect(RegExp(r'^\d{6}$').hasMatch('${(s.cfg['admin'] as Map)['pin']}'), isTrue);

    final f = File('${dir.path}/liste.m3u')..writeAsStringSync(_m3u);
    s.addSource({'id': 'src1', 'type': 'm3u', 'name': 'Test', 'url': f.path});
    await until(() => s.items.isNotEmpty && !s.loading);
    expect(s.currentSource?['id'], 'src1');

    // les deux TF1 (HD / SD) regroupées
    final live = s.byKind['live']!;
    expect(live, hasLength(2));
    final tf1 = live.firstWhere((i) => i.title == 'TF1');
    expect(tf1.qlabels, 'HD · SD');
    expect(s.byKind['movie'], hasLength(2));
    expect(s.byKind['series'], hasLength(1));

    expect(s.search('incep', 'movie').single.title, 'Inception');
    expect(s.search('2021', 'movie').single.title, 'Dune');
    expect(s.search('', 'movie'), isEmpty);
    expect(s.matchTitle('movie', 'Dune', '', '2021')?.year, '2021');
    expect(s.matchTitle('movie', 'Absent'), isNull);
    expect(s.categories('live').map((c) => c.name), containsAll(['Généralistes', 'Info']));
    expect(s.categories('live'), same(s.categories('live'))); // mémorisé
    expect(s.recent('movie', 1), hasLength(1));

    s.toggleFavorite(tf1.url);
    expect(s.isFav(tf1.url), isTrue);
    expect(s.trendingChannels(5).first.url, tf1.url);
    s.toggleFavorite(tf1.url);
    expect(s.isFav(tf1.url), isFalse);

    final movie = PlayItem.of(s.byKind['movie']!.first);
    s.saveProgress(movie, 60000, 600000);
    s.noteLive(PlayItem.of(tf1));

    // catégorie masquée : retirée de la bibliothèque
    s.setHiddenGroups(['FR | INFO'], null);
    await until(() => s.byKind['live']!.length == 1);

    // réglage refusé / accepté
    expect(() => s.setSetting('quality', '16k'), throwsFormatException);
    expect(s.setSetting('quality', 'hd'), 'hd');

    final backup = s.backupData();
    expect(backup['_backup'], isA<Map>());
    expect(backup.containsKey('stream_stats'), isFalse);
    expect((backup['sources'] as List).single['id'], 'src1');

    s.log('ligne de test');
    expect(s.appLog.last, endsWith('ligne de test'));
    expect(File('${dir.path}/journal.log').readAsStringSync(), contains('ligne de test'));

    await s.deleteSource('src1');
    expect(s.sources, isEmpty);
    expect(s.items, isEmpty);

    await s.restore(backup);
    await until(() => s.items.isNotEmpty && !s.loading);
    expect(s.sources.single['id'], 'src1');
    expect(() => s.restore({'x': 1}), throwsFormatException);

    s.resetSettings();
    expect(s.pset['quality'], 'auto');
    s.dispose();
    // la configuration a bien été enregistrée
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('config'), contains('src1'));
  });

  test('redémarrage : liste rouverte depuis le cache, configuration relue', () async {
    final f = File('${dir.path}/liste.m3u')..writeAsStringSync(_m3u);
    final a = await started();
    a.addSource({'id': 'src1', 'type': 'm3u', 'name': 'Test', 'url': f.path});
    await until(() => a.items.isNotEmpty && !a.loading);
    a.save(now: true);
    a.dispose();
    f.deleteSync(); // le cache suffit
    final b = await started();
    await until(() => b.items.isNotEmpty && !b.loading);
    expect(b.byKind['movie'], hasLength(2));
    b.dispose();
  });

  test('liste M3U déposée ou ouverte avec l’application (ordinateur)', () async {
    final s = await started();
    final f = File('${dir.path}/Ma TV.m3u')..writeAsStringSync(_m3u);
    expect(await s.importPlaylistFile(f.path), 'Ma TV');
    final src = s.sources.single;
    expect(src['type'], 'm3u');
    expect(src['file'], 'Ma TV.m3u');
    // copie gardée dans le dossier de l'application : l'original peut être supprimé
    f.deleteSync();
    expect(File('${src['url']}').existsSync(), isTrue);
    await until(() => s.items.isNotEmpty && !s.loading);
    final bad = File('${dir.path}/notes.txt')..writeAsStringSync('rien à voir');
    await expectLater(s.importPlaylistFile(bad.path), throwsA(isA<FormatException>()));
    expect(s.sources, hasLength(1));
  });

  test('reprise de la configuration de l’ancienne version Windows', () async {
    final s = await started();
    final oldDir = Directory('${dir.path}/IPTVPlayer/playlists')..createSync(recursive: true);
    final pl = File('${oldDir.path}/abc.m3u')..writeAsStringSync(_m3u);
    final cfg = File('${dir.path}/IPTVPlayer/config.json')
      ..writeAsStringSync(jsonEncode({
        'sources': [
          {'id': 'abc', 'type': 'm3u', 'name': 'Liste PC', 'url': pl.path, 'file': 'liste.m3u'},
          {'id': 'x1', 'type': 'xtream', 'name': 'Xtream', 'server': 'http://srv', 'user': 'u', 'password': 'p'},
        ],
        'profiles': [
          {'id': 'p1', 'name': 'Papa', 'color': '#3b82f6', 'emoji': '🦊', 'kids': false, 'pin': ''}
        ],
        'pdata': {
          'p1': {'favorites': ['http://x/live/1.ts'], 'progress': {}}
        },
        'stream_stats': {'u': 1},
        'admin': {'pin': '000000'},
      }));
    expect(await s.importOldConfig(cfg), isTrue);
    expect(s.sources.map((e) => e['id']), ['abc', 'x1']);
    expect((s.cfg['profiles'] as List).single['name'], 'Papa');
    expect(s.cfg.containsKey('stream_stats'), isFalse);
    expect(s.cfg.containsKey('admin'), isFalse);
    // la liste copiée par l'ancienne version est recopiée dans le dossier de la nouvelle
    final url = '${s.sources.first['url']}';
    expect(url, isNot(pl.path));
    expect(File(url).readAsStringSync(), _m3u);
    expect(await s.importOldConfig(File('${dir.path}/absent.json')), isFalse);
  });

  test('fond d’écran : intégré, image personnelle, retour au thème', () async {
    final s = await started();
    expect(s.wallpaper, 'none');
    s.setSetting('wallpaper', 'nuit');
    expect(s.wallpaper, 'nuit');
    await s.setCustomWallpaper([1, 2, 3, 4], 'vacances.PNG');
    expect(s.wallpaper, 'custom');
    final first = s.customWallpaper;
    expect(first, endsWith('.png'));
    expect(File(first).existsSync(), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await s.setCustomWallpaper([5, 6], 'plage.jpg');
    expect(File(first).existsSync(), isFalse, reason: 'l’ancienne image est supprimée');
    expect(File(s.customWallpaper).readAsBytesSync(), [5, 6]);
    expect(() => s.setSetting('wallpaper', 'inconnu'), throwsFormatException);
    s.setSetting('wallpaper', 'none');
    expect(s.wallpaper, 'none');
  });
}
