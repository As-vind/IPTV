// Ordinateur (Windows, Mac, Linux) : fenêtre, plein écran, listes M3U déposées ou ouvertes avec l'application.
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

/// Vrai sur Windows, Mac et Linux (version de bureau, même code que l'application mobile).
bool get isDesktop => Platform.isWindows || Platform.isMacOS || Platform.isLinux;

/// Extensions reconnues comme listes de chaînes (glisser-déposer, « Ouvrir avec »).
final playlistFileRe = RegExp(r'\.(m3u8?|txt)$', caseSensitive: false);

/// Fichiers de liste passés au lancement (double-clic sur un .m3u, « Ouvrir avec IPTV Player »).
List<String> playlistArgs(List<String> args) =>
    [for (final a in args) if (playlistFileRe.hasMatch(a) && File(a).existsSync()) a];

class Desktop {
  Desktop._();
  static bool _ready = false;
  static bool _full = false;

  static Future<void> init() async {
    if (!isDesktop) return;
    try {
      await windowManager.ensureInitialized();
      await windowManager.setMinimumSize(const Size(720, 480));
      _full = await windowManager.isFullScreen();
      _ready = true;
    } catch (_) {
      // sans le module de fenêtre, l'application marche quand même (sans plein écran)
    }
  }

  /// État connu du plein écran (mis à jour à chaque bascule faite par l'application).
  static bool get isFullScreen => _full;

  static void setFullScreen(bool on) {
    if (!_ready || _full == on) return;
    _full = on;
    unawaited(windowManager.setFullScreen(on).catchError((_) {}));
  }

  static void toggleFullScreen() => setFullScreen(!_full);

  /// F11 bascule le plein écran partout dans l'application.
  static bool onKey(KeyEvent e) {
    if (!_ready || e is! KeyDownEvent || e.logicalKey != LogicalKeyboardKey.f11) return false;
    toggleFullScreen();
    return true;
  }
}
