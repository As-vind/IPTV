import 'dart:io';

import 'package:flutter/services.dart';

/// Vraies polices (Roboto, icônes) : la police de test par défaut, plus large, fausserait les débordements.
Future<void> loadFonts() async {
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
  final jost = FontLoader('Jost');
  for (final w in [300, 400, 500, 600]) {
    jost.addFont(Future.value(ByteData.sublistView(File('assets/fonts/Jost-$w.ttf').readAsBytesSync())));
  }
  await jost.load();
}
