// État global de l'application : sources, profils, bibliothèque, favoris, reprise, fiches.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'admin.dart';
import 'channels.dart';
import 'countries.dart';
import 'system.dart';
import 'downloads.dart';
import 'imgcache.dart';
import 'jellyfin.dart';
import 'm3u.dart';
import 'meta.dart';
import 'models.dart';
import 'net.dart';
import 'playlist_import.dart';
import 'text.dart';
import 'updater.dart';
import 'wallpaper.dart';
import 'xtream.dart';

const String kAppTitle = 'IPTV Player';
const String kAppVersion = '3.0';

/// Numéro de compilation (fourni par GitHub Actions), 0 pour une compilation locale.
const int kAppBuild = int.fromEnvironment('APP_BUILD');

/// Version complète, comme sur la page Releases : « 3.0.88 ».
const String kAppFullVersion = kAppBuild > 0 ? '$kAppVersion.$kAppBuild' : kAppVersion;

/// Clé TMDB intégrée (jaquettes, fonds, acteurs). Un secret GitHub TMDB_KEY, s'il existe, la remplace.
const String _kTmdbDefault =
    'eyJhbGciOiJIUzI1NiJ9.eyJhdWQiOiIyOWY2NWExMTI1MjcyNzVmYTU2OGMyODcyYmRhZmMzYSIsIm5iZiI6MTc0MzI3NDQ5OC43NjE5OTk4LCJzdWIiOiI2N2U4NDIwMjhmMzAzZDJmOTVkZGIyZDciLCJzY29wZXMiOlsiYXBpX3JlYWQiXSwidmVyc2lvbiI6MX0.3SJ9Hu2wA19lIcXGCFlknP_K68OSZztLZFC7zrDBrNY';
const String _kTmdbEnv = String.fromEnvironment('TMDB_KEY');
const String kTmdbBuiltin = _kTmdbEnv == '' ? _kTmdbDefault : _kTmdbEnv;

/// Version « stores » (App Store / Google Play) : sans logos ni marques de plateformes tierces.
const bool kStoreBuild = bool.fromEnvironment('STORE');
const String kAppAuthor = 'Asvind';

const List<int> kAvatarColors = [0xFFE8252C, 0xFF1A5FD8, 0xFFF6A600, 0xFF0E9A48, 0xFF8B3FD9, 0xFFE0457B, 0xFF11A3B5, 0xFF5B6478];
const List<String> kAvatarEmojis = ['', '🦤', '🦁', '🐯', '🦊', '🐼', '🐸', '🐙', '🦄', '🐬', '🚀', '⚽', '🎮', '🎬', '🎧', '⭐'];

// ---------------------------------------------------------------- isolats
/// Lecture du cache d'une source entièrement hors de l'écran principal (lecture + décodage en une fois).
(List<Item>, String) _loadCache(String path) {
  final raf = File(path).openSync();
  try {
    final first = raf.readSync(16);
    raf.setPositionSync(0);
    // ancien format (un seul bloc JSON) : encore lu tel quel, puis réécrit au nouveau format à la prochaine actualisation
    if (!String.fromCharCodes(first).startsWith('{"v":2')) {
      final d = jsonDecode(decodeBody(raf.readSync(raf.lengthSync())));
      final list = (d is Map ? d['items'] : d) as List? ?? const [];
      final its = list.whereType<Map>().map((e) => Item.fromJson(Map<String, dynamic>.from(e))).toList();
      return (its, d is Map ? '${d['info'] ?? ''}' : '');
    }
    // nouveau format : une ligne d'en-tête puis une fiche par ligne, lue par petits morceaux (peu de mémoire)
    final its = <Item>[];
    var info = '';
    var head = true;
    final pend = BytesBuilder(copy: false);
    void line(List<int> b) {
      if (b.isEmpty) return;
      final m = jsonDecode(utf8.decode(b, allowMalformed: true));
      if (m is! Map) return;
      if (head) {
        head = false;
        info = '${m['info'] ?? ''}';
      } else {
        its.add(Item.fromJson(Map<String, dynamic>.from(m)));
      }
    }

    while (true) {
      final chunk = raf.readSync(1 << 20);
      if (chunk.isEmpty) break;
      var st = 0;
      for (var i = 0; i < chunk.length; i++) {
        if (chunk[i] == 0x0A) {
          if (pend.isNotEmpty) {
            pend.add(Uint8List.sublistView(chunk, st, i));
            line(pend.takeBytes());
          } else {
            line(Uint8List.sublistView(chunk, st, i));
          }
          st = i + 1;
        }
      }
      if (st < chunk.length) pend.add(Uint8List.fromList(Uint8List.sublistView(chunk, st)));
    }
    if (pend.isNotEmpty) line(pend.takeBytes());
    return (its, info);
  } finally {
    raf.closeSync();
  }
}

/// Enregistre la liste d'une source : écrite fiche par fiche dans un fichier temporaire puis renommée
/// (jamais de gros bloc en mémoire, et jamais de cache à moitié écrit si l'appareil s'éteint).
void _saveCache(String path, String info, List<Item> its) {
  final tmp = File('$path.tmp');
  final raf = tmp.openSync(mode: FileMode.write);
  try {
    raf.writeStringSync('${jsonEncode({'v': 2, 'info': info})}\n');
    final sb = StringBuffer();
    for (var i = 0; i < its.length; i++) {
      sb.writeln(jsonEncode(its[i].toJson()));
      if (sb.length > 256 * 1024) {
        raf.writeFromSync(utf8.encode(sb.toString()));
        sb.clear();
      }
    }
    if (sb.isNotEmpty) raf.writeFromSync(utf8.encode(sb.toString()));
  } finally {
    raf.closeSync();
  }
  tmp.renameSync(path);
}

/// Lecture du cache + préparation dans le même isolat (rien n'est recopié entre les deux étapes).
(List<Item>, String, Prepared) _loadPrepared((String, bool, Set<String>, bool) a) {
  final (its, info) = _loadCache(a.$1);
  return (its, info, prepareLibrary((its, a.$2, a.$3, a.$4)));
}

/// Liste prête à afficher : éléments filtrés / regroupés, titres nettoyés et index.
class Prepared {
  final List<Item> items;
  final Map<String, List<Item>> byKind;
  final Map<String, Item> byUrl;
  final Map<String, Map<String, List<Item>>> titles;
  final String fp; // empreinte de la liste brute (savoir si une actualisation n'apporte rien de neuf)
  final Map<String, List<Item>> recent; // « derniers ajouts » par type, triés hors de l'écran principal
  Prepared(this.items, this.byKind, this.byUrl, this.titles, this.fp, [this.recent = const {}]);
}

/// Les 200 derniers ajouts d'une liste (plus récent d'abord).
List<Item> recentOf(List<Item> lst, int want) {
  if (!lst.take(200).any((i) => i.added.isNotEmpty)) return lst.reversed.take(want).toList();
  final keyed = [for (final i in lst) (i.addedInt, i)]..sort((a, b) => b.$1.compareTo(a.$1));
  return [for (final e in keyed.take(want)) e.$2];
}

/// Empreinte rapide (liens + noms) : deux listes identiques donnent la même.
String libFingerprint(List<Item> its) {
  var h = 0x811c9dc5;
  for (final it in its) {
    for (final c in it.url.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xFFFFFFFF;
    }
    for (final c in it.name.codeUnits) {
      h = ((h ^ c) * 0x01000193) & 0xFFFFFFFF;
    }
    h = ((h ^ 0x7c) * 0x01000193) & 0xFFFFFFFF;
  }
  return '${its.length}:${h.toRadixString(16)}';
}

/// Résultat d'une actualisation complète faite hors de l'écran principal.
class RefreshOut {
  final Prepared? prep; // null = rien de neuf
  final List<Item> raw;
  final String info, head, fp;
  final Map<String, String> failed;
  final Map<String, dynamic> patch; // valeurs à reporter dans la source (jeton Jellyfin…)
  final int count;
  RefreshOut(this.prep, this.raw, this.info, this.head, this.fp, this.failed, this.patch, this.count);
}

/// Télécharge, analyse, enregistre et prépare une source — tout dans un isolat : l'écran reste fluide.
Future<RefreshOut> refreshWorker(Map<String, dynamic> a) async {
  inWorker = true;
  final src = Map<String, dynamic>.from(a['src'] as Map);
  final cachePath = '${a['cache']}';
  List<Item> its;
  var info = '';
  var head = '';
  var failed = <String, String>{};
  final patch = <String, dynamic>{};
  final type = '${src['type']}';
  if (type == 'xtream') {
    final cl = XtreamClient.of(src);
    (its, info) = await cl.loadAll();
    failed = Map<String, String>.from(cl.failed);
    if (failed.isNotEmpty) {
      // rubrique non reçue : on garde celle de la dernière liste enregistrée au lieu de la vider
      try {
        if (File(cachePath).existsSync()) {
          final (old, _) = _loadCache(cachePath);
          its = [...its, ...old.where((i) => failed.containsKey(i.kind))];
        }
      } catch (_) {}
    }
  } else if (type == 'jellyfin') {
    final cl = JellyfinClient.of(src);
    (its, info) = await cl.loadAll();
    patch['token'] = cl.token;
    patch['uid'] = cl.uid;
    patch['device'] = cl.deviceId;
  } else {
    final loc = '${src['url']}'.trim();
    if (httpSchemeRe.hasMatch(loc)) {
      // téléchargée directement dans un fichier (pas de double copie en mémoire), puis analysée
      final tmp = '$cachePath.m3u.tmp';
      try {
        await downloadToFile(loc, tmp);
        (its, head) = _parseM3uFile(tmp);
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
  info = [info, 'Mise à jour : ${fmtDate(now.toIso8601String())} ${fmtHm(now)}'].where((e) => e.isNotEmpty).join('\n');
  _saveCache(cachePath, info, its);
  final fp = libFingerprint(its);
  final same = fp == '${a['oldFp']}';
  final prep = same ? null : prepareLibrary((its, a['kids'] == true, Set<String>.from(a['hidden'] as List), a['dedupe'] != false));
  return RefreshOut(prep, same ? const [] : its, info, head, fp, failed, patch, its.length);
}

/// Fonction de premier niveau (exécutable dans un isolat).
Prepared prepareLibrary((List<Item>, bool, Set<String>, bool) a) {
  final (raw, kids, hidden, dedupe) = a;
  var its = raw;
  if (kids) its = raw.where((i) => !adultRe.hasMatch('${i.group} ${i.name}')).toList();
  if (hidden.isNotEmpty) its = its.where((i) => !hidden.contains(i.group)).toList();
  if (dedupe) its = groupVariants(its);
  final byKind = <String, List<Item>>{'live': [], 'movie': [], 'series': []};
  final byUrl = <String, Item>{};
  final titles = <String, Map<String, List<Item>>>{'movie': {}, 'series': {}};
  // quelques centaines de catégories pour des dizaines de milliers d'éléments : nom lisible calculé une fois
  final pretty = <String, String>{};
  String prettyOf(String g) => pretty[g] ??= prettyGroup(g);
  for (final it in its) {
    byUrl[it.url] = it;
    if (it.kind == 'movie' || it.kind == 'series') {
      final (t, y) = cleanTitle(it.name);
      it.title = t;
      it.year = y;
      it.q = norm('${it.name} $t');
      final rv = double.tryParse(it.rating);
      it.ratingStr = (rv != null && rv > 0) ? (rv > 10 ? rv / 10 : rv).toStringAsFixed(1) : '';
      final pg = prettyOf(it.group);
      it.sub = it.year.isEmpty ? pg : (pg.isEmpty ? it.year : '${it.year} · $pg');
      titles[it.kind]!.putIfAbsent(titleKey(t), () => []).add(it);
    } else {
      // regroupée : nom affiché déjà calculé par groupVariants (displayName)
      it.title = it.grouped ? (it.title.isNotEmpty ? it.title : displayName(it.name)) : stripLeadTags(it.name);
      it.q = norm('${it.name} ${it.title}');
      it.sub = prettyOf(it.group);
    }
    byKind.putIfAbsent(it.kind, () => []).add(it);
  }
  return Prepared(its, byKind, byUrl, titles, libFingerprint(raw),
      {for (final e in byKind.entries) e.key: recentOf(e.value, 200)});
}

class CatTile {
  final String kind;
  final String group;
  final String name;
  final String sub;
  final String logo;
  final bool special;
  const CatTile({required this.kind, this.group = '', required this.name, this.sub = '', this.logo = '', this.special = false});
}

class ContinueEntry {
  final String url;
  final PlayItem item;
  final String title;
  final String sub;
  final String logo;
  final double progress;
  final Item? lib;
  const ContinueEntry({required this.url, required this.item, required this.title, required this.sub,
      required this.logo, required this.progress, this.lib});
}

class AppState extends ChangeNotifier {
  late SharedPreferences _prefs;
  late Directory _dir;
  Map<String, dynamic> cfg = {};

  // bibliothèque
  List<Item> _raw = [];
  String _fp = ''; // empreinte de la liste affichée
  List<Item> items = [];
  Map<String, List<Item>> byKind = {'live': [], 'movie': [], 'series': []};
  Map<String, Item> byUrl = {};
  final Map<String, Map<String, List<Item>>> _titles = {'movie': {}, 'series': {}};
  final Map<String, Set<String>> _actorIndex = {};
  String sourceInfo = '';
  bool loading = false;

  /// Vrai dès que la liste de la source courante a été chargée au moins une fois (cache ou réseau).
  bool ready = false;
  String? error;
  int libVersion = 0;
  final Set<String> _retried = {};

  Map<String, dynamic>? currentSource;
  late StreamStats stats;
  int cores = 0, ramMb = 0;
  String hwTier = 'mid';
  final List<String> appLog = [];
  final SystemInfo sys = SystemInfo();
  SessionGuard? _session;
  String currentPage = 'Accueil';
  /// Fermeture inattendue lors de la session précédente (affichée dans Paramètres → Journal).
  String? lastCrash;
  AppLifecycleListener? _life;
  final Map<String, Map<String, dynamic>> guides = {};
  final Map<String, Future<void>> _guideLoading = {};
  AdminServer? admin;
  Timer? _maintT;
  /// Liste complète (avant catégories masquées et regroupement) : administration web.
  List<Item> get rawItems => _raw;
  Map<String, dynamic>? profile;
  Set<String> favorites = {};

  final Map<String, Map<String, dynamic>> _metaMem = {};
  final Map<String, List<Map<String, dynamic>>> _listMem = {};
  final Map<String, Future<List<Map<String, dynamic>>>> _listPending = {};
  late final DownloadManager downloads = DownloadManager(this);
  late final Updater updater = Updater(this);
  final Map<String, Future<Map<String, dynamic>?>> _metaPending = {};
  Timer? _saveTimer;

  // ------------------------------------------------------------ init
  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    _dir = await getApplicationSupportDirectory();
    DiskImage.dir = '${_dir.path}/images';
    for (final d in ['cache', 'meta']) {
      await Directory('${_dir.path}/$d').create(recursive: true);
    }
    await sys.load();
    try {
      final j = File('${_dir.path}/journal.log');
      if (await j.exists()) {
        final lines = await j.readAsLines();
        appLog.addAll(lines.skip(lines.length > 300 ? lines.length - 300 : 0));
      }
    } catch (_) {}
    _session = SessionGuard(_dir);
    final prevPage = await _session!.previousCrash();
    if (prevPage != null) {
      final exits = await sys.lastExits();
      lastCrash = 'Fermeture inattendue (page « $prevPage ») : ${exits.isEmpty ? 'raison non fournie par l’appareil' : exits.first}';
      log('⚠ $lastCrash');
    }
    log('Démarrage $kAppVersion — ${sys.isTv ? 'TV' : Platform.operatingSystem}, '
        '${sys.totalMb > 0 ? '${sys.totalMb} Mo de mémoire (${sys.availMb} Mo libres)' : ''}${sys.lowRam ? ', appareil « faible mémoire »' : ''}');
    _session!.mark(open: true, page: currentPage);
    _life = AppLifecycleListener(
      onHide: () => _session?.mark(open: false, page: currentPage),
      onPause: () => _session?.mark(open: false, page: currentPage),
      onShow: () => _session?.mark(open: true, page: currentPage),
      onResume: () => _session?.mark(open: true, page: currentPage),
      onDetach: () => _session?.mark(open: false, page: currentPage),
    );
    String? saved;
    try {
      saved = _prefs.getString('config');
      if (saved != null) cfg = Map<String, dynamic>.from(jsonDecode(saved) as Map);
    } catch (_) {}
    final migrated = saved == null && Platform.isWindows && await _importOldWindows();
    cfg.putIfAbsent('sources', () => <dynamic>[]);
    cfg.putIfAbsent('tmdb_key', () => '');
    cfg.putIfAbsent('lang', () => 'fr-FR');
    cfg.putIfAbsent('pdata', () => <String, dynamic>{});
    cfg.putIfAbsent('downloads', () => <dynamic>[]);
    cfg.putIfAbsent('buffer_min', () => 0);
    cfg.putIfAbsent('live_cache', () => 3);
    _ensureSettings();
    stats = StreamStats(Map<String, dynamic>.from((cfg['stream_stats'] as Map?) ?? {}));
    cfg['stream_stats'] = stats.d;
    final hw = hardware();
    cores = hw.$1;
    ramMb = hw.$2;
    hwTier = hw.$3;
    if ((cfg['profiles'] as List?)?.isNotEmpty != true) {
      cfg['profiles'] = [
        {'id': 'p1', 'name': 'Principal', 'color': kAvatarColors[0], 'emoji': '🦤', 'kids': false, 'pin': ''}
      ];
    }
    for (final p in profiles) {
      _pd(p['id'] as String);
    }
    final last = profiles.where((p) => p['id'] == cfg['current_profile']).toList();
    if (profiles.length == 1 && '${profiles.first['pin'] ?? ''}'.isEmpty) {
      selectProfile(profiles.first['id'] as String, notify: false);
    } else if (last.isNotEmpty && '${last.first['pin'] ?? ''}'.isEmpty && !askProfileAtStart) {
      selectProfile(last.first['id'] as String, notify: false);
    }
    downloads.init();
    _maintT = Timer.periodic(const Duration(minutes: 10), (_) => maintenanceTick());
    // actualisation automatique en attente : retentée toutes les 2 minutes, dès que la télécommande est au repos
    _idleT = Timer.periodic(const Duration(minutes: 2), (_) => _idleRefresh());
    if ((cfg['admin'] as Map)['enabled'] == true) unawaited(setAdmin(true));
    final srcs = iptvSources;
    if (srcs.isNotEmpty) {
      final sid = srcs.any((s) => s['id'] == cfg['last_source']) ? cfg['last_source'] as String : srcs.first['id'] as String;
      unawaited(setSource(sid));
    }
    if (localSources.isNotEmpty) unawaited(loadLocal());
    if (migrated) save(now: true);
  }

  // ------------------------------------------------------------ bibliothèque locale (Jellyfin), séparée de l'IPTV
  List<Item> localItems = [];
  Map<String, List<Item>> localByKind = {'movie': [], 'series': []};
  bool localLoading = false;
  List<Map<String, dynamic>> get iptvSources => sources.where((x) => x['type'] != 'jellyfin').toList();
  List<Map<String, dynamic>> get localSources => sources.where((x) => x['type'] == 'jellyfin').toList();
  bool isLocal(Item it) => it.streamId.startsWith('jf:') || it.seriesId.startsWith('jf:');

  /// Les derniers ajouts locaux (plus récents d'abord).
  List<Item> localRecent(String kind, int n) => recentOf(localByKind[kind] ?? const [], n);

  /// Charge les serveurs Jellyfin (depuis l'enregistrement, ou depuis le serveur si [force] ou rien d'enregistré).
  int _localTok = 0;
  Future<void> loadLocal({String? only, bool force = false}) async {
    final srcs = localSources;
    final tok = ++_localTok; // un chargement plus récent remplace celui-ci
    localLoading = true;
    notifyListeners();
    final per = <String, List<Item>>{};
    for (final src in srcs) {
      final sid = '${src['id']}';
      final path = _cachePath(sid);
      final cached = File(path).existsSync();
      final net = !cached || (force && (only == null || only == sid));
      try {
        if (!net) {
          final (its, _) = await compute(_loadCache, path);
          per[sid] = its;
          continue;
        }
        final res = await compute(refreshWorker, <String, dynamic>{
          'src': Map<String, dynamic>.from(src), 'cache': path, 'kids': false,
          'hidden': const <String>[], 'dedupe': false, 'oldFp': '',
        });
        res.patch.forEach((k, v) => src[k] = v);
        src['updated_ts'] = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        save();
        per[sid] = res.raw;
        log('Jellyfin « ${src['name']} » : ${res.raw.length} films et séries');
        final urls = [for (final i in res.raw) if (i.logo.isNotEmpty) i.logo];
        unawaited(DiskImage.prefetch(urls, parallel: 6, max: 3000).then((n) {
          if (n > 0) log('Jellyfin : $n jaquettes mises en cache');
        }));
      } catch (e) {
        log('⚠ Jellyfin « ${src['name']} » injoignable : $e');
        if (cached) {
          try {
            per[sid] = (await compute(_loadCache, path)).$1;
          } catch (_) {}
        }
      }
    }
    // même préparation que la liste IPTV (titre propre, année, recherche) + filtre du profil enfant
    final raw = [for (final l in per.values) ...l];
    final prep = raw.isEmpty
        ? null
        : await compute(prepareLibrary, (raw, profile?['kids'] == true, <String>{}, false));
    if (tok != _localTok) return;
    final all = prep?.items ?? const <Item>[];
    localItems = all;
    localByKind = {
      'movie': prep?.byKind['movie'] ?? [],
      'series': prep?.byKind['series'] ?? [],
    };
    for (final it in all) {
      byUrl[it.url] = it;
    }
    libVersion++;
    localLoading = false;
    notifyListeners();
  }

  bool get askProfileAtStart => profiles.length > 1;
  List<Map<String, dynamic>> get sources => (cfg['sources'] as List).cast<Map<String, dynamic>>();
  List<Map<String, dynamic>> get profiles =>
      (cfg['profiles'] as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  String get userTmdbKey => '${cfg['tmdb_key'] ?? ''}';
  String get tmdbKey => userTmdbKey.trim().isNotEmpty ? userTmdbKey.trim() : kTmdbBuiltin;
  int get bufferMin => (cfg['buffer_min'] as num?)?.toInt() ?? 0;
  int get liveCacheSecs => (cfg['live_cache'] as num?)?.toInt() ?? 3;
  Directory get dataDir => _dir;

  /// Téléchargements hors ligne (retirés de la version App Store : règle 5.2.3 d'Apple).
  bool get downloadsEnabled => !(kStoreBuild && Platform.isIOS);
  String get lang => '${cfg['lang'] ?? 'fr-FR'}';

  Map<String, dynamic> _pd(String pid) {
    final all = cfg['pdata'] as Map<String, dynamic>;
    final d = Map<String, dynamic>.from((all[pid] as Map?) ?? {});
    d.putIfAbsent('favorites', () => <dynamic>[]);
    d.putIfAbsent('progress', () => <String, dynamic>{});
    d.putIfAbsent('live_hist', () => <String, dynamic>{});
    d['progress'] = Map<String, dynamic>.from(d['progress'] as Map);
    d['live_hist'] = Map<String, dynamic>.from(d['live_hist'] as Map);
    all[pid] = d;
    return d;
  }

  Map<String, dynamic> get pdata => _pd('${profile?['id'] ?? 'p1'}');
  Map<String, dynamic> get progress => pdata['progress'] as Map<String, dynamic>;
  Map<String, dynamic> get liveHist => pdata['live_hist'] as Map<String, dynamic>;

  void save({bool now = false}) {
    if (profile != null) pdata['favorites'] = favorites.toList()..sort();
    _saveTimer?.cancel();
    void doSave() => _prefs.setString('config', jsonEncode(cfg));
    if (now) {
      doSave();
    } else {
      _saveTimer = Timer(const Duration(seconds: 2), doSave);
    }
  }

  // ------------------------------------------------------------ profils
  void selectProfile(String pid, {bool notify = true}) {
    if (profile != null) pdata['favorites'] = favorites.toList();
    final p = profiles.firstWhere((e) => e['id'] == pid, orElse: () => profiles.first);
    final kidsChanged = (profile?['kids'] == true) != (p['kids'] == true);
    profile = p;
    cfg['current_profile'] = p['id'];
    favorites = ((pdata['favorites'] as List?) ?? []).map((e) => '$e').toSet();
    save();
    if (kidsChanged) {
      unawaited(_rebuild(hideFirst: true));
    } else if (notify) {
      notifyListeners();
    }
  }

  void logoutProfile() {
    save(now: true);
    profile = null;
    notifyListeners();
  }

  void upsertProfile(Map<String, dynamic> p) {
    final list = cfg['profiles'] as List;
    final i = list.indexWhere((e) => (e as Map)['id'] == p['id']);
    if (i >= 0) {
      list[i] = p;
    } else {
      list.add(p);
    }
    _pd(p['id'] as String);
    if (profile?['id'] == p['id']) profile = p;
    save();
    notifyListeners();
  }

  void deleteProfile(String pid) {
    (cfg['profiles'] as List).removeWhere((e) => (e as Map)['id'] == pid);
    (cfg['pdata'] as Map).remove(pid);
    if (profile?['id'] == pid) profile = null;
    save();
    notifyListeners();
  }

  // ------------------------------------------------------------ sources
  String _cachePath(String sid) => '${_dir.path}/cache/$sid.json';

  Future<void> setSource(String sid, {bool force = false}) async {
    final i = sources.indexWhere((s) => s['id'] == sid);
    if (i < 0) return;
    // Jellyfin ne remplace jamais la liste IPTV : il alimente la bibliothèque « locale », à côté
    if (sources[i]['type'] == 'jellyfin') {
      await loadLocal(only: sid, force: force);
      return;
    }
    // fiche toujours modifiable (une source tout juste ajoutée pouvait n'accepter que du texte)
    var src = sources[i];
    try {
      src['updated_ts'] = src['updated_ts'];
    } catch (_) {
      src = sources[i] = Map<String, dynamic>.of(src);
    }
    final changed = currentSource?['id'] != sid;
    currentSource = src;
    cfg['last_source'] = sid;
    save();
    error = null;
    final f = File(_cachePath(sid));
    if (!force && await f.exists()) {
      // l'écran affiche « Chargement… » pendant la lecture du cache (jamais un écran vide)
      loading = true;
      notifyListeners();
      try {
        final sw = Stopwatch()..start();
        final (its, info, prep) =
            await compute(_loadPrepared, (f.path, profile?['kids'] == true, _hiddenSet(), pset['dedupe'] != false));
        _install(its, info, prep);
        log('Liste « ${src['name']} » ouverte depuis le cache en ${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1)} s (${its.length} éléments)');
        loading = false;
        ready = true;
        notifyListeners();
        // liste Xtream enregistrée incomplète (chaînes ou séries manquantes) : nouvel essai en arrière-plan, une fois
        // (pas à chaque démarrage : seulement si la liste date de plus de 6 h — sinon le serveur n'en a simplement pas)
        final age = DateTime.now().millisecondsSinceEpoch ~/ 1000 - ((src['updated_ts'] as num?)?.toInt() ?? 0);
        if (src['type'] == 'xtream' && !_retried.contains(sid) && age > 6 * 3600 &&
            ((byKind['live'] ?? const []).isEmpty || (byKind['series'] ?? const []).isEmpty)) {
          _retried.add(sid);
          log('Liste enregistrée incomplète : nouveau chargement depuis le serveur');
          unawaited(setSource(sid, force: true));
        }
        return;
      } catch (_) {}
    }
    if (changed) _applyLibrary([], '');
    loading = true;
    notifyListeners();
    try {
      final sw = Stopwatch()..start();
      // Tout le travail (téléchargement, analyse, enregistrement, préparation) se fait hors de l'écran principal :
      // l'interface reste fluide pendant l'actualisation, y compris sur une TV modeste.
      final res = await compute(refreshWorker, <String, dynamic>{
        'src': Map<String, dynamic>.from(src),
        'cache': _cachePath(sid),
        'kids': profile?['kids'] == true,
        'hidden': _hiddenSet().toList(),
        'dedupe': pset['dedupe'] != false,
        'oldFp': changed ? '' : _fp,
      });
      if (res.head.isNotEmpty) _noteEpgHeader(src, res.head);
      res.patch.forEach((k, v) => src[k] = v); // jeton Jellyfin gardé : les liens enregistrés restent valides
      if (res.failed.isNotEmpty) {
        const names = {'live': 'chaînes TV', 'movie': 'films', 'series': 'séries'};
        for (final e in res.failed.entries) {
          log('⚠ ${names[e.key]} non reçues du serveur Xtream : ${e.value}');
        }
        error = "Le serveur n'a pas envoyé les ${res.failed.keys.map((k) => names[k]).join(' et ')}"
            ". Réessayez avec « Actualiser » dans quelques minutes.";
      }
      src['updated_ts'] = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      save();
      if (currentSource?['id'] == sid) {
        final prep = res.prep;
        if (prep == null) {
          sourceInfo = res.info;
          log('Actualisation : aucune nouveauté (${res.count} éléments, ${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1)} s)');
        } else {
          final before = _raw.length;
          _install(res.raw, res.info, prep);
          log('Actualisation en ${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1)} s : ${res.count} éléments'
              '${before > 0 ? ' (${res.count - before >= 0 ? '+' : ''}${res.count - before})' : ''}');
          if (src['type'] == 'jellyfin') {
            final urls = [for (final i in res.raw) if (i.logo.isNotEmpty) i.logo];
            unawaited(DiskImage.prefetch(urls, parallel: 6, max: 3000).then((n) {
              if (n > 0) log('Jellyfin : $n jaquettes mises en cache');
            }));
          }
        }
      }
    } catch (e) {
      error = 'Impossible de charger « ${src['name']} » : $e';
    } finally {
      loading = false;
      ready = true;
      notifyListeners();
    }
  }

  /// Premier lancement sur Windows : reprend la configuration de l'ancienne version (sources, profils, favoris,
  /// reprise de lecture, réglages), enregistrée dans %APPDATA%\\IPTVPlayer\\config.json. Les listes M3U
  /// copiées par l'ancienne version sont recopiées ici, pour rester lisibles même après sa désinstallation.
  Future<bool> _importOldWindows() async {
    final appData = Platform.environment['APPDATA'];
    if (appData == null || appData.isEmpty) return false;
    return importOldConfig(File('$appData\\IPTVPlayer\\config.json'));
  }

  /// Reprend une configuration de l'ancienne version Windows. Renvoie vrai si elle a été reprise.
  @visibleForTesting
  Future<bool> importOldConfig(File f) async {
    try {
      if (!await f.exists()) return false;
      final old = Map<String, dynamic>.from(jsonDecode(await f.readAsString()) as Map);
      if (old['sources'] is! List) return false;
      final srcs = <Map<String, dynamic>>[];
      for (final x in old['sources'] as List) {
        if (x is! Map) continue;
        final src = Map<String, dynamic>.from(x);
        final loc = '${src['url'] ?? ''}';
        if (src['type'] == 'm3u' && loc.isNotEmpty && !httpSchemeRe.hasMatch(loc)) {
          // liste copiée par l'ancienne version : recopiée dans le dossier de cette application
          try {
            src['url'] = await savePlaylist(_dir, '${src['id']}', await File(loc).readAsBytes());
          } catch (_) {}
        }
        srcs.add(src);
      }
      old
        ..['sources'] = srcs
        ..remove('stream_stats')
        ..remove('admin');
      cfg = old;
      log('Configuration reprise de l’ancienne version Windows : ${srcs.length} source(s)');
      return true;
    } catch (e) {
      log('Ancienne configuration Windows illisible : $e');
      return false;
    }
  }

  /// Image personnelle de fond d'écran (chemin complet), ou vide.
  String get customWallpaper {
    final f = '${cfg['wallpaper_file'] ?? ''}';
    return f.isEmpty ? '' : '${_dir.path}/wallpaper/$f';
  }

  /// Fond d'écran choisi : code d'un fond intégré, 'custom', ou 'none'.
  String get wallpaper {
    final w = '${pset['wallpaper'] ?? 'none'}';
    if (w == 'custom') return customWallpaper.isNotEmpty ? w : 'none';
    return isBuiltinWallpaper(w) ? w : 'none';
  }

  /// Image personnelle (glissée sur la fenêtre ou choisie) : copiée dans l'application et choisie aussitôt.
  Future<void> setCustomWallpaper(List<int> bytes, String name) async {
    if (bytes.isEmpty || bytes.length > 40 * 1024 * 1024) throw const FormatException('image trop lourde ou vide');
    final d = Directory('${_dir.path}/wallpaper');
    await d.create(recursive: true);
    final ext = (wallpaperFileRe.firstMatch(name)?.group(1) ?? 'jpg').toLowerCase();
    // nom nouveau à chaque fois : l'ancienne image n'est pas reprise du cache d'images
    final file = 'perso-${DateTime.now().millisecondsSinceEpoch}.$ext';
    await File('${d.path}/$file').writeAsBytes(bytes, flush: true);
    final old = '${cfg['wallpaper_file'] ?? ''}';
    cfg['wallpaper_file'] = file;
    if (old.isNotEmpty && old != file) {
      try {
        await File('${d.path}/$old').delete();
      } catch (_) {}
    }
    setSetting('wallpaper', 'custom');
    log("Fond d'écran personnel : $name");
  }

  /// Liste M3U déposée sur la fenêtre ou ouverte avec l'application (ordinateur). Renvoie le nom de la source.
  Future<String> importPlaylistFile(String path) async {
    final f = File(path);
    final bytes = await f.readAsBytes();
    final id = newId();
    final file = await savePlaylist(_dir, id, bytes);
    final base = f.uri.pathSegments.isEmpty ? 'Ma liste' : Uri.decodeComponent(f.uri.pathSegments.last);
    final name = base.replaceAll(RegExp(r'\.(m3u8?|txt)$', caseSensitive: false), '');
    addSource({'id': id, 'type': 'm3u', 'name': name.isEmpty ? 'Ma liste' : name, 'url': file, 'file': base});
    log('Liste ajoutée depuis un fichier : $base');
    return name;
  }

  void addSource(Map<String, dynamic> src) {
    sources.add(Map<String, dynamic>.of(src));
    save();
    setSource(src['id'] as String, force: true);
  }

  /// Vrai si [sid] est un serveur Jellyfin (bibliothèque locale).
  bool isLocalSource(String sid) => sources.any((x) => x['id'] == sid && x['type'] == 'jellyfin');

  Future<void> deleteSource(String sid) async {
    sources.removeWhere((s) => s['id'] == sid);
    try {
      await File(_cachePath(sid)).delete();
    } catch (_) {}
    try {
      await File('${_dir.path}/playlists/$sid.m3u').delete();
    } catch (_) {}
    if (currentSource?['id'] == sid) {
      currentSource = null;
      _applyLibrary([], '');
      if (iptvSources.isNotEmpty) unawaited(setSource(iptvSources.first['id'] as String));
    }
    unawaited(loadLocal());
    save();
    notifyListeners();
  }

  // ------------------------------------------------------------ bibliothèque
  void _applyLibrary(List<Item> raw, String info) =>
      _install(raw, info, prepareLibrary((raw, profile?['kids'] == true, _hiddenSet(), pset['dedupe'] != false)));

  int _rebuildTok = 0;

  /// Reconstruit la bibliothèque affichée (profil enfant, doublons, catégories masquées) sans bloquer l'écran :
  /// la liste enregistrée est relue et préparée dans un isolat.
  Future<void> _rebuild({bool hideFirst = false}) async {
    if (localSources.isNotEmpty) unawaited(loadLocal()); // filtre du profil enfant aussi sur Jellyfin
    final sid = '${currentSource?['id'] ?? ''}';
    final tok = ++_rebuildTok;
    if (sid.isEmpty || _raw.isEmpty || !File(_cachePath(sid)).existsSync()) {
      _applyLibrary(_raw, sourceInfo);
      notifyListeners();
      return;
    }
    if (hideFirst) {
      // profil enfant : on retire tout de suite l'ancien contenu, avant de le remplacer
      items = [];
      byKind = {'live': [], 'movie': [], 'series': []};
      byUrl = {};
      libVersion++;
      loading = true;
      notifyListeners();
    }
    try {
      final (its, info, prep) = await compute(
          _loadPrepared, ('${_cachePath(sid)}', profile?['kids'] == true, _hiddenSet(), pset['dedupe'] != false));
      if (tok == _rebuildTok && '${currentSource?['id']}' == sid) _install(its, info, prep);
    } catch (e) {
      log('Reconstruction de la liste impossible : $e');
    } finally {
      if (tok == _rebuildTok) {
        loading = false;
        notifyListeners();
      }
    }
  }

  Set<String> _hiddenSet() => ((cfg['hidden_groups'] as List?) ?? const []).map((e) => '$e').toSet();

  void _install(List<Item> raw, String info, Prepared prep) {
    _raw = raw;
    _fp = prep.fp;
    sourceInfo = info;
    items = prep.items;
    byKind = prep.byKind;
    byUrl = prep.byUrl;
    for (final it in localItems) {
      byUrl[it.url] = it;
    }
    _titles
      ..clear()
      ..addAll(prep.titles);
    _remapSaved();
    libVersion++;
    _recentMemo.clear();
    _derived.clear();
    prep.recent.forEach((k, v) => _recentMemo[k] = (libVersion, v));
  }

  // Tri « derniers ajouts » calculé une seule fois par version de bibliothèque
  // (avant : la liste entière était retriée à chaque reconstruction de la page → blocage sur TV).
  final Map<String, (int, List<Item>)> _recentMemo = {};
  final Map<String, (int, List<CatTile>)> _catMemo = {};

  List<Item> recent(String kind, int n) {
    final memo = _recentMemo[kind];
    if (memo != null && memo.$1 == libVersion && memo.$2.length >= n) return memo.$2.take(n).toList();
    final top = recentOf(byKind[kind] ?? [], max(n, 200));
    _recentMemo[kind] = (libVersion, top);
    return top.take(n).toList();
  }

  // Listes dérivées, calculées une fois par version de bibliothèque : les pages les relisent à chaque reconstruction.
  final Map<String, (int, Object)> _derived = {};
  T _memo<T extends Object>(String key, T Function() compute) {
    final m = _derived[key];
    if (m != null && m.$1 == libVersion) return m.$2 as T;
    final v = compute();
    _derived[key] = (libVersion, v);
    return v;
  }

  /// Tous les titres d'un type, les plus récents d'abord (ne pas modifier la liste renvoyée).
  List<Item> newestFirst(String kind) => _memo('new|$kind',
      () => List<Item>.of(byKind[kind] ?? const [])..sort((a, b) => b.addedInt.compareTo(a.addedInt)));

  /// Tous les titres d'un type, les mieux notés d'abord (ne pas modifier la liste renvoyée).
  List<Item> topRated(String kind) => _memo('top|$kind', () {
        final l = [for (final i in byKind[kind] ?? const <Item>[]) (double.tryParse(i.ratingStr) ?? 0, i)]
          ..sort((a, b) => b.$1.compareTo(a.$1));
        return [for (final e in l) e.$2];
      });

  /// Titres d'une catégorie (genre), dans l'ordre du fournisseur (ne pas modifier la liste renvoyée).
  List<Item> inGroup(String kind, String group) =>
      _memo('groups|$kind', () {
        final m = <String, List<Item>>{};
        for (final i in byKind[kind] ?? const <Item>[]) {
          (m[i.group] ??= []).add(i);
        }
        return m;
      })[group] ??
      const [];

  Item? matchTitle(String kind, String title, [String original = '', String year = '']) {
    for (final t in [title, original]) {
      if (t.isEmpty) continue;
      final c = _titles[kind]?[titleKey(t)];
      if (c != null && c.isNotEmpty) {
        if (year.isNotEmpty) {
          for (final x in c) {
            if (x.year == year) return x;
          }
        }
        return c.first;
      }
    }
    // pas dans la liste IPTV : peut-être dans Jellyfin (bibliothèque locale)
    for (final t in [title, original]) {
      if (t.isEmpty) continue;
      final k = titleKey(t);
      final hits = (localByKind[kind] ?? const <Item>[]).where((i) => titleKey(i.title) == k).toList();
      if (hits.isEmpty) continue;
      return hits.firstWhere((x) => year.isNotEmpty && x.year == year, orElse: () => hits.first);
    }
    return null;
  }

  List<Item> titlesWithActor(String name) {
    final urls = _actorIndex[norm(name)] ?? {};
    return [...items, ...localItems].where((i) => urls.contains(i.url)).toList();
  }

  static final _yearRe = RegExp(r'^(19|20)\d\d$');

  /// Recherche par mots du titre et/ou par année (« 2024 », « dune 2021 »).
  /// [local] : dans Jellyfin au lieu de la liste IPTV.
  List<Item> search(String query, String kind, {int limit = 80, bool local = false}) {
    final terms = norm(query).split(whitespaceRe).where((e) => e.isNotEmpty).toList();
    if (terms.isEmpty) return [];
    final years = terms.where(_yearRe.hasMatch).toList();
    final words = terms.where((t) => !_yearRe.hasMatch(t)).toList();
    final pool = (local ? localByKind : byKind)[kind] ?? const <Item>[];
    bool ok(Item i) {
      if (!words.every(i.q.contains)) return false;
      for (final y in years) {
        if (i.year != y && !i.q.contains(y)) return false;
      }
      return true;
    }

    return pool.where(ok).take(limit).toList();
  }

  List<Item> trendingChannels(int n) => _memo(
      'chan|$n|${profile?['id']}|${Object.hashAllUnordered(favorites)}|${Object.hashAll(liveHist.values)}',
      () => _trendingChannels(n));

  List<Item> _trendingChannels(int n) {
    final live = byKind['live'] ?? [];
    if (live.isEmpty) return [];
    final out = <Item>[];
    final seen = <String>{};
    final hist = liveHist.entries.toList()..sort((a, b) => (b.value as num).compareTo(a.value as num));
    for (final e in hist) {
      final it = byUrl[e.key];
      if (it != null && it.kind == 'live' && seen.add(it.url)) out.add(it);
    }
    for (final i in live) {
      if (favorites.contains(i.url) && seen.add(i.url)) out.add(i);
    }
    final counts = <String, int>{};
    for (final i in live) {
      if (i.country != 'ZZ') counts[i.country] = (counts[i.country] ?? 0) + 1;
    }
    String? top;
    if (counts.isNotEmpty) top = (counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;
    for (final i in live) {
      if (out.length >= n) break;
      if ((top == null || i.country == top) && seen.add(i.url)) out.add(i);
    }
    return out.take(n).toList();
  }

  List<CatTile> categories(String kind, {int limit = 10000, bool special = false}) {
    final mk = '$kind|$limit|$special';
    final memo = _catMemo[mk];
    if (memo != null && memo.$1 == libVersion) return memo.$2;
    final r = _categories(kind, limit: limit, special: special);
    _catMemo[mk] = (libVersion, r);
    return r;
  }

  List<CatTile> _categories(String kind, {int limit = 10000, bool special = false}) {
    final pool = byKind[kind] ?? [];
    final counts = <String, int>{};
    final firstImg = <String, String>{};
    for (final i in pool) {
      counts[i.group] = (counts[i.group] ?? 0) + 1;
      if (i.logo.isNotEmpty) firstImg.putIfAbsent(i.group, () => i.logo);
    }
    final unit = kind == 'live' ? 'chaîne' : 'titre';
    final out = <CatTile>[];
    if (special) {
      out.add(CatTile(kind: kind, special: true, name: {
            'movie': 'Films par catégories', 'series': 'Séries par catégories', 'live': 'Chaînes par catégories'
          }[kind]!));
    }
    final order = {for (final (i, g) in ((cfg['group_order'] as List?) ?? const []).indexed) '$g': i};
    final entries = counts.entries.toList()
      ..sort((a, b) {
        final oa = order[a.key] ?? 1000000, ob = order[b.key] ?? 1000000;
        return oa != ob ? oa.compareTo(ob) : b.value.compareTo(a.value);
      });
    for (final e in entries.take(limit)) {
      final cc = kind == 'live' ? detectCountry(group: e.key) : 'ZZ';
      final u = e.value > 1 ? '${unit}s' : unit;
      out.add(CatTile(
          kind: kind, group: e.key, name: prettyGroup(e.key),
          sub: cc != 'ZZ' ? '${countryName(cc)} · ${e.value} $u' : '${e.value} $u', logo: firstImg[e.key] ?? ''));
    }
    return out;
  }

  // ------------------------------------------------------------ favoris / reprise
  bool isFav(String url) => favorites.contains(url);

  void toggleFavorite(String url) {
    if (!favorites.remove(url)) {
      favorites.add(url);
      final it = byUrl[url];
      final k = it == null ? null : stableKey(it);
      if (k != null) (cfg['fav_keys'] as Map)[url] = k;
    }
    save();
    notifyListeners();
  }

  void noteLive(PlayItem it) {
    if (it.kind != 'live' || profile == null) return;
    final h = liveHist;
    h[it.url] = ((h[it.url] as num?) ?? 0) + 1;
    if (h.length > 300) {
      final e = h.entries.toList()..sort((a, b) => (a.value as num).compareTo(b.value as num));
      for (final x in e.take(h.length - 300)) {
        h.remove(x.key);
      }
    }
    save();
  }

  void saveProgress(PlayItem it, int pos, int len) {
    if (it.kind == 'live' || len <= 0) return;
    final done = pos / len >= 0.95;
    progress[it.url] = {
      'pos': pos, 'len': len, 't': DateTime.now().millisecondsSinceEpoch, 'done': done,
      'src': currentSource?['id'], 'item': it.toJson(),
      if (it.series != null) 'series': it.series,
    };
    if (progress.length > 500) {
      final e = progress.entries.toList()
        ..sort((a, b) => ((a.value as Map)['t'] as num).compareTo((b.value as Map)['t'] as num));
      for (final x in e.take(progress.length - 500)) {
        progress.remove(x.key);
      }
    }
    save();
  }

  Map<String, dynamic>? progressOf(String url) {
    final p = progress[url];
    return p is Map ? Map<String, dynamic>.from(p) : null;
  }

  List<ContinueEntry> continueItems() {
    final src = currentSource?['id'];
    final out = <ContinueEntry>[];
    final seenSeries = <String>{};
    final entries = progress.entries.toList()
      ..sort((a, b) => ((b.value as Map)['t'] as num).compareTo((a.value as Map)['t'] as num));
    for (final e in entries) {
      final v = e.value as Map;
      if (v['src'] != src || v['done'] == true || ((v['len'] as num?) ?? 0) <= 0) continue;
      final it = PlayItem.fromJson(Map<String, dynamic>.from(v['item'] as Map));
      final s = v['series'] is Map ? Map<String, dynamic>.from(v['series'] as Map) : null;
      final frac = (v['pos'] as num) / (v['len'] as num);
      if (s != null) {
        if (!seenSeries.add('${s['url']}')) continue;
        out.add(ContinueEntry(
            url: e.key, item: PlayItem(name: it.name, url: it.url, kind: it.kind, logo: it.logo, opts: it.opts, series: s),
            title: '${s['name']}', sub: 'S${s['season']} E${s['num']} · ${s['ep_name'] ?? ''}',
            logo: '${s['logo'] ?? it.logo}', progress: frac.toDouble(), lib: byUrl['${s['url']}']));
      } else {
        out.add(ContinueEntry(
            url: e.key, item: it, title: cleanTitle(it.name).$1,
            sub: 'Reste ${fmtMs(((v['len'] as num) - (v['pos'] as num)).toInt())}',
            logo: it.logo, progress: frac.toDouble(), lib: byUrl[e.key]));
      }
      if (out.length >= 20) break;
    }
    return out;
  }

  void clearProgress() {
    progress.clear();
    save();
    notifyListeners();
  }

  // ------------------------------------------------------------ fiches
  File _metaFile(String key) => File('${_dir.path}/meta/${fnv(key)}.json');

  String _metaKey(Item item) => 'v3|${item.kind}|${currentSource?['id']}|${item.url}|$lang|${tmdbKey.isNotEmpty}';

  /// Fiche déjà en mémoire (affichage immédiat, sans attendre).
  Map<String, dynamic>? metaNow(Item item) => _metaMem[_metaKey(item)];

  // Au plus 4 fiches demandées en même temps (avant : des dizaines de requêtes simultanées
  // à l'ouverture de Films / Séries, ce qui saturait la mémoire et le réseau des TV).
  int _metaRunning = 0;
  final List<Completer<void>> _metaQueue = [];

  Future<Map<String, dynamic>> _computeMeta(Item item) async {
    if (_metaRunning >= 4) {
      final c = Completer<void>();
      _metaQueue.add(c);
      await c.future;
    }
    _metaRunning++;
    try {
      final src = isLocal(item) ? null : currentSource; // fiche d'un élément Jellyfin : pas de requête au serveur IPTV
      return await (item.kind == 'series'
          ? seriesMeta(src, item, tmdbKey, lang)
          : movieMeta(src, item, tmdbKey, lang)).timeout(const Duration(seconds: 25));
    } finally {
      _metaRunning--;
      if (_metaQueue.isNotEmpty) _metaQueue.removeAt(0).complete();
    }
  }

  void _indexCast(Item item, Map<String, dynamic> m) {
    for (final c in (m['cast'] as List? ?? []).whereType<Map>()) {
      final n = '${c['name'] ?? ''}';
      if (n.isNotEmpty) _actorIndex.putIfAbsent(norm(n), () => {}).add(item.url);
    }
  }

  /// Fiche d'un film / d'une série. Mise en cache ; actualisée en arrière-plan une fois par jour ;
  /// redemandée 20 minutes plus tard si TMDB n'avait pas répondu.
  Future<Map<String, dynamic>?> meta(Item item, {bool force = false}) {
    final key = _metaKey(item);
    final mem = _metaMem[key];
    if (mem != null && !force) return Future.value(mem);
    return _metaPending[key] ??= () async {
      try {
        final f = _metaFile(key);
        Map<String, dynamic>? m;
        var stale = false;
        if (!force && await f.exists()) {
          final age = DateTime.now().difference(await f.lastModified());
          m = Map<String, dynamic>.from(jsonDecode(await f.readAsString()) as Map);
          final failed = m['_tmdb'] == 'fail';
          if (failed && age.inMinutes >= 20) {
            m = null;
          } else if (age.inHours >= 24) {
            stale = true;
          }
        }
        if (m == null) {
          m = await _computeMeta(item);
          await f.writeAsString(jsonEncode(m));
        }
        _metaMem[key] = m;
        _indexCast(item, m);
        if (stale) {
          unawaited(() async {
            try {
              final fresh = await _computeMeta(item);
              if (fresh['_tmdb'] != 'fail') {
                await f.writeAsString(jsonEncode(fresh));
                _metaMem[key] = fresh;
              }
            } catch (_) {}
          }());
        }
        return m;
      } catch (_) {
        return null;
      } finally {
        _metaPending.remove(key);
      }
    }();
  }

  /// Listes TMDB (tendances, succès, plateformes…) mises en cache pour la journée.
  List<Map<String, dynamic>>? listNow(String name) => _listMem['$name|$lang|${_today()}'];

  Future<List<Map<String, dynamic>>> tmdbList(String name, Future<List<Map<String, dynamic>>> Function(String key, String lang) compute) {
    final key = '$name|$lang|${_today()}';
    final mem = _listMem[key];
    if (mem != null) return Future.value(mem);
    if (tmdbKey.isEmpty) return Future.value(const []);
    return _listPending[key] ??= () async {
      final f = _metaFile('list|$key');
      try {
        if (await f.exists()) {
          final l = (jsonDecode(await f.readAsString()) as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
          _listMem[key] = l;
          return l;
        }
        final l = await compute(tmdbKey, lang);
        if (l.isNotEmpty) await f.writeAsString(jsonEncode(l));
        _listMem[key] = l;
        return l;
      } catch (_) {
        return const <Map<String, dynamic>>[];
      } finally {
        _listPending.remove(key);
      }
    }();
  }

  static String _today() {
    final n = DateTime.now();
    return '${n.year}-${n.month}-${n.day}';
  }

  Future<Map<String, dynamic>?> person({int? id, required String name, bool force = false}) async {
    if (tmdbKey.isEmpty) return null;
    final key = 'person|${id ?? norm(name)}|$lang';
    final mem = _metaMem[key];
    if (mem != null && !force) return mem;
    try {
      final f = _metaFile(key);
      Map<String, dynamic>? m;
      if (!force && await f.exists() && DateTime.now().difference(await f.lastModified()).inDays < 1) {
        m = Map<String, dynamic>.from(jsonDecode(await f.readAsString()) as Map);
      } else {
        m = await personMeta(tmdbKey, lang, id: id, name: name);
        if (m != null) await f.writeAsString(jsonEncode(m));
      }
      if (m != null) _metaMem[key] = m;
      return m;
    } catch (_) {
      return null;
    }
  }

  Future<List<Map<String, dynamic>>> epg(Item it) async {
    final src = currentSource;
    if (src == null || src['type'] != 'xtream' || it.streamId.isEmpty) return [];
    try {
      return await XtreamClient.of(src).shortEpg(it.streamId);
    } catch (_) {
      return [];
    }
  }

  Future<List<Map<String, dynamic>>> epgById(String streamId) async {
    final src = currentSource;
    if (src == null || src['type'] != 'xtream' || streamId.isEmpty) return [];
    try {
      return await XtreamClient.of(src).shortEpg(streamId);
    } catch (_) {
      return [];
    }
  }

  String epgUrl(Map<String, dynamic>? src) => '${src?['epg'] ?? src?['epg_auto'] ?? ''}'.trim();

  void _noteEpgHeader(Map<String, dynamic> src, String head) {
    final m = RegExp(r'(?:url-tvg|x-tvg-url)\s*=\s*"([^"]+)"', caseSensitive: false).firstMatch(head);
    if (m != null) {
      final u = m.group(1)!.split(',').first.trim();
      if (u != src['epg_auto']) {
        src['epg_auto'] = u;
        guides.remove(src['id']);
      }
    }
  }

  /// Programme en cours et à venir : compte Xtream, sinon guide XMLTV (de la liste ou choisi).
  Future<List<Map<String, dynamic>>> epgFor(PlayItem it) async {
    final src = currentSource;
    if (src == null) return [];
    if (src['type'] == 'xtream' && it.streamId.isNotEmpty && '${src['epg'] ?? ''}'.isEmpty) return epgById(it.streamId);
    if (epgUrl(src).isEmpty) return [];
    await loadGuide(src);
    final probe = Item.make(it.name, it.url, group: it.group, tvgId: it.tvgId);
    return guideEpg(guides[src['id']], probe);
  }

  Future<void> loadGuide(Map<String, dynamic> src, {bool force = false}) {
    final sid = '${src['id']}';
    if (!force && guides.containsKey(sid)) return Future.value();
    return _guideLoading[sid] ??= () async {
      try {
        final f = File('${_dir.path}/epg/$sid.json');
        if (!force && await f.exists() && DateTime.now().difference(await f.lastModified()).inHours < 12) {
          guides[sid] = Map<String, dynamic>.from(jsonDecode(await f.readAsString()) as Map);
          return;
        }
        final bytes = await getBytes(epgUrl(src), timeout: const Duration(seconds: 180));
        final g = await compute(parseXmltv, bytes);
        await f.parent.create(recursive: true);
        await f.writeAsString(jsonEncode(g));
        guides[sid] = g;
        log('Guide TV chargé : ${(g['progs'] as Map).length} chaînes');
      } catch (e) {
        guides[sid] = {};
        log('Guide TV indisponible : $e');
      } finally {
        _guideLoading.remove(sid);
      }
    }();
  }

  // ------------------------------------------------------------ réglages avancés
  Map<String, dynamic> get pset => cfg['player'] as Map<String, dynamic>;

  void _ensureSettings() {
    final p = Map<String, dynamic>.from((cfg['player'] as Map?) ?? {});
    for (final st in kSettings) {
      p.putIfAbsent(st.key, () => st.def);
    }
    if (p['_migrated'] != true) {
      p['c_live_cache'] = ((cfg['live_cache'] as num?) ?? 3).toDouble();
      p['_migrated'] = true;
    }
    cfg['player'] = p;
    cfg['ch_quality'] = Map<String, dynamic>.from((cfg['ch_quality'] as Map?) ?? {});
    cfg['fav_keys'] = Map<String, dynamic>.from((cfg['fav_keys'] as Map?) ?? {});
    cfg.putIfAbsent('hidden_groups', () => <dynamic>[]);
    cfg.putIfAbsent('group_order', () => <dynamic>[]);
    cfg.putIfAbsent('auto_live_cache', () => kAutoSteps[1]);
    final adm = Map<String, dynamic>.from((cfg['admin'] as Map?) ?? {});
    adm.putIfAbsent('enabled', () => false);
    adm.putIfAbsent('port', () => 8080);
    if (!RegExp(r'^\d{6}$').hasMatch('${adm['pin'] ?? ''}')) {
      adm['pin'] = (Random.secure().nextInt(900000) + 100000).toString();
    }
    cfg['admin'] = adm;
  }

  dynamic setSetting(String key, dynamic value) {
    final v = coerceSetting(key, value);
    final old = pset[key];
    pset[key] = v;
    save();
    if (key == 'dedupe' && old != v) unawaited(_rebuild());
    notifyListeners();
    return v;
  }

  void resetSettings() {
    for (final st in kSettings) {
      pset[st.key] = st.def;
    }
    cfg['ch_quality'] = <String, dynamic>{};
    cfg['auto_live_cache'] = kAutoSteps[1];
    save();
    unawaited(_rebuild());
    notifyListeners();
  }

  Prof get prof => effectiveProfile(pset, cfg, hwTier);

  void log(String m) {
    final n = DateTime.now();
    String two(int x) => x.toString().padLeft(2, '0');
    final line = '${two(n.day)}/${two(n.month)} ${two(n.hour)}:${two(n.minute)}:${two(n.second)}  $m';
    appLog.add(line);
    if (appLog.length > 400) appLog.removeRange(0, appLog.length - 400);
    try {
      final j = File('${_dir.path}/journal.log');
      // taille du journal suivie en mémoire : un seul accès disque par ligne (avant : trois)
      _logBytes ??= j.existsSync() ? j.lengthSync() : 0;
      if (_logBytes! > 300000) {
        final all = '${appLog.join('\n')}\n';
        j.writeAsStringSync(all);
        _logBytes = utf8.encode(all).length;
      } else {
        final add = '$line\n';
        j.writeAsStringSync(add, mode: FileMode.append);
        _logBytes = _logBytes! + utf8.encode(add).length;
      }
    } catch (_) {
      _logBytes = null;
    }
  }

  int? _logBytes;

  /// Arrête les minuteries, l'écoute du cycle de vie et l'administration web (fin de l'application, tests).
  bool _disposed = false;

  /// Une tâche de fond (actualisation, reconstruction) qui se termine après l'arrêt ne notifie plus personne.
  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _maintT?.cancel();
    _idleT?.cancel();
    if (_saveTimer?.isActive ?? false) save(now: true); // enregistrement en attente : fait tout de suite
    _life?.dispose();
    unawaited(admin?.stop());
    super.dispose();
  }

  /// Page affichée (notée pour savoir où une éventuelle fermeture inattendue s'est produite).
  void setPage(String p) {
    currentPage = p;
    _session?.mark(open: true, page: p);
  }

  void setHiddenGroups(List<String> hidden, List<String>? order) {
    cfg['hidden_groups'] = hidden.take(5000).toList();
    if (order != null) cfg['group_order'] = order.take(5000).toList();
    save();
    unawaited(_rebuild());
    notifyListeners();
  }

  /// Favoris et historique dont le lien a changé à l'actualisation : retrouvés par nom de chaîne / titre.
  void _remapSaved() {
    if (items.isEmpty) return;
    final km = (cfg['fav_keys'] as Map).map((k, v) => MapEntry('$k', '$v'));
    for (final u in favorites) {
      final it = byUrl[u];
      if (!km.containsKey(u) && it != null) {
        final k = stableKey(it);
        if (k != null) km[u] = k;
      }
    }
    final (favs, newmap, n) = remapUrls(favorites.toList()..sort(), km, items);
    if (n > 0) {
      favorites = favs.toSet();
      log('$n favori(s) retrouvé(s) après l\'actualisation de la liste');
    }
    cfg['fav_keys'] = {...km, ...newmap};
    final alias = <String, String>{};
    for (final it in byKind['live'] ?? const <Item>[]) {
      for (final v in it.variants) {
        if (v.url != it.url) alias[v.url] = it.url;
      }
    }
    if (alias.isNotEmpty) {
      final moved = favorites.where(alias.containsKey).map((u) => alias[u]!).toSet();
      if (moved.isNotEmpty) favorites = favorites.where((u) => !alias.containsKey(u)).toSet()..addAll(moved);
      final h = liveHist;
      for (final u in h.keys.where(alias.containsKey).toList()) {
        final to = alias[u]!;
        h[to] = ((h[to] as num?) ?? 0) + ((h.remove(u) as num?) ?? 0);
      }
    }
  }

  // ------------------------------------------------------------ maintenance
  DateTime _lastClean = DateTime.fromMillisecondsSinceEpoch(0);

  Timer? _idleT;
  void _idleRefresh() {
    final h = (pset['auto_refresh_h'] as num? ?? 24).toInt();
    if (h > 0 && !localLoading && !playing && idle) {
      for (final src in localSources) {
        final upd = (src['updated_ts'] as num?)?.toInt() ?? 0;
        if (DateTime.now().millisecondsSinceEpoch ~/ 1000 - upd > h * 3600) {
          unawaited(loadLocal(only: '${src['id']}', force: true));
          break;
        }
      }
    }
    final src = currentSource;
    final upd = (src?['updated_ts'] as num?)?.toInt() ?? 0;
    if (h > 0 && src != null && !loading && !playing && idle &&
        DateTime.now().millisecondsSinceEpoch ~/ 1000 - upd > h * 3600) {
      log('Actualisation automatique de « ${src['name']} » (télécommande au repos)');
      unawaited(setSource('${src['id']}', force: true));
    }
  }

  Future<void> maintenanceTick() async {
    final now = DateTime.now();
    if (pset['auto_backup'] != false) await autoBackup();
    final h = (pset['auto_refresh_h'] as num? ?? 24).toInt();
    final src = currentSource;
    final upd = (src?['updated_ts'] as num?)?.toInt() ?? 0;
    // seulement quand la télécommande est au repos (l'actualisation occupe le processeur : saccades si l'on navigue)
    if (h > 0 && src != null && !loading && now.millisecondsSinceEpoch ~/ 1000 - upd > h * 3600 && !playing && idle) {
      log('Actualisation automatique de « ${src['name']} »');
      unawaited(setSource('${src['id']}', force: true));
    }
    if (now.difference(_lastClean).inHours >= 24) unawaited(cleanNow());
    if (autoCacheRelax(cfg)) log('Profil AUTO : connexion stable, mémoire tampon ramenée à ${cfg['auto_live_cache']} s');
    save();
  }

  /// Dernière touche de télécommande / clavier ou toucher d'écran.
  DateTime lastInput = DateTime.now();
  bool get idle => DateTime.now().difference(lastInput) > const Duration(minutes: 3);

  /// Vrai pendant la lecture (pas d'actualisation automatique à ce moment-là).
  bool playing = false;

  /// Mesures du lecteur en cours (panneau Diagnostic et administration web).
  Map<String, dynamic> Function()? diag;

  /// Chaîne → (qualité maximale après un repli, heure) : mémorisé le temps de la session.
  final Map<String, (int, DateTime)> degraded = {};

  Future<int> cleanNow() async {
    _lastClean = DateTime.now();
    final mb = (pset['cache_max_mb'] as num? ?? 500).toInt();
    final (n1, b1) = await cleanCache([Directory('${_dir.path}/meta'), Directory('${_dir.path}/images')], mb);
    final (n2, b2) = await cleanCache([Directory('${_dir.path}/epg'), Directory('${_dir.path}/tampon')], 300, maxAgeDays: 7);
    log('Nettoyage du cache : ${n1 + n2} fichiers, ${((b1 + b2) / 1048576).toStringAsFixed(1)} Mo libérés');
    return b1 + b2;
  }

  Future<void> autoBackup() async {
    try {
      final d = Directory('${_dir.path}/sauvegardes');
      await d.create(recursive: true);
      final n = DateTime.now();
      final name = 'config-${n.year}${n.month.toString().padLeft(2, '0')}${n.day.toString().padLeft(2, '0')}.json';
      final f = File('${d.path}/$name');
      if (await f.exists()) return;
      await f.writeAsString(jsonEncode(backupData()));
      final olds = (await d.list().where((e) => e.path.endsWith('.json')).toList())..sort((a, b) => a.path.compareTo(b.path));
      for (final o in olds.take(max(0, olds.length - 7))) {
        await o.delete();
      }
      log('Sauvegarde automatique de la configuration');
    } catch (_) {}
  }

  Map<String, dynamic> backupData() {
    if (profile != null) pdata['favorites'] = favorites.toList()..sort();
    final d = Map<String, dynamic>.from(jsonDecode(jsonEncode(cfg)) as Map);
    d.remove('stream_stats');
    d['_backup'] = {'app': kAppTitle, 'version': kAppVersion, 'date': DateTime.now().toIso8601String()};
    return d;
  }

  Future<void> restore(Map<String, dynamic> data) async {
    if (data['sources'] is! List || data['profiles'] is! List) {
      throw const FormatException("ce fichier n'est pas une sauvegarde d'IPTV Player");
    }
    final keepAdmin = cfg['admin'];
    final keepStats = cfg['stream_stats'];
    cfg = {for (final e in data.entries) if (!e.key.startsWith('_')) e.key: e.value};
    cfg['admin'] = keepAdmin;
    cfg['stream_stats'] = keepStats;
    _ensureSettings();
    profile = null;
    selectProfile(profiles.first['id'] as String, notify: false);
    save(now: true);
    final srcs = sources;
    if (srcs.isNotEmpty) {
      await setSource(srcs.any((s) => s['id'] == cfg['last_source']) ? '${cfg['last_source']}' : '${srcs.first['id']}');
    }
    log('Configuration restaurée');
    notifyListeners();
  }

  /// Vérifie une liste de chaînes (favoris, catégorie). Renvoie (ok, en échec).
  Future<(int, int)> checkItems(List<Item> its) async {
    final urls = <String>[for (final i in its) ...(i.variants.isEmpty ? [i.url] : i.variants.map((v) => v.url))];
    var ok = 0, bad = 0;
    final queue = urls.take(400).toList();
    Future<void> worker() async {
      while (queue.isNotEmpty) {
        final u = queue.removeLast();
        final (good, _) = await probeStream(u, kUserAgent);
        if (good) {
          ok++;
          stats.ok(u);
        } else {
          bad++;
          stats.fail(u);
        }
      }
    }

    await Future.wait(List.generate(6, (_) => worker()));
    save();
    log('Vérification : $ok flux OK, $bad indisponibles');
    return (ok, bad);
  }

  // ------------------------------------------------------------ administration web
  Future<String?> setAdmin(bool on) async {
    final adm = cfg['admin'] as Map<String, dynamic>;
    if (on) {
      admin ??= AdminServer(this);
      try {
        await admin!.start((adm['port'] as num? ?? 8080).toInt(), '${adm['pin']}');
        adm['enabled'] = true;
        adm['port'] = admin!.port;
        log('Administration web : ${admin!.urls.isEmpty ? '' : admin!.urls.first}');
      } catch (e) {
        adm['enabled'] = false;
        save();
        notifyListeners();
        return '$e';
      }
    } else {
      await admin?.stop();
      adm['enabled'] = false;
    }
    save();
    notifyListeners();
    return null;
  }

  void newAdminPin() {
    final adm = cfg['admin'] as Map<String, dynamic>;
    adm['pin'] = (Random.secure().nextInt(900000) + 100000).toString();
    admin?.pin = '${adm['pin']}';
    admin?.tokens.clear();
    save();
    notifyListeners();
  }

  void touch() => notifyListeners();

  // ------------------------------------------------------------ réglages
  void setTmdbKey(String k) {
    cfg['tmdb_key'] = k.trim();
    _metaMem.clear();
    save();
    notifyListeners();
  }

  void setBufferMin(int v) {
    cfg['buffer_min'] = v;
    save();
    notifyListeners();
  }

  void setLiveCache(int v) {
    cfg['live_cache'] = v;
    save();
    notifyListeners();
  }

  void setLang(String l) {
    cfg['lang'] = l;
    _metaMem.clear();
    save();
    notifyListeners();
  }

  Future<void> clearMetaCache() async {
    _metaMem.clear();
    _listMem.clear();
    try {
      await Directory('${_dir.path}/meta').delete(recursive: true);
      await Directory('${_dir.path}/meta').create(recursive: true);
    } catch (_) {}
  }

  static String newId() {
    final r = Random();
    return List.generate(12, (_) => '0123456789abcdef'[r.nextInt(16)]).join();
  }
}

/// Lit et analyse un fichier M3U (exécuté dans un isolat séparé) ; renvoie aussi l'en-tête (guide TV).
(List<Item>, String) _parseM3uFile(String path) {
  final text = decodeBody(File(path).readAsBytesSync());
  if (!RegExp('#EXTINF', caseSensitive: false).hasMatch(text)) {
    throw Exception("Le contenu reçu n'est pas une liste M3U valide.");
  }
  return (parseM3u(text), text.length > 4000 ? text.substring(0, 4000) : text);
}
