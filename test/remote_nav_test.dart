// Navigation à la télécommande dans les quatre interfaces (TV 960 × 540) : la sélection ne saute pas,
// rien ne reste coupé, le menu et les genres sont toujours accessibles.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/core/store.dart';
import 'package:iptv_player/core/text.dart';
import 'package:iptv_player/main.dart';
import 'package:iptv_player/ui/browse.dart';
import 'package:iptv_player/ui/scope.dart';
import 'package:iptv_player/ui/settings.dart';
import 'package:iptv_player/ui/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fonts.dart';
import 'cleanup.dart';

const _genres = ['Drame', 'Thriller', 'Horreur', 'Animation'];
const _styles = ['classic', 'mosaic', 'immersive', 'magazine'];

String _m3u() {
  final b = StringBuffer('#EXTM3U\n#EXTINF:-1 group-title="FR | INFO",FR: Info 24\nhttp://x/live/1.ts\n');
  for (var i = 0; i < 60; i++) {
    b.writeln('#EXTINF:-1 tvg-logo="http://img.test/f$i.png" group-title="VOD| ${_genres[i % 4].toUpperCase()}",Film numéro $i (2024)');
    b.writeln('http://x/movie/${100 + i}.mkv');
  }
  for (var i = 0; i < 20; i++) {
    b.writeln('#EXTINF:-1 tvg-logo="http://img.test/s$i.png" group-title="SÉRIES FR",Série $i S01 E01\nhttp://x/series/${200 + i}.mkv');
  }
  return b.toString();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late AppState s;

  setUpAll(() async {
    await loadFonts();
    dir = await Directory.systemTemp.createTemp('iptv_remote');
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
    // fiches déjà en cache : aucune requête réseau pendant le test
    for (final it in [...s.byKind['movie']!, ...s.byKind['series']!]) {
      final key = 'v3|${it.kind}|${s.currentSource?['id']}|${it.url}|${s.lang}|${s.tmdbKey.isNotEmpty}';
      File('${dir.path}/meta/${fnv(key)}.json').writeAsStringSync(jsonEncode({
        'kind': it.kind, 'title': it.title, 'year': '2024', 'overview': 'Un résumé de quelques lignes pour ce titre.',
        'genres': ['Drame'], 'rating': 7.8, 'runtime': 112, 'backdrop': '', 'poster': it.logo,
        'cast': [for (var j = 0; j < 6; j++) {'name': 'Acteur $j', 'role': '', 'photo': '', 'tmdb_id': j + 1}],
      }));
      await s.meta(it);
    }
  });

  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), null);
    s.dispose();
    await wipe(dir);
  });

  Future<void> settle(WidgetTester t, [int n = 4]) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
  }

  Future<void> open(WidgetTester t, String style) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 2; // 960 × 540 : une TV Android
    addTearDown(t.view.reset);
    s.setSetting('ui_style', style);
    await t.pumpWidget(IptvApp(state: s));
    await settle(t);
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 100)); // laisse expirer les nouvelles tentatives d'images
  }

  Future<void> key(WidgetTester t, LogicalKeyboardKey k, [int n = 1]) async {
    for (var i = 0; i < n; i++) {
      await t.sendKeyEvent(k);
      await settle(t);
    }
  }

  BuildContext focused() => FocusManager.instance.primaryFocus!.context!;
  Rect focusRect() => FocusManager.instance.primaryFocus!.rect;
  String? focusTip() => focused().findAncestorWidgetOfExactType<Tooltip>()?.message;

  /// La page (liste verticale) à l'écran.
  ScrollPosition page(WidgetTester t) => t
      .stateList<ScrollableState>(find.byType(Scrollable))
      .where((e) => e.position.axis == Axis.vertical && (e.context.findRenderObject()! as RenderBox).size.width > 400)
      .first
      .position;

  testWidgets('Plein écran : la bande d’affiches se parcourt sans perdre la sélection', (t) async {
    await open(t, 'immersive');
    for (var i = 0; i < 12 && focusTip() != 'Recherche'; i++) {
      await key(t, LogicalKeyboardKey.arrowDown);
    }
    await key(t, LogicalKeyboardKey.arrowRight);
    final strip = Scrollable.of(focused());
    var before = strip.position.pixels + focusRect().left;
    for (var i = 0; i < 10; i++) {
      await key(t, LogicalKeyboardKey.arrowRight);
      expect(identical(Scrollable.of(focused()), strip), true, reason: 'sélection sortie de la bande au pas $i');
      final now = strip.position.pixels + focusRect().left;
      expect(now, greaterThan(before), reason: 'retour en arrière au pas $i');
      expect(focusRect().left >= 76 && focusRect().right <= 960, true, reason: 'affiche coupée au pas $i : ${focusRect()}');
      before = now;
    }
    expect(page(t).pixels, 0);
    await close(t);
  });

  testWidgets('Plein écran : en remontant, la grande image est de nouveau entière', (t) async {
    await open(t, 'immersive');
    for (var i = 0; i < 12 && focusTip() != 'Recherche'; i++) {
      await key(t, LogicalKeyboardKey.arrowDown);
    }
    await key(t, LogicalKeyboardKey.arrowRight);
    var last = 0.0;
    for (var i = 0; i < 3; i++) {
      await key(t, LogicalKeyboardKey.arrowDown);
      expect(page(t).pixels, greaterThanOrEqualTo(last), reason: 'la page remonte toute seule');
      last = page(t).pixels;
      expect(focusRect().bottom, lessThanOrEqualTo(540), reason: 'case coupée en bas');
    }
    expect(last, greaterThan(0));
    await key(t, LogicalKeyboardKey.arrowUp, 3);
    expect(page(t).pixels, 0);
    await close(t);
  });

  testWidgets('Plein écran : le bouton du bas à gauche s’atteint, se voit et ouvre le menu', (t) async {
    await open(t, 'immersive');
    await key(t, LogicalKeyboardKey.arrowDown, 14);
    expect(focusTip(), 'Profil', reason: 'la flèche bas doit s’arrêter sur le dernier bouton');
    final m = t.widget<Material>(find.descendant(of: find.byTooltip('Profil'), matching: find.byType(Material)).first);
    expect((m.shape! as CircleBorder).side.width, greaterThan(2), reason: 'contour de sélection visible');
    await key(t, LogicalKeyboardKey.select);
    for (final e in ["Changer d'interface", 'Ajouter une source', 'Paramètres']) {
      expect(find.text(e), findsOneWidget);
    }
    await t.tap(find.text("Changer d'interface"));
    await settle(t);
    await t.tap(find.textContaining('Mosaïque'));
    await settle(t);
    expect(s.pset['ui_style'], 'mosaic');
    expect(t.takeException(), isNull);
    await close(t);
  });

  for (final style in _styles) {
    testWidgets('$style : menu du profil et Paramètres', (t) async {
      await open(t, style);
      final profil = find.byTooltip('Profil');
      if (style == 'classic') await t.scrollUntilVisible(profil, 60, scrollable: find.byType(Scrollable).first);
      await t.tap(profil);
      await settle(t);
      await t.tap(find.text('Paramètres').last);
      await settle(t);
      expect(find.byType(SettingsScreen), findsOneWidget);
      await close(t);
    });

    testWidgets('$style : un genre ouvre tous ses films, avec le tri', (t) async {
      await open(t, style);
      final tile = find.text('Horreur');
      for (var i = 0; i < 20 && tile.evaluate().isEmpty; i++) {
        page(t).jumpTo(page(t).pixels + 200);
        await settle(t, 2);
      }
      await t.ensureVisible(tile.first);
      await settle(t);
      await t.tap(tile.first);
      await settle(t);
      final view = find.byType(BrowseView);
      expect(view, findsOneWidget);
      expect(find.descendant(of: view, matching: find.text('15 titres')), findsOneWidget);
      await t.tap(find.byTooltip('Trier'));
      await settle(t);
      await t.tap(find.text('A → Z').last);
      await settle(t);
      final names = t.widgetList<PosterCard>(find.byType(PosterCard)).map((c) => c.item).toList();
      expect(names, isNotEmpty);
      expect(names.every((i) => i.group.contains('HORREUR')), true);
      final sorted = names.map((i) => norm(i.title)).toList();
      expect(sorted, List.of(sorted)..sort());
      await close(t);
    });

    testWidgets('$style : les rangées commencent à leur première affiche après un défilement', (t) async {
      await open(t, style);
      for (var pass = 0; pass < 2; pass++) {
        for (var i = 0; i < 8; i++) {
          final p = page(t);
          final to = (p.pixels + (pass == 0 ? 250 : -250)).clamp(0.0, p.maxScrollExtent);
          p.animateTo(to, duration: const Duration(milliseconds: 200), curve: Curves.linear);
          await settle(t, 3);
          for (final e in t.stateList<ScrollableState>(find.byType(Scrollable))) {
            if (e.position.axis == Axis.horizontal && e.context.findAncestorWidgetOfExactType<PageView>() == null) {
              expect(e.position.pixels, 0, reason: 'rangée décalée (${pass == 0 ? 'descente' : 'remontée'})');
            }
          }
        }
      }
      await close(t);
    });
  }

  testWidgets('le message de mise à jour laisse libre le bas à gauche et disparaît seul', (t) async {
    await open(t, 'immersive');
    final m = messengerKey.currentState!;
    m.showSnackBar(noticeBar(m.context, 'Nouvelle version', seconds: 12, action: SnackBarAction(label: 'Installer', onPressed: () {})));
    await settle(t);
    expect(find.text('Nouvelle version'), findsOneWidget);
    await t.tap(find.byTooltip('Profil'));
    await settle(t);
    expect(find.text("Changer d'interface"), findsOneWidget);
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    expect(find.text('Nouvelle version'), findsNothing);
    await close(t);
  });

  testWidgets('une page cachée n’est pas reconstruite, puis rattrape son retard', (t) async {
    var builds = 0;
    final child = Builder(builder: (c) {
      AppScope.of(c);
      builds++;
      return const SizedBox();
    });
    Widget app(bool active) => AppScope(state: s, active: active, child: child);
    await t.pumpWidget(app(false));
    s.touch();
    s.touch();
    await t.pump();
    expect(builds, 1);
    await t.pumpWidget(app(true));
    expect(builds, 2);
    s.touch();
    await t.pump();
    expect(builds, 3);
  });
}
