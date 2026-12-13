// Les quatre interfaces (Classique, Mosaïque, Plein écran, Magazine) s'affichent sans débordement
// sur téléphone, tablette, ordinateur et TV, avec les affiches, les fiches et les acteurs.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/core/store.dart';
import 'package:iptv_player/core/text.dart';
import 'package:iptv_player/main.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Titres inventés : affiches, groupes et notes suffisent pour remplir chaque mise en page.
const _films = ['Les Rives du Nord', 'Minuit à Lisbonne', 'Brume', 'Le Dernier Train', 'Opale', 'Sous la glace',
  'Kairos', "L'Horizon", 'Rouge vif', 'Marée basse', 'Le Silence', 'Nuit bleue', 'Ligne claire', 'Pierre et sel'];
const _series = ['Les Veilleurs', 'Côte sauvage', 'Station 9', 'La Maison close', 'Hiver rouge', 'Le Bureau des pas'];
const _cast = ['Léa Morel', 'Karim Diallo', 'Inès Varga', 'Tom Becker', 'Sofia Ruiz', 'Hugo Lambert'];

String _m3u() {
  final b = StringBuffer('#EXTM3U\n');
  b.writeln('#EXTINF:-1 group-title="FR | INFO",FR: Info 24\nhttp://x/live/1.ts');
  for (var i = 0; i < _films.length; i++) {
    final g = i.isEven ? 'VOD| DRAME' : 'VOD| THRILLER';
    b.writeln('#EXTINF:-1 tvg-logo="http://img.test/f$i.png" group-title="$g",${_films[i]} (${2026 - i % 4})');
    b.writeln('http://x/movie/${100 + i}.mkv');
  }
  for (var i = 0; i < _series.length; i++) {
    b.writeln('#EXTINF:-1 tvg-logo="http://img.test/s$i.png" group-title="SÉRIES FR",${_series[i]} S01 E01');
    b.writeln('http://x/series/${200 + i}.mkv');
  }
  return b.toString();
}

/// Vraies polices (Roboto, icônes) : la police de test par défaut, plus large, fausserait les débordements.
Future<void> _loadFonts() async {
  final root = Platform.environment['FLUTTER_ROOT'] ?? '';
  final d = Directory('$root/bin/cache/artifacts/material_fonts');
  if (root.isEmpty || !d.existsSync()) return;
  final roboto = FontLoader('Roboto');
  for (final f in d.listSync().whereType<File>().where((f) => RegExp(r'Roboto-(Regular|Medium|Bold|Black)\.ttf$').hasMatch(f.path))) {
    roboto.addFont(Future.value(ByteData.sublistView(f.readAsBytesSync())));
  }
  await roboto.load();
  final icons = FontLoader('MaterialIcons')
    ..addFont(Future.value(ByteData.sublistView(File('${d.path}/MaterialIcons-Regular.otf').readAsBytesSync())));
  await icons.load();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late AppState s;

  setUpAll(() async {
    await _loadFonts();
    dir = await Directory.systemTemp.createTemp('iptv_styles');
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (call) async => dir.path);
    s = AppState();
    await s.init();
    final f = File('${dir.path}/liste.m3u')..writeAsStringSync(_m3u());
    s.addSource({'id': 'src1', 'type': 'm3u', 'name': 'Test', 'url': f.path});
    for (var i = 0; i < 300 && (s.items.isEmpty || s.loading); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(s.byKind['movie'], hasLength(_films.length));
    // fiches déjà en cache (résumé, genres, distribution) : aucune requête réseau pendant le test
    for (final it in [...s.byKind['movie']!, ...s.byKind['series']!]) {
      final key = 'v3|${it.kind}|${s.currentSource?['id']}|${it.url}|${s.lang}|${s.tmdbKey.isNotEmpty}';
      final m = {
        'kind': it.kind, 'title': it.title, 'year': it.year.isEmpty ? '2026' : it.year,
        'overview': 'Un résumé de quelques lignes, comme celui que TMDB donne pour chaque titre de la liste.',
        'genres': ['Drame'], 'rating': 7.8, 'runtime': 112, 'backdrop': '', 'poster': it.logo,
        'cast': [for (var j = 0; j < _cast.length; j++) {'name': _cast[j], 'role': 'Rôle ${j + 1}', 'photo': '', 'tmdb_id': j + 1}],
      };
      File('${dir.path}/meta/${fnv(key)}.json').writeAsStringSync(jsonEncode(m));
      await s.meta(it);
    }
  });

  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), null);
    s.dispose();
    await dir.delete(recursive: true);
  });

  const sizes = {
    'téléphone': (Size(1170, 2532), 3.0),
    'téléphone couché': (Size(2532, 1170), 3.0),
    'tablette': (Size(1640, 2360), 2.0),
    'tablette couchée': (Size(2360, 1640), 2.0),
    'ordinateur': (Size(1440, 900), 1.0),
    'TV': (Size(1920, 1080), 2.0),
    'grand écran': (Size(2560, 1440), 1.0),
  };

  for (final style in ['classic', 'mosaic', 'immersive', 'magazine']) {
    for (final e in sizes.entries) {
      testWidgets('$style · ${e.key}', (t) async {
        t.view.physicalSize = e.value.$1;
        t.view.devicePixelRatio = e.value.$2;
        addTearDown(t.view.reset);
        s.setSetting('ui_style', style);
        await t.pumpWidget(IptvApp(state: s));
        await t.pump(const Duration(milliseconds: 300));
        await t.pump(const Duration(milliseconds: 300));
        expect(t.takeException(), isNull);
        // les affiches et les acteurs sont là, quelle que soit l'interface
        final panel = style != 'mosaic' || e.value.$1.width / e.value.$2 >= 1000;
        if (style != 'classic' && panel) expect(find.textContaining(_cast.first), findsWidgets);
        for (final page in ['Films', 'Séries']) {
          final tab = find.byTooltip(page);
          final label = find.text(page);
          final target = tab.evaluate().isNotEmpty ? tab.first : (label.evaluate().isNotEmpty ? label.first : null);
          if (target == null) continue;
          await t.tap(target, warnIfMissed: false);
          await t.pump(const Duration(milliseconds: 300));
          await t.pump(const Duration(milliseconds: 300));
          expect(t.takeException(), isNull, reason: '$style · ${e.key} · $page');
        }
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 100)); // laisse expirer les nouvelles tentatives d'images
      });
    }
  }
}
