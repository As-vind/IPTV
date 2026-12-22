// Lecture du cache et actualisation des sources, hors de l'écran principal (fonctions exécutées en isolat).
import 'dart:io';
import 'dart:typed_data';

import 'channels.dart';
import 'jellyfin.dart';
import 'library.dart';
import 'm3u.dart';
import 'models.dart';
import 'net.dart';
import 'text.dart';
import 'xtream.dart';

/// Favoris dont le lien a changé : (favoris, clés par lien, nombre retrouvé, empreinte de la liste vérifiée).
typedef Remap = (List<String> favs, Map<String, String> keys, int moved, String fp);

/// Demande de lecture d'une bibliothèque enregistrée.
class LoadJob {
  final String base; // fichier de cache sans extension
  final LibOptions opts;
  final Secrets secrets;
  final Set<String> keep; // liens à garder dans la vitrine (favoris, reprise, chaînes regardées)
  final List<String> favs;
  final Map<String, String> favKeys;
  final String remapFp; // liste pour laquelle les favoris sont déjà vérifiés
  const LoadJob(this.base, this.opts, {this.secrets = const [], this.keep = const {}, this.favs = const [],
      this.favKeys = const {}, this.remapFp = ''});
}

Remap? _remap(LoadJob j, Prepared p) {
  if (p.fp == j.remapFp || p.items.isEmpty || j.favs.isEmpty) return null;
  final km = Map.of(j.favKeys);
  for (final u in j.favs) {
    final it = p.byUrl[u];
    if (it != null && !km.containsKey(u)) {
      final k = stableKey(it);
      if (k != null) km[u] = k;
    }
  }
  final (favs, keys, n) = remapUrls(j.favs, km, p.items);
  return (favs, {...km, ...keys}, n, p.fp);
}

/// Ouvre une bibliothèque enregistrée. Refait la préparation si un réglage a changé ou si le cache vient
/// d'une version précédente. Null si rien n'est enregistré.
(Prepared, Remap?)? openLibrary(LoadJob j) {
  inWorker = true;
  final path = '${j.base}${j.opts.kids ? '-k' : ''}';
  var p = readLibrary('$path.lib', key: j.opts.key, secrets: j.secrets);
  if (p == null) {
    final raw = readRaw(j.base, secrets: j.secrets);
    if (raw == null) return null;
    final (its, info) = raw;
    final fp = libFingerprint(its);
    if (!File('${j.base}.raw').existsSync()) writeRaw(j.base, its, info, fp, secrets: j.secrets);
    p = prepareLibrary((its, j.opts.kids, j.opts.hidden, j.opts.dedupe))..info = info;
    writePrepared(j.base, p, j.opts, j.keep, secrets: j.secrets);
  }
  return (p, _remap(j, p));
}

/// Résultat d'une actualisation. [prep] est nul si rien n'a changé : l'affichage n'est alors pas touché.
class RefreshOut {
  final Prepared? prep;
  final String info, head, fp;
  final Map<String, String> failed; // rubriques non reçues
  final Map<String, dynamic> patch; // à noter dans la fiche de la source (jeton, date du fichier…)
  final int count;
  final Remap? remap;
  const RefreshOut(this.prep, this.info, this.head, this.fp, this.failed, this.patch, this.count, this.remap);
}

/// Actualise une source : téléchargement, comparaison avec la liste enregistrée, puis (seulement si elle a changé)
/// préparation et enregistrement. [a] : src, cache, kids, hidden, dedupe, oldFp ; en option job, kinds, order.
Future<RefreshOut> refreshWorker(Map<String, dynamic> a) async {
  inWorker = true;
  final src = Map<String, dynamic>.from(a['src'] as Map);
  final job = (a['job'] as LoadJob?) ??
      LoadJob('${a['cache']}'.replaceFirst(RegExp(r'\.json$'), ''),
          LibOptions(kids: a['kids'] == true, hidden: Set<String>.from(a['hidden'] as List), dedupe: a['dedupe'] != false));
  final base = job.base, oldFp = '${a['oldFp']}';
  final kinds = (a['kinds'] as List?)?.cast<String>() ?? kKinds;
  List<Item> its;
  var info = '', head = '';
  var failed = <String, String>{};
  final patch = <String, dynamic>{};
  final type = '${src['type']}';
  (List<Item>, String)? old() => readRaw(base, secrets: job.secrets);

  if (type == 'xtream') {
    final cl = XtreamClient.of(src);
    (its, info) = await cl.loadAll(kinds: kinds);
    failed = Map<String, String>.from(cl.failed);
    if (failed.isNotEmpty || kinds.length < kKinds.length) {
      // rubrique non reçue (ou pas encore demandée) : celle de la dernière liste enregistrée est gardée
      its = [...its, ...?old()?.$1.where((i) => failed.containsKey(i.kind) || !kinds.contains(i.kind))];
    }
  } else if (type == 'jellyfin') {
    final cl = JellyfinClient.of(src);
    final stamp = await cl.stamp();
    patch.addAll({'token': cl.token, 'uid': cl.uid, 'device': cl.deviceId, 'stamp': stamp});
    if (oldFp.isNotEmpty && stamp.isNotEmpty && stamp == src['stamp'] && cl.token == src['token']) {
      return RefreshOut(null, '', '', oldFp, const {}, patch, 0, null); // rien n'a bougé sur le serveur
    }
    (its, info) = await cl.loadAll();
  } else {
    final loc = '${src['url']}'.trim();
    if (httpSchemeRe.hasMatch(loc)) {
      // téléchargée directement dans un fichier (pas de double copie en mémoire), puis analysée ;
      // si le serveur répond « inchangée », rien n'est retéléchargé
      final tmp = '$base.m3u.tmp';
      try {
        final known = File('$base.raw').existsSync() && src['etag_url'] == fnv(loc);
        final tags = await downloadToFile(loc, tmp,
            etag: known ? '${src['etag'] ?? ''}' : '', since: known ? '${src['last_modified'] ?? ''}' : '');
        if (tags == null) {
          if (oldFp.isNotEmpty) return RefreshOut(null, '', '', oldFp, const {}, const {}, 0, null);
          final (o, i) = old()!;
          (its, info) = (o, i);
        } else {
          (its, head) = _parseM3uFile(tmp);
          patch.addAll({'etag': tags.$1, 'last_modified': tags.$2, 'etag_url': fnv(loc)});
        }
      } finally {
        try {
          File(tmp).deleteSync();
        } catch (_) {}
      }
    } else {
      final f = File(loc.replaceFirst('file://', ''));
      if (!f.existsSync()) throw Exception('Fichier introuvable : ${f.path}');
      (its, head) = _parseM3uFile(f.path);
    }
  }
  final now = DateTime.now();
  info = [info.split('\nMise à jour').first, 'Mise à jour : ${fmtDate(now.toIso8601String())} ${fmtHm(now)}']
      .where((e) => e.isNotEmpty).join('\n');
  final fp = libFingerprint(its);
  if (fp == oldFp) return RefreshOut(null, info, head, fp, failed, patch, its.length, null);
  // un nouveau jeton Jellyfin remplace l'ancien dans ce qui est enregistré
  final secrets = type == 'jellyfin' ? secretsOf({...src, ...patch}) : job.secrets;
  writeRaw(base, its, info, fp, secrets: secrets);
  if (type == 'jellyfin') return RefreshOut(null, info, head, fp, failed, patch, its.length, null);
  final prep = prepareLibrary((its, job.opts.kids, job.opts.hidden, job.opts.dedupe))..info = info;
  // les autres préparations (profil enfant ou non) sont périmées
  for (final f in cacheFiles(base)) {
    if ((f.path.endsWith('.lib') || f.path.endsWith('.top')) && f.existsSync()) f.deleteSync();
  }
  writePrepared(base, prep, job.opts, job.keep, secrets: secrets);
  return RefreshOut(prep, info, head, fp, failed, patch, its.length, _remap(job, prep));
}

/// Réunit les médiathèques Jellyfin enregistrées en une bibliothèque préparée. [a] : (fichiers et
/// identifiants de chaque serveur, demande de lecture du résultat).
Prepared? openLocal((List<(String, Secrets)>, LoadJob) a) {
  final (parts, j) = a;
  final path = '${j.base}${j.opts.kids ? '-k' : ''}';
  final known = readLibrary('$path.lib', key: j.opts.key, secrets: j.secrets);
  if (known != null) return known;
  final all = <Item>[for (final (base, sec) in parts) ...?readRaw(base, secrets: sec)?.$1];
  if (all.isEmpty) return null;
  final p = prepareLibrary((all, j.opts.kids, const {}, false));
  writePrepared(j.base, p, j.opts, j.keep, secrets: j.secrets);
  return p;
}

/// Réécrit la vitrine seule (favoris et titres des rangées TMDB vus pendant cette session).
void saveShowcase((String, Prepared, String, Secrets) a) => writeLibrary(a.$1, a.$2, key: a.$3, secrets: a.$4);

/// Identifiants contenus dans les liens d'une source, avec la marque écrite à leur place dans les fichiers.
Secrets secretsOf(Map<String, dynamic> src) {
  final mark = '\u2039${src['id'] ?? ''}\u203a';
  final out = <(String, String)>[];
  String e(Object? v) => Uri.encodeComponent('${v ?? ''}'.trim());
  void pair(String u, String p) {
    if (u.isEmpty || p.isEmpty) return;
    out
      ..add(('/$u/$p/', '/$mark/'))
      ..add(('username=$u&password=$p', 'username=$mark'));
  }

  switch ('${src['type']}') {
    case 'xtream':
      pair(e(src['user']), e(src['password']));
    case 'jellyfin':
      if ('${src['token'] ?? ''}'.isNotEmpty) out.add(('api_key=${src['token']}', 'api_key=$mark'));
    case _:
      final q = Uri.tryParse('${src['url'] ?? ''}')?.query ?? '';
      String of(String k) => RegExp('(?:^|&)$k=([^&]+)').firstMatch(q)?.group(1) ?? '';
      pair(of('username'), of('password'));
  }
  return out;
}

/// Lit et analyse un fichier M3U ; renvoie aussi l'en-tête (guide TV).
(List<Item>, String) _parseM3uFile(String path) {
  final Uint8List bytes = File(path).readAsBytesSync();
  final text = decodeBody(bytes);
  if (!RegExp('#EXTINF', caseSensitive: false).hasMatch(text)) {
    throw Exception("Le contenu reçu n'est pas une liste M3U valide.");
  }
  return (parseM3u(text), text.length > 4000 ? text.substring(0, 4000) : text);
}
