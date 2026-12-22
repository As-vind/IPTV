// Touches telles que les envoie vraiment Android : sur cet appareil, l'heure de l'appui arrive en millisecondes
// là où Flutter attend des microsecondes. Deux appuis séparés d'une seconde semblent séparés d'un millième :
// la même flèche, plusieurs fois de suite, doit pourtant faire un déplacement à chaque appui.
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

void main() {
  final b = TvBench();
  setUpAll(b.setUp);
  tearDownAll(b.tearDown);
  var clock = 86400000; // millisecondes depuis l'allumage du boîtier

  // comme le moteur Android : l'événement, puis l'ancien message « flutter/keyevent » qui déclenche sa distribution
  Future<void> send(ui.KeyEventType type, LogicalKeyboardKey k, PhysicalKeyboardKey p, int code) async {
    TestWidgetsFlutterBinding.instance.platformDispatcher.onKeyData!(ui.KeyData(
      type: type, physical: p.usbHidUsage, logical: k.keyId, character: null, synthesized: false,
      timeStamp: Duration(microseconds: clock),
    ));
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
      'flutter/keyevent',
      const JSONMessageCodec().encodeMessage({
        'type': type == ui.KeyEventType.down ? 'keydown' : 'keyup', 'keymap': 'android', 'flags': 8, 'codePoint': 0, 'plainCodePoint': 0,
        'keyCode': code, 'scanCode': code, 'metaState': 0, 'source': 0x101, 'deviceId': 1, 'repeatCount': 0,
      }),
      (_) {},
    );
  }

  Future<void> tap(WidgetTester t, LogicalKeyboardKey k, PhysicalKeyboardKey p, int code, {int every = 700}) async {
    await send(ui.KeyEventType.down, k, p, code);
    await t.pump(const Duration(milliseconds: 90));
    clock += 90;
    await send(ui.KeyEventType.up, k, p, code);
    clock += every - 90;
    await settle(t, every - 90);
  }

  for (final st in ['classic', 'mosaic', 'immersive', 'magazine', 'gallery']) {
    testWidgets('$st : la même flèche, plusieurs fois de suite, avance à chaque appui', (t) async {
      await openApp(t, b.s, st, 'home');
      await focusTop(t);
      for (final every in [700, 250]) {
        for (final (k, p, c) in [
          (kDown, PhysicalKeyboardKey.arrowDown, 20), (kUp, PhysicalKeyboardKey.arrowUp, 19),
        ]) {
          for (var i = 0; i < 3; i++) {
            final was = focus;
            await tap(t, k, p, c, every: every);
            expect(identical(was, focus), false, reason: '${k.keyLabel}, appui ${i + 1} ignoré dans « ${sectionId()} »');
          }
        }
      }
      while (!sectionId().contains('par genre')) {
        await tap(t, kDown, PhysicalKeyboardKey.arrowDown, 20);
      }
      for (var i = 0; i < 4; i++) {
        final was = focus;
        await tap(t, kRight, PhysicalKeyboardKey.arrowRight, 22, every: 200);
        expect(identical(was, focus), false, reason: 'droite, appui ${i + 1} ignoré');
      }
      await closeApp(t);
    });
  }
}
