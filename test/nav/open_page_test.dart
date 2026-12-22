// Ouvrir une page à la télécommande : la sélection est posée tout de suite sur le contenu (affiches d'un acteur,
// « Lecture » d'une fiche, première ligne d'un menu), et chaque ligne des menus répond à OK. Sur les cinq interfaces.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/core/store.dart';
import 'package:iptv_player/core/text.dart';
import 'package:iptv_player/ui/detail.dart';
import 'package:iptv_player/ui/focus_scroll.dart';
import 'package:iptv_player/ui/nav.dart';
import 'package:iptv_player/ui/person.dart';
import 'package:iptv_player/ui/settings.dart';
import 'package:iptv_player/ui/styles.dart';
import 'package:iptv_player/ui/widgets.dart';
import 'package:material_ui/material_ui.dart';

import 'harness.dart';

const kOk = LogicalKeyboardKey.select;
const styles = ['classic', 'mosaic', 'immersive', 'magazine', 'gallery'];

/// OK, puis le temps que la page s'ouvre et que ses fichiers soient lus.
Future<void> ok(WidgetTester t) async {
  await t.sendKeyEvent(kOk);
  await load(t);
}

Future<void> load(WidgetTester t) async {
  for (var i = 0; i < 12; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> back(WidgetTester t) async {
  await t.binding.handlePopRoute();
  await settle(t, 800);
}

/// Laisse aussi expirer les recherches de fiches encore en cours (sans réseau, elles réessaient).
Future<void> leave(WidgetTester t) async {
  await closeApp(t);
  for (var i = 0; i < 6; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await t.pump(const Duration(seconds: 100));
  }
}

Set<String> get here => focus is FocusScopeNode ? {'aucune sélection'} : labelsOf(focus.context! as Element);

bool inside<T extends Widget>() => focus.context?.findAncestorWidgetOfExactType<T>() != null;

FocusNode nodeIn(Finder f) => FocusManager.instance.rootScope.traversalDescendants.firstWhere((n) {
      var r = false;
      final want = f.evaluate().toSet();
      n.context?.visitAncestorElements((e) => !(r = want.contains(e)));
      return r && n.canRequestFocus;
    });

void main() {
  final b = TvBench();
  setUpAll(() async {
    await b.setUp();
    // fiche d'un acteur : une biographie longue (« Lire la suite ») et des films présents ou non dans la liste
    final films = b.s.byKind['movie']!, series = b.s.byKind['series']!;
    for (var id = 1; id <= 20; id++) {
      File('${b.dir.path}/meta/${fnv('person|$id|${b.s.lang}')}.json').writeAsStringSync(jsonEncode({
        'name': 'Acteur', 'photo': '', 'bio': 'Une vie bien remplie. ' * 40, 'born_word': 'Né',
        'credits': [
          for (var i = 0; i < 12; i++) {'kind': 'movie', 'title': films[i].title, 'original_title': '', 'year': '2024', 'role': 'R', 'poster': ''},
          for (var i = 0; i < 6; i++) {'kind': 'series', 'title': series[i].title, 'original_title': '', 'year': '', 'role': 'R', 'poster': ''},
          {'kind': 'movie', 'title': 'Un film absent', 'original_title': '', 'year': '1999', 'role': 'R', 'poster': ''},
        ],
      }));
    }
  });
  tearDownAll(b.tearDown);

  for (final st in styles) {
    testWidgets('$st : portrait, OK, puis descendre dans les films de l’acteur', (t) async {
      await openApp(t, b.s, st, 'home');
      await focusTop(t);
      for (var i = 0; i < 80 && !sectionId().contains('acteurs'); i++) {
        await press(t, kDown);
      }
      expect(sectionId(), contains('acteurs'));
      final portrait = here;
      await ok(t);
      expect(find.byType(PersonScreen), findsOneWidget);
      expect(sectionId(), 'section-Dans votre liste', reason: 'à l’ouverture : $here');
      await press(t, kDown);
      expect(sectionId(), 'section-Filmographie · Films');
      await press(t, kDown);
      expect(sectionId(), 'section-Filmographie · Séries');
      await press(t, kUp);
      await press(t, kUp);
      expect(sectionId(), 'section-Dans votre liste');
      final film = here.first;
      await ok(t);
      expect(find.byType(DetailScreen), findsOneWidget);
      expect(here.any((e) => e.startsWith('Lecture')), true, reason: '$here');
      await back(t);
      expect(here, contains(film));
      await back(t);
      expect(here, portrait);
      await leave(t);
    });

    testWidgets('$st : le menu, chaque page puis le profil', (t) async {
      await openApp(t, b.s, st, 'home');
      final side = st == 'classic' || st == 'immersive';
      final next = side ? kDown : kRight, prev = side ? kUp : kLeft;
      final menu = {
        for (final e in find.byType(NavButton).evaluate())
          if (e.findAncestorWidgetOfExactType<IndexedStack>() == null) e,
      };
      nodeIn(find.byElementPredicate(menu.contains)).requestFocus();
      await settle(t);
      for (var i = 0; i < 20; i++) {
        final was = focus;
        await press(t, prev);
        if (identical(was, focus)) break;
      }
      var avatar = false;
      final seen = <FocusNode>{focus};
      for (var i = 0; i < 20 && !avatar; i++) {
        final was = focus;
        final btn = focus.context!.findAncestorWidgetOfExactType<NavButton>()!;
        avatar = btn.tooltip == 'Profil';
        if (btn.selected || here.any((e) => const ['Films', 'Séries', 'Chaînes TV', 'Ma liste'].contains(e))) {
          await ok(t);
          expect(identical(was, focus), true, reason: 'OK dans le menu garde la sélection : $here');
          expect(was.context!.findAncestorWidgetOfExactType<NavButton>()!.selected, true, reason: 'la page demandée est affichée');
        }
        expect(fullyVisible(t), true, reason: 'ligne du menu coupée : $here ${focus.rect}');
        if (avatar) break;
        await press(t, next);
        expect(seen.add(focus), true, reason: 'menu bloqué sur $here');
      }
      expect(avatar, true, reason: 'le profil est accessible depuis le menu');

      // menu du profil : une ligne est choisie dès l'ouverture, chacune est accessible et répond
      await ok(t);
      expect(inside<PopupMenuItem<String>>(), true, reason: '$here');
      final lines = find.byType(PopupMenuItem<String>).evaluate().length;
      for (var i = 1; i < lines; i++) {
        final was = focus;
        await press(t, kDown);
        expect(identical(was, focus), false, reason: 'menu du profil bloqué sur $here');
      }
      expect(here, contains('Paramètres'));
      await ok(t);
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(focus, isNot(isA<FocusScopeNode>()), reason: 'paramètres ouverts sans sélection');
      expect(inside<AppBar>(), false);
      await back(t);
      expect(focus.context!.findAncestorWidgetOfExactType<NavButton>()?.tooltip, 'Profil');
      await leave(t);
    });
  }

  testWidgets('Mosaïque : sous les portraits de la fiche, la flèche bas ramène aux films', (t) async {
    await openApp(t, b.s, 'mosaic', 'movie');
    final face = FocusManager.instance.rootScope.traversalDescendants
        .lastWhere((n) => n is! FocusScopeNode && n.canRequestFocus && n.context != null && labelsOf(n.context! as Element).any((e) => e.startsWith('Prénom Nom')));
    focusAndReveal(face);
    await settle(t);
    for (var i = 0; i < 4 && here.any((e) => e.startsWith('Prénom Nom')); i++) {
      await press(t, kDown);
    }
    expect(here.any((e) => e.startsWith('Film numéro')), true, reason: '$here ${focus.rect} $face');
    await leave(t);
  });

  testWidgets('fiche : la bande-annonce arrive, la sélection reste sur le même bouton', (t) async {
    final AppState s = b.s;
    await openApp(t, s, 'classic', 'home');
    final it = s.byKind['movie']!.firstWhere((i) => s.metaNow(i) == null); // fiche pas encore connue
    final key = 'v3|movie|${s.currentSource?['id']}|${it.url}|${s.lang}|${s.tmdbKey.isNotEmpty}';
    File('${b.dir.path}/meta/${fnv(key)}.json').writeAsStringSync(jsonEncode({
      'kind': 'movie', 'title': it.title, 'year': '2024', 'overview': 'Résumé.', 'trailer': 'https://x/v', 'cast': <Object>[],
    }));
    openItem(t.element(find.byType(StyledPage).evaluate().isEmpty ? find.byType(Scaffold).first : find.byType(StyledPage).first), it);
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
    nodeIn(find.byKey(const ValueKey('list'))).requestFocus();
    await t.pump();
    expect(here, contains('Ma liste'));
    expect(find.text('Bande-annonce'), findsNothing);
    await load(t);
    expect(find.text('Bande-annonce'), findsOneWidget);
    expect(here, contains('Ma liste'));
    await leave(t);
  });
}
