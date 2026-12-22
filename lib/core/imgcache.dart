// Images (affiches, logos, portraits) : un seul cache sur disque pour toutes les interfaces, gardé après fermeture.
//
//  • ce qui est à l'écran passe toujours d'abord, le plus récemment demandé en premier ;
//  • un serveur lent ou en panne n'occupe jamais toutes les places : les autres images continuent d'arriver ;
//  • une image abîmée est retéléchargée, une image absente chez le fournisseur n'est pas redemandée sans cesse ;
//  • une image ancienne est revérifiée discrètement, sans la retélécharger si elle n'a pas changé ;
//  • le nettoyage retire d'abord ce qui n'a pas été regardé depuis longtemps.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'net.dart';
import 'text.dart';

/// L'adresse ne donne pas d'image (absente, ou page web à la place) : inutile de la redemander tout de suite.
class NoImage implements Exception {
  final String why;
  const NoImage(this.why);
  @override
  String toString() => 'Image indisponible ($why)';
}

/// Serveur d'images en panne : nouvel essai un peu plus tard.
class HostDown implements Exception {
  const HostDown();
}

class _Job {
  final String url;
  final Completer<Uint8List?> done = Completer();
  final String since; // vérification : téléchargée seulement si elle a changé depuis
  bool screen;
  int order;
  _Job(this.url, this.screen, this.order, [this.since = '']);
}

/// Ordre des téléchargements : [_max] à la fois, dont [_perHost] au plus pour un même serveur.
class _Loader {
  static const _max = 10, _perHost = 6, _perSickHost = 2;
  final List<_Job> _wait = [];
  final Map<String, int> _busy = {};
  final Map<String, int> _fails = {}; // échecs de connexion de suite, par serveur
  final Map<String, DateTime> _downUntil = {};
  int _running = 0, _order = 0;

  bool get screenBusy => _wait.any((j) => j.screen);
  static String _host(String url) => Uri.tryParse(url)?.host ?? '';

  _Job add(String url, {required bool screen, String since = ''}) {
    final j = _Job(url, screen, ++_order, since);
    _wait.add(j);
    _next();
    return j;
  }

  /// Redemandée à l'écran : repasse devant.
  void bump(_Job j) {
    j
      ..screen = true
      ..order = ++_order;
  }

  void reset() {
    _fails.clear();
    _downUntil.clear();
  }

  void _next() {
    while (_running < _max && _wait.isNotEmpty) {
      _Job? best;
      for (final j in _wait) {
        final h = _host(j.url);
        if ((_busy[h] ?? 0) >= ((_fails[h] ?? 0) > 0 ? _perSickHost : _perHost)) continue;
        if (!j.screen && (DiskImage.paused || _running >= _max - 4)) continue; // des places restent libres pour l'écran
        if (best == null || (j.screen != best.screen ? j.screen : j.order > best.order)) best = j;
      }
      if (best == null) return;
      _wait.remove(best);
      unawaited(_run(best));
    }
  }

  Future<void> _run(_Job j) async {
    final h = _host(j.url);
    if (_downUntil[h]?.isAfter(DateTime.now()) ?? false) {
      j.done.completeError(const HostDown());
      return;
    }
    _running++;
    _busy[h] = (_busy[h] ?? 0) + 1;
    try {
      final b = await _get(j.url, j.since);
      _fails.remove(h);
      j.done.complete(b);
    } catch (e) {
      if (e is TimeoutException || e is SocketException || e is HandshakeException || (e is HttpStatusError && e.code >= 500)) {
        final n = _fails[h] = (_fails[h] ?? 0) + 1;
        if (n >= 4) {
          _downUntil[h] = DateTime.now().add(const Duration(seconds: 45));
          _fails[h] = 2; // au prochain essai, deux échecs suffisent
        }
      } else {
        _fails.remove(h);
      }
      j.done.completeError(e);
    } finally {
      _running--;
      _busy[h] = _busy[h]! - 1;
      _next();
    }
  }

  static Future<Uint8List?> _get(String url, String since) async {
    final List<int> l;
    try {
      l = await getBytes(url,
          headers: {'User-Agent': 'Mozilla/5.0', if (since.isNotEmpty) 'If-Modified-Since': since},
          timeout: const Duration(seconds: 20), notModified: since.isNotEmpty);
    } on HttpStatusError catch (e) {
      if (e.code >= 400 && e.code < 500 && e.code != 408 && e.code != 429) throw NoImage('${e.code}');
      rethrow;
    }
    if (since.isNotEmpty && l.isEmpty) return null;
    if (l.length > DiskImage._maxBytes) throw const NoImage('trop lourde');
    final b = l is Uint8List ? l : Uint8List.fromList(l);
    if (!looksLikeImage(b)) throw const NoImage('pas une image');
    return b;
  }
}

/// Premiers octets d'une image connue (JPEG, PNG, GIF, WebP, BMP, ICO, AVIF / HEIC).
bool looksLikeImage(List<int> b) {
  if (b.length < 12) return false;
  bool at(int i, List<int> m) => [for (var k = 0; k < m.length; k++) b[i + k] == m[k]].every((x) => x);
  return at(0, const [0xFF, 0xD8]) || at(0, const [0x89, 0x50, 0x4E, 0x47]) || at(0, const [0x47, 0x49, 0x46]) ||
      at(8, const [0x57, 0x45, 0x42, 0x50]) || at(0, const [0x42, 0x4D]) || at(0, const [0, 0, 1, 0]) ||
      at(4, const [0x66, 0x74, 0x79, 0x70]);
}

class DiskImage extends ImageProvider<DiskImage> {
  /// Dossier du cache (fixé au démarrage) ; vide = pas de cache disque.
  static String dir = '';
  static const _maxBytes = 8 * 1024 * 1024;

  /// Vrai pendant une lecture vidéo : la connexion lui est réservée, le préchargement attend.
  static bool get paused => _paused;
  static bool _paused = false;
  static set paused(bool v) {
    _paused = v;
    if (!v) _loader._next();
  }

  final String url;
  const DiskImage(this.url);

  @override
  Future<DiskImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(DiskImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1.0, debugLabel: url);

  static File? _file(String url) => dir.isEmpty ? null : File('$dir/${fnv(url)}.img');

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    final f = _file(url);
    var bytes = await _read(url);
    final cached = bytes != null;
    bytes ??= await _fetch(url);
    try {
      return await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
    } catch (_) {
      // fichier abîmé : effacé, puis retéléchargé tout de suite s'il venait du cache
      try {
        await f?.delete();
      } catch (_) {}
      if (cached) return decode(await ui.ImmutableBuffer.fromUint8List(await _fetch(url)));
      _setMissing(url);
      rethrow;
    }
  }

  /// Image déjà enregistrée, ou null. Une image ancienne est affichée tout de suite, puis revérifiée.
  static Future<Uint8List?> _read(String url) async {
    final f = _file(url);
    if (f == null) return null;
    try {
      // une seule lecture (pas de « existe ? » avant) : l'affichage d'une image déjà en cache est immédiat
      final b = await f.readAsBytes();
      if (!looksLikeImage(b)) return null;
      if (_seen.add(f.path) && !_immutable(url)) unawaited(_revalidate(url, f));
      return b;
    } catch (_) {
      return null;
    }
  }

  /// Contenu d'une image (cache, sinon réseau), sans la décoder.
  @visibleForTesting
  static Future<Uint8List> bytes(String url) async => await _read(url) ?? await _fetch(url);

  // ------------------------------------------------------------ fraîcheur
  /// Adresses dont l'image ne change jamais : TMDB, et Jellyfin (l'adresse contient la version de l'image).
  static bool _immutable(String url) => url.contains('image.tmdb.org') || url.contains('&tag=');
  static const _checkAfter = Duration(days: 10);
  static final Set<String> _seen = {}; // images regardées depuis le dernier nettoyage

  static Future<void> _revalidate(String url, File f) async {
    try {
      final at = await f.lastModified();
      if (DateTime.now().difference(at) < _checkAfter) return;
      final b = await _loader.add(url, screen: false, since: HttpDate.format(at)).done.future;
      if (b == null) {
        await f.setLastModified(DateTime.now());
      } else {
        await _write(f, b);
        unawaited(DiskImage(url).evict());
      }
    } catch (_) {
      // serveur muet, ou image retirée : celle du cache reste affichée
    }
  }

  /// Note la date de dernière utilisation des images vues : le nettoyage retire d'abord les autres.
  static Future<void> touchSeen() async {
    final now = DateTime.now();
    for (final p in _seen.toList()) {
      try {
        await File(p).setLastAccessed(now);
      } catch (_) {}
    }
  }

  // ------------------------------------------------------------ images absentes
  static Map<String, int>? _missing; // image → date (s) à partir de laquelle la redemander
  static Timer? _missingT;
  static File get _missingFile => File('$dir/absentes.json');

  static Map<String, int> _absent() => _missing ??= () {
        try {
          final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
          return {
            for (final e in (jsonDecode(_missingFile.readAsStringSync()) as Map).entries)
              if ((e.value as int) > now) '${e.key}': e.value as int,
          };
        } catch (_) {
          return <String, int>{};
        }
      }();

  /// Vrai si le fournisseur n'a pas cette image : l'affichage passe directement à l'affiche de secours.
  static bool isMissing(String url) =>
      (_absent()[fnv(url)] ?? 0) > DateTime.now().millisecondsSinceEpoch ~/ 1000;

  static void _setMissing(String url) {
    final m = _absent();
    m[fnv(url)] = DateTime.now().add(const Duration(days: 3)).millisecondsSinceEpoch ~/ 1000;
    if (m.length > 20000) m.remove(m.keys.first);
    if (dir.isEmpty) return;
    _missingT ??= Timer(const Duration(seconds: 20), () {
      _missingT = null;
      try {
        _missingFile.writeAsStringSync(jsonEncode(m));
      } catch (_) {}
    });
  }

  /// Oublie les images absentes et les serveurs en panne (actualisation demandée à la main).
  static void retryAll() {
    _absent().clear();
    _loader.reset();
  }

  // ------------------------------------------------------------ téléchargements
  static final _loader = _Loader();

  /// Téléchargements en cours, partagés : une image demandée à plusieurs endroits n'est téléchargée qu'une fois.
  static final Map<String, (_Job, Future<Uint8List>)> _inflight = {};

  static Future<Uint8List> _fetch(String url, {bool screen = true}) {
    if (isMissing(url)) return Future.error(const NoImage('absente'));
    final cur = _inflight[url];
    if (cur != null) {
      if (screen) _loader.bump(cur.$1);
      return cur.$2;
    }
    final job = _loader.add(url, screen: screen);
    final fut = () async {
      try {
        final b = (await job.done.future)!;
        final f = _file(url);
        if (f != null) {
          // écran : l'image s'affiche sans attendre l'écriture
          final w = _write(f, b);
          if (!screen) await w;
          _seen.add(f.path);
        }
        return b;
      } on NoImage {
        _setMissing(url);
        rethrow;
      } finally {
        _inflight.remove(url);
      }
    }();
    _inflight[url] = (job, fut);
    return fut;
  }

  /// Écrite à côté puis renommée : jamais d'image à moitié enregistrée, même si l'appareil s'éteint.
  static Future<void> _write(File f, Uint8List b) async {
    final tmp = File('${f.path}.tmp');
    try {
      await f.parent.create(recursive: true);
      await tmp.writeAsBytes(b);
      await tmp.rename(f.path);
    } catch (_) {
      try {
        await tmp.delete();
      } catch (_) {}
    }
  }

  /// Télécharge à l'avance des images dans le cache disque, sans gêner ce qui est à l'écran.
  static Future<int> prefetch(Iterable<String> urls, {int parallel = 4, int max = 1500}) async {
    if (dir.isEmpty) return 0;
    // une seule lecture du dossier au lieu d'un accès disque par image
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
      if (v.startsWith('http') && seen.add(v) && !have.contains('${fnv(v)}.img') && !isMissing(v)) todo.add(v);
    }
    var i = 0, done = 0;
    Future<void> worker() async {
      while (i < todo.length) {
        // l'écran attend des images : le préchargement lui laisse la connexion
        while (_paused || _loader.screenBusy) {
          await Future<void>.delayed(const Duration(milliseconds: 150));
        }
        if (i >= todo.length) return;
        try {
          await _fetch(todo[i++], screen: false);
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
