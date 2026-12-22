// Parcours complet d'une interface à la télécommande, réglée comme sur une vraie TV (interface réduite) :
// aucune rangée ni aucune case sautée, dans les deux sens, touche par touche ou maintenue.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/core/store.dart';
import 'package:iptv_player/core/text.dart';
import 'package:iptv_player/main.dart';
import 'package:iptv_player/ui/focus_scroll.dart';
import 'package:iptv_player/ui/pages.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../fonts.dart';
import '../cleanup.dart';

const kDown = LogicalKeyboardKey.arrowDown, kUp = LogicalKeyboardKey.arrowUp;
const kLeft = LogicalKeyboardKey.arrowLeft, kRight = LogicalKeyboardKey.arrowRight;

String playlist({int movies = 400, int series = 200}) {
  final b = StringBuffer('#EXTM3U\n');
  for (var i = 0; i < 60; i++) {
    b.writeln('#EXTINF:-1 group-title="FR | ${['INFO', 'SPORT', 'CINE'][i % 3]}",FR: Chaine $i\nhttp://x/live/$i.ts');
  }
  for (var i = 0; i < movies; i++) {
    // un tiers sans affiche, comme dans les vraies listes
    b.writeln('#EXTINF:-1 tvg-logo="${i % 3 == 0 ? '' : 'http://img.test/f$i.png'}" group-title="VOD| GENRE ${i % 23}",'
        'Film numéro $i (2024)\nhttp://x/movie/${100 + i}.mkv');
  }
  for (var i = 0; i < series; i++) {
    b.writeln('#EXTINF:-1 tvg-logo="http://img.test/s$i.png" group-title="SERIES ${i % 11}",Série $i S01 E01\nhttp://x/series/${1200 + i}.mkv');
  }
  return b.toString();
}

/// Application chargée avec une liste, une TV et des listes TMDB déjà connues (aucune requête).
class TvBench {
  late Directory dir;
  late AppState s;

  Future<void> setUp({int movies = 400, bool warm = true}) async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadFonts();
    dir = await Directory.systemTemp.createTemp('nav');
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (c) async => dir.path);
    s = AppState();
    await s.init();
    s.sys.isTv = true;
    final f = File('${dir.path}/l.m3u')..writeAsStringSync(playlist(movies: movies));
    s.addSource({'id': 'a', 'type': 'm3u', 'name': 'T', 'url': f.path});
    for (var i = 0; i < 300 && (s.items.isEmpty || s.loading); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    final y = DateTime.now().year;
    for (final tk in ['movie', 'tv']) {
      final k = tk == 'movie' ? 'movie' : 'series';
      final res = [
        for (final i in s.byKind[k]!.take(30)) {'kind': k, 'title': i.title, 'year': '', 'poster': '', 'backdrop': ''},
      ];
      for (final n in ['trend3-$tk', 'hits-$tk-$y', 'month-$tk']) {
        await s.tmdbList(n, (a, b) async => res);
      }
      await s.tmdbList('providers-$tk', (a, b) async => [{'id': 8, 'logo': ''}]);
    }
    // fiches complètes (résumé, distribution) : les portraits sont là, comme sur la TV
    for (final k in ['movie', 'series']) {
      final shown = {...s.recent(k, 60), ...s.newestFirst(k).take(60), ...s.topRated(k).take(60), ...s.byKind[k]!.take(60)};
      for (final it in shown) {
        final n = shown.length % 5 + it.title.length % 9; // de 3 à 12 personnes selon le titre
        final key = 'v3|$k|${s.currentSource?['id']}|${it.url}|${s.lang}|${s.tmdbKey.isNotEmpty}';
        File('${dir.path}/meta/${fnv(key)}.json').writeAsStringSync(jsonEncode({
          'kind': k, 'title': it.title, 'year': '2024', 'overview': 'Un résumé de quelques lignes pour ce titre. ' * 6,
          'genres': ['Drame'], 'rating': 7.8, 'runtime': 112, 'backdrop': '', 'poster': '', 'trailer': 'https://x/v',
          'cast': [for (var j = 0; j < 3 + n; j++) {'name': 'Prénom Nom $j', 'role': 'Rôle $j', 'photo': '', 'tmdb_id': j + 1}],
          if (k == 'series')
            'seasons': [
              for (var sn = 1; sn <= 3; sn++)
                {'number': sn, 'name': 'Saison $sn', 'episodes': [
                  for (var e = 1; e <= 8; e++) {'num': e, 'name': 'Épisode $e', 'url': '${it.url}?$sn-$e', 'plot': 'Résumé.', 'opts': <String>[]},
                ]},
            ],
        }));
        if (warm) await s.meta(it);
      }
    }
    await s.tmdbList('people', (a, b) async => [for (var i = 0; i < 20; i++) {'name': 'Acteur $i', 'photo': '', 'tmdb_id': i + 1}]);
  }

  Future<void> tearDown() async {
    s.dispose();
    await wipe(dir);
  }
}

Future<void> settle(WidgetTester t, [int ms = 400]) async {
  for (var i = 0; i < ms ~/ 50; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

Future<void> press(WidgetTester t, LogicalKeyboardKey k, {int ms = 300}) async {
  await t.sendKeyEvent(k);
  await settle(t, ms);
}

Future<void> openApp(WidgetTester t, AppState s, String style, String page) async {
  t.view.physicalSize = const Size(1920, 1080);
  t.view.devicePixelRatio = 2; // 960 × 540 : une TV Android
  addTearDown(t.view.reset);
  s.setSetting('ui_style', style);
  await t.pumpWidget(IptvApp(state: s));
  await settle(t);
  t.widget<RootNav>(find.byType(RootNav)).nav.go(page);
  await settle(t);
}

Future<void> closeApp(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 200)); // laisse expirer les nouvelles tentatives d'images
}

FocusNode get focus => FocusManager.instance.primaryFocus!;

String labelOf(Element root) {
  String? r;
  void visit(Element e) {
    if (r != null) return;
    final w = e.widget;
    if (w is Text && (w.data ?? '').isNotEmpty) {
      r = w.data;
      return;
    }
    e.visitChildren(visit);
  }

  root.visitChildren(visit);
  return r ?? '?';
}

/// Tous les textes d'une case.
Set<String> labelsOf(Element root) {
  final out = <String>{};
  void visit(Element e) {
    if (e.widget case Text(:final String data)) out.add(data);
    e.visitChildren(visit);
  }

  root.visitChildren(visit);
  return out;
}

/// Rangée où se trouve la sélection : son identifiant, vide si la case n'est pas dans une rangée.
String sectionId([FocusNode? n]) {
  var id = '';
  (n ?? focus).context?.visitAncestorElements((e) {
    if (e.widget case final FocusSection s) {
      id = s.id;
      return false;
    }
    return true;
  });
  return id;
}

ScrollPosition pageOf(WidgetTester t) => t
    .stateList<ScrollableState>(find.byType(Scrollable))
    .where((e) => e.position.axis == Axis.vertical && (e.context.findRenderObject()! as RenderBox).size.width > 500)
    .first
    .position;

/// Toutes les rangées de la page, de haut en bas (la page est déroulée en entier).
Future<List<String>> allSections(WidgetTester t) async {
  final out = <String>[];
  for (;;) {
    final l = [
      for (final e in find.byType(FocusSection).evaluate())
        if (screenRect(e.renderObject) case final r?) (r.top, (e.widget as FocusSection).id),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    for (final x in l) {
      if (!out.contains(x.$2)) out.add(x.$2);
    }
    final p = pageOf(t);
    if (p.pixels >= p.maxScrollExtent) break;
    p.jumpTo((p.pixels + 200).clamp(0, p.maxScrollExtent).toDouble());
    await settle(t, 100);
  }
  pageOf(t).jumpTo(0);
  await settle(t);
  return out;
}

/// Sélectionne la case la plus haute de la page (pas du menu).
Future<void> focusTop(WidgetTester t) async {
  final nodes = [
    for (final n in FocusManager.instance.rootScope.traversalDescendants)
      if (n.canRequestFocus && sectionId(n).isNotEmpty) n,
  ]..sort((a, b) => a.rect.top.compareTo(b.rect.top));
  nodes.first.requestFocus();
  await settle(t);
}

bool fullyVisible(WidgetTester t) {
  final r = focus.rect;
  final v = t.view.physicalSize / t.view.devicePixelRatio;
  return r.left >= -.5 && r.top >= -.5 && r.right <= v.width + .5 && r.bottom <= v.height + .5;
}

void navigationTests(String style) {
  final bench = TvBench();
  setUpAll(bench.setUp);
  tearDownAll(bench.tearDown);

  for (final page in ['home', 'movie', 'series', 'live']) {
    // la grille de Mosaïque (Films, Séries) a son propre test
    final grid = style == 'mosaic' && page != 'live';

    testWidgets('$style · $page : chaque rangée, dans les deux sens', (t) async {
      await openApp(t, bench.s, style, page);
      final all = await allSections(t);
      expect(all.length, grid ? greaterThan(0) : greaterThan(4));
      if (grid) all.removeWhere((e) => e.contains('acteurs')); // tout en bas de la grille
      if (all.isEmpty) return closeApp(t);
      await focusTop(t);
      final down = <String>[sectionId()];
      for (var i = 0; i < 60 && down.last != all.last; i++) {
        final before = focus;
        await press(t, kDown);
        expect(identical(before, focus), false, reason: 'bloqué dans « ${sectionId()} »');
        expect(fullyVisible(t), true, reason: 'case coupée dans « ${sectionId()} » : ${focus.rect}');
        final id = sectionId();
        if (id.isNotEmpty && id != down.last) down.add(id);
      }
      expect(down, all);
      final up = <String>[sectionId()];
      for (var i = 0; i < 60 && up.last != all.first; i++) {
        await press(t, kUp);
        final id = sectionId();
        if (id.isNotEmpty && id != up.last) up.add(id);
      }
      expect(up, all.reversed.toList());
      await closeApp(t);
    });

    testWidgets('$style · $page : flèche bas maintenue, sans saut', (t) async {
      await openApp(t, bench.s, style, page);
      final all = await allSections(t);
      if (grid) all.removeWhere((e) => e.contains('acteurs'));
      if (all.isEmpty) return closeApp(t);
      await focusTop(t);
      final down = <String>[sectionId()];
      await t.sendKeyDownEvent(kDown);
      for (var i = 0; i < 400 && down.last != all.last; i++) {
        await t.pump(const Duration(milliseconds: 50));
        final id = sectionId();
        if (id.isNotEmpty && id != down.last) down.add(id);
        await t.sendKeyRepeatEvent(kDown);
      }
      await t.sendKeyUpEvent(kDown);
      expect(down, all);
      await closeApp(t);
    });
  }

  testWidgets('$style : chaque case d’une rangée, puis retour, et la rangée retrouve sa case', (t) async {
    await openApp(t, bench.s, style, 'home');
    await focusTop(t);
    for (var i = 0; i < 12 && !sectionId().contains('par genre'); i++) {
      await press(t, kDown);
    }
    final id = sectionId();
    expect(id, contains('par genre'));
    String here() => labelOf(focus.context! as Element);
    for (var i = 0; i < 40 && !here().contains('par catégories'); i++) {
      await press(t, kLeft, ms: 100);
    }
    expect(sectionId(), id);
    final seen = <String>[here()];
    for (var i = 0; i < 60 && seen.last != 'Voir tout'; i++) {
      await press(t, kRight, ms: 100);
      expect(sectionId(), id, reason: 'sortie de la rangée après ${seen.last}');
      seen.add(here());
    }
    // case « par catégories », un titre par genre, puis « Voir tout »
    final kind = id.contains('Films') ? 'movie' : 'series';
    expect(seen, [for (final c in bench.s.categories(kind, limit: 80, special: true)) c.name, 'Voir tout']);
    final last = focus;
    await press(t, kRight);
    if (style == 'mosaic') await press(t, kLeft); // la fiche à droite, puis retour où l'on était
    expect(identical(focus, last), true, reason: 'fin de rangée : la sélection ne part pas ailleurs');
    await press(t, kLeft);
    await press(t, kLeft);
    final kept = here();
    await press(t, kDown);
    expect(sectionId(), isNot(id));
    await press(t, kUp);
    expect(sectionId(), id);
    expect(here(), kept, reason: 'la rangée retrouve la case quittée');
    await closeApp(t);
  });

  testWidgets('$style : la sélection survit à une actualisation des données', (t) async {
    await openApp(t, bench.s, style, 'movie');
    await focusTop(t);
    await press(t, kDown);
    await press(t, kDown);
    final id = sectionId();
    bench.s.libVersion++;
    bench.s.touch();
    await settle(t, 600);
    expect(focus, isNot(isA<FocusScopeNode>()), reason: 'sélection perdue');
    expect(sectionId(), id);
    await closeApp(t);
  });
}
