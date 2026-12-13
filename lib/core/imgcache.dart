// Cache disque des pochettes / affiches : au redémarrage elles s'affichent tout de suite,
// sans tout retélécharger. Nettoyé avec le reste du cache (Paramètres → Maintenance).
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'net.dart';
import 'text.dart';

class DiskImage extends ImageProvider<DiskImage> {
  /// Dossier du cache (fixé au démarrage) ; vide = pas de cache disque.
  static String dir = '';
  static const _maxBytes = 8 * 1024 * 1024;

  final String url;
  const DiskImage(this.url);

  @override
  Future<DiskImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(DiskImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1.0, debugLabel: url);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    final f = dir.isEmpty ? null : File('$dir/${fnv(url)}.img');
    Uint8List? bytes;
    if (f != null) {
      try {
        // une seule lecture (pas de « existe ? » avant) : l'affichage d'une pochette déjà en cache est immédiat
        bytes = await f.readAsBytes();
        if (bytes.isEmpty) bytes = null;
      } catch (_) {
        bytes = null;
      }
    }
    bytes ??= await _fetch(url, f);
    try {
      return await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
    } catch (e) {
      // fichier abîmé : on l'efface pour qu'il soit retéléchargé
      if (f != null) unawaited(f.delete().then((_) {}, onError: (_) {}));
      rethrow;
    }
  }

  /// Téléchargements en cours, partagés : une pochette demandée à l'écran pendant que le préchargement
  /// la télécharge déjà n'est pas téléchargée deux fois.
  static final Map<String, Future<Uint8List>> _inflight = {};

  /// Pochettes demandées par l'écran : servies avant le préchargement, quelques-unes à la fois
  /// (sinon des dizaines de téléchargements simultanés se partagent la connexion et tout arrive en retard).
  static final Semaphore _screen = Semaphore(8);
  static int _screenWaiting = 0;

  static Future<Uint8List> _fetch(String url, File? f, {bool prefetch = false}) {
    final cur = _inflight[url];
    if (cur != null) return cur;
    final fut = () async {
      Future<Uint8List> get() async {
        final b = Uint8List.fromList(
            await getBytes(url, headers: const {'User-Agent': 'Mozilla/5.0'}, timeout: Duration(seconds: prefetch ? 20 : 30)));
        if (b.isEmpty || b.length > _maxBytes) throw Exception('image invalide');
        return b;
      }

      final Uint8List b;
      if (prefetch) {
        b = await get();
      } else {
        _screenWaiting++;
        try {
          b = await _screen.run(get);
        } finally {
          _screenWaiting--;
        }
      }
      if (f != null) {
        Future<void> write() async {
          try {
            await f.parent.create(recursive: true);
            await f.writeAsBytes(b, flush: false);
          } catch (_) {}
        }

        // préchargement : écrit avant de passer à la suite ; écran : l'image s'affiche sans attendre l'écriture
        prefetch ? await write() : unawaited(write());
      }
      return b;
    }();
    _inflight[url] = fut;
    void done() {
      if (identical(_inflight[url], fut)) _inflight.remove(url);
    }

    fut.then<void>((_) => done(), onError: (Object _) => done());
    return fut;
  }

  /// Télécharge à l'avance des pochettes dans le cache disque (en arrière-plan, quelques-unes à la fois),
  /// pour que la navigation soit fluide dès l'ouverture d'une page.
  static Future<int> prefetch(Iterable<String> urls, {int parallel = 4, int max = 1500}) async {
    if (dir.isEmpty) return 0;
    // une seule lecture du dossier au lieu d'un accès disque par pochette
    final have = <String>{};
    try {
      await for (final e in Directory(dir).list(followLinks: false)) {
        have.add(e.uri.pathSegments.last);
      }
    } catch (_) {}
    final todo = <String>[];
    final seen = <String>{};
    for (final u in urls) {
      if (todo.length >= max) break;
      final v = fitTmdb(u, 500); // même adresse que celle demandée par les cases d'affiches
      if (v.startsWith('http') && seen.add(v) && !have.contains('${fnv(v)}.img')) todo.add(v);
    }
    if (todo.isEmpty) return 0;
    await Directory(dir).create(recursive: true);
    var i = 0, done = 0;
    Future<void> worker() async {
      while (i < todo.length) {
        // l'écran attend des pochettes : le préchargement lui laisse la connexion
        while (_screenWaiting > 0) {
          await Future<void>.delayed(const Duration(milliseconds: 150));
        }
        final u = todo[i++];
        try {
          await _fetch(u, File('$dir/${fnv(u)}.img'), prefetch: true);
          done++;
        } catch (_) {}
      }
    }
    await Future.wait([for (var k = 0; k < parallel; k++) worker()]);
    return done;
  }

  @override
  bool operator ==(Object other) => other is DiskImage && other.url == url;
  @override
  int get hashCode => url.hashCode;
}

/// Tailles d'images TMDB déjà légères : gardées telles quelles.
const _tmdbSmall = {'w45', 'w92', 'w154', 'w185', 'w300', 'w342', 'w500'};
final _tmdbSize = RegExp(r'(image\.tmdb\.org/t/p/)([^/]+)/');

/// Affiche TMDB affichée en petit (largeur ≤ 500 px) : téléchargée en « w500 » au lieu de l'originale
/// (souvent 4 à 8 fois plus lourde, fournie telle quelle par beaucoup de listes Xtream).
String fitTmdb(String url, int width) {
  if (width > 500 || !url.contains('image.tmdb.org')) return url;
  final m = _tmdbSize.firstMatch(url);
  if (m == null || _tmdbSmall.contains(m.group(2))) return url;
  return url.replaceRange(m.start, m.end, '${m.group(1)}w500/');
}
