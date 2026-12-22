// Identifiants : absents de la configuration enregistrée, comptes existants repris, jamais perdus si le coffre échoue.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/core/store.dart';
import 'package:iptv_player/core/vault.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'cleanup.dart';

class _Mem extends Vault {
  String? text;
  bool broken;
  _Mem({this.broken = false});
  @override
  Future<Map<String, dynamic>?> read() async {
    if (broken) throw const FileSystemException('coffre');
    return text == null ? null : Map<String, dynamic>.from(jsonDecode(text!) as Map);
  }

  @override
  Future<bool> write(Map<String, dynamic> d) async {
    if (broken) return false;
    text = jsonEncode(d);
    return true;
  }
}

const _old = {
  'sources': [
    {'id': 'x', 'type': 'xtream', 'name': 'Xt', 'server': 'http://127.0.0.1:9', 'user': 'bob', 'password': 'S3cret!', 'updated_ts': 4000000000},
    {'id': 'm', 'type': 'm3u', 'name': 'M3', 'url': 'http://127.0.0.1:9/get.php?username=ann&password=Mdp99&type=m3u'},
    {'id': 'j', 'type': 'jellyfin', 'name': 'Jf', 'server': 'http://127.0.0.1:9', 'user': 'a', 'password': 'Jell77', 'token': 'tok123', 'uid': 'u'},
  ],
  'tmdb_key': 'cleperso42',
  'profiles': [{'id': 'p1', 'name': 'Moi', 'color': 1, 'kids': false, 'pin': ''}],
  'pdata': {
    'p1': {
      'favorites': ['http://127.0.0.1:9/movie/bob/S3cret!/7.mkv', 'http://127.0.0.1:9/movie/ann/Mdp99/8.mkv', 'http://127.0.0.1:9/Videos/q/stream?static=true&api_key=tok123'],
    },
  },
};
const _words = ['S3cret', 'Mdp99', 'Jell77', 'tok123', 'cleperso42'];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('vault');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (c) async => dir.path);
    SharedPreferences.setMockInitialValues({'config': jsonEncode(_old)});
  });
  tearDown(() async {
    AppState.vault = const Vault();
    await wipe(dir);
  });

  Future<String> saved() async => (await SharedPreferences.getInstance()).getString('config')!;
  Future<AppState> open() async {
    final s = AppState();
    await s.init();
    return s;
  }

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 120));

  test('comptes existants repris, puis plus aucun identifiant dans la configuration', () async {
    final v = _Mem();
    AppState.vault = v;
    File('${dir.path}/sauvegardes/config-20261201.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode(_old));
    final a = await open();
    a.save(now: true);
    await settle();
    for (final t in [await saved(), File('${dir.path}/sauvegardes/config-20261201.json').readAsStringSync()]) {
      for (final w in _words) {
        expect(t, isNot(contains(w)));
      }
    }
    expect(v.text, contains('S3cret!'));
    a.dispose();

    final b = await open();
    expect([for (final x in b.sources) x['password'] ?? x['url']], ['S3cret!', _old['sources'].at(1)['url'], 'Jell77']);
    expect(b.localSources.single['token'], 'tok123');
    expect(b.favorites, containsAll(((_old['pdata'] as Map)['p1'] as Map)['favorites'] as List));
    expect(b.userTmdbKey, 'cleperso42');
    // sauvegarde automatique : restaurable, identifiants compris
    await b.restore(Map<String, dynamic>.from(
        jsonDecode(File('${dir.path}/sauvegardes/config-20261201.json').readAsStringSync()) as Map));
    expect(b.sources.first['password'], 'S3cret!');
    // sauvegarde faite à la main, à emporter sur un autre appareil : complète
    expect(jsonEncode(b.backupData()), contains('S3cret!'));
    b.dispose();
  });

  test('configuration illisible ou absente : reprise de la dernière sauvegarde automatique', () async {
    for (final broken in <String?>['{"sources":[', null]) {
      AppState.vault = _Mem();
      SharedPreferences.setMockInitialValues({if (broken != null) 'config': broken});
      for (final (day, text) in [('20261220', jsonEncode({..._old, 'sources': <Object>[]})), ('20261221', jsonEncode(_old)), ('20261222', 'abîmée')]) {
        File('${dir.path}/sauvegardes/config-$day.json')
          ..createSync(recursive: true)
          ..writeAsStringSync(text);
      }
      final a = await open();
      expect(a.sources.length, 3, reason: 'configuration : $broken');
      expect(a.sources.first['password'], 'S3cret!');
      a.dispose();
      await settle();
    }
  });

  test('sources supprimées par la personne : elles ne reviennent pas', () async {
    AppState.vault = _Mem();
    SharedPreferences.setMockInitialValues({'config': jsonEncode({..._old, 'sources': <Object>[]})});
    File('${dir.path}/sauvegardes/config-20261221.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode(_old));
    final a = await open();
    expect(a.sources, isEmpty);
    a.dispose();
  });

  test('coffre absent : rien n’est perdu', () async {
    AppState.vault = _Mem(broken: true);
    final a = await open();
    a.save(now: true);
    await settle();
    expect(await saved(), contains('S3cret!'));
    a.dispose();
    final b = await open();
    expect(b.sources.first['password'], 'S3cret!');
    b.dispose();
  });

  test('coffre vidé par l’appareil : message clair, et tout revient après une nouvelle saisie', () async {
    final v = _Mem();
    AppState.vault = v;
    final a = await open();
    a.save(now: true);
    await settle();
    a.dispose();
    v.text = null;
    final b = await open();
    expect(b.sources.first['password'], isNull);
    expect(b.error, contains('mot de passe'));
    expect(b.favorites.any((u) => u.contains('S3cret!')), isFalse);
    b.updateSource(b.sources.first, {'id': 'x', 'type': 'xtream', 'name': 'Xt', 'server': 'http://127.0.0.1:9', 'user': 'bob', 'password': 'S3cret!'});
    expect(b.favorites, contains('http://127.0.0.1:9/movie/bob/S3cret!/7.mkv'));
    b.dispose();
  });

  test('mot de passe changé : favoris et reprises suivent ; le journal ne montre rien', () async {
    AppState.vault = _Mem();
    final a = await open();
    a.updateSource(a.sources.first, {'id': 'x', 'type': 'xtream', 'name': 'Xt', 'server': 'http://127.0.0.1:9', 'user': 'bob', 'password': 'Neuf55'});
    expect(a.favorites, contains('http://127.0.0.1:9/movie/bob/Neuf55/7.mkv'));
    a.log('échec http://127.0.0.1:9/movie/bob/Neuf55/7.mkv');
    expect(a.appLog.last, isNot(contains('Neuf55')));
    await settle();
    a.dispose();
  });
}

extension on Object? {
  Map at(int i) => (this as List)[i] as Map;
}
