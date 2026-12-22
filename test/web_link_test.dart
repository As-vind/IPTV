// Page web sur une TV sans navigateur : un code QR utilisable, fermé à la télécommande.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/ui/advanced.dart';
import 'package:iptv_player/ui/detail.dart';
import 'package:iptv_player/ui/nav.dart';
import 'package:iptv_player/ui/web_link.dart';

import 'nav/harness.dart';

void main() {
  final bench = TvBench();
  setUpAll(bench.setUp);
  tearDownAll(bench.tearDown);
  testWidgets('code QR sur TV, puis retour à la page', (t) async {
    await openApp(t, bench.s, 'magazine', 'movie');
    await focusTop(t);
    final page = focus.context!;
    openItem(page, bench.s.byKind['movie']!.first);
    await settle(t);
    openWeb(t.element(find.byType(DetailScreen)), 'https://github.com/As-vind/IPTV/releases/latest', 'Page des versions');
    await settle(t);
    expect(find.byType(QrView), findsOneWidget);
    expect(find.text('https://github.com/As-vind/IPTV/releases/latest'), findsOneWidget);
    expect(t.takeException(), isNull);
    await press(t, LogicalKeyboardKey.select);
    expect(find.byType(QrView), findsNothing);
    expect(find.byType(DetailScreen), findsOneWidget);
    await closeApp(t);
  });
}
