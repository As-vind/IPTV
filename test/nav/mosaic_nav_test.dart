import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

void main() {
  navigationTests('mosaic');

  // La grille Films / Séries : la flèche bas avance d'une ligne exactement, la flèche droite d'une case.
  group('grille', () {
    final bench = TvBench();
    setUpAll(bench.setUp);
    tearDownAll(bench.tearDown);
    testWidgets('mosaic · movie : chaque case, puis chaque ligne, sans en sauter', (t) async {
      await openApp(t, bench.s, 'mosaic', 'movie');
      final order = [for (final i in bench.s.newestFirst('movie')) i.title];
      int at() => focus is FocusScopeNode ? -1 : order.indexWhere((e) => labelsOf(focus.context! as Element).contains(e));
      for (var i = 0; i < 10 && at() < 0; i++) {
        await press(t, kDown);
      }
      while (at() > 0) {
        final before = at();
        await press(t, kLeft, ms: 150);
        expect(at(), before - 1);
      }
      expect(at(), 0);
      var columns = 1;
      await press(t, kRight, ms: 150);
      while (at() == columns) {
        columns++;
        final y = focus.rect.top;
        await press(t, kRight, ms: 150);
        if ((focus.rect.top - y).abs() > 5) break;
      }
      // la fiche est à droite de la grille : retour, puis descente
      if (at() < 0) await press(t, kLeft);
      final rows = <int>[];
      for (var i = 0; i < 25; i++) {
        rows.add(at() ~/ columns);
        expect(at(), greaterThanOrEqualTo(0));
        expect(fullyVisible(t), true, reason: '${focus.rect}');
        await press(t, kDown);
      }
      expect(rows, [for (var i = 0; i < 25; i++) rows.first + i]);
      await closeApp(t);
    });
  });
}
