// Changer d'interface depuis le milieu d'une page : la télécommande reprend aussitôt la main dans la nouvelle.
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

void main() {
  final bench = TvBench();
  setUpAll(bench.setUp);
  tearDownAll(bench.tearDown);
  const styles = ['classic', 'mosaic', 'immersive', 'magazine', 'gallery'];
  for (final from in styles) {
    testWidgets('depuis $from', (t) async {
      for (final to in styles) {
        if (to == from) continue;
        await openApp(t, bench.s, from, 'home');
        await focusTop(t);
        for (var i = 0; i < 4; i++) {
          await press(t, kDown);
        }
        bench.s.setSetting('ui_style', to);
        await settle(t, 600);
        expect(t.takeException(), isNull);
        final seen = <Object>{};
        for (var i = 0; i < 6; i++) {
          await press(t, kDown);
          expect(focus, isNot(isA<FocusScopeNode>()));
          seen.add(focus);
        }
        expect(seen.length, 6, reason: '$from vers $to : une touche, un déplacement');
        await closeApp(t);
      }
    });
  }
}
