// État global de l'application : sources, profils, bibliothèque, favoris, reprise, fiches.
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'admin.dart';
import 'channels.dart';
import 'countries.dart';
import 'downloads.dart';
import 'imgcache.dart';
import 'jellyfin.dart';
import 'library.dart';
import 'meta.dart';
import 'models.dart';
import 'net.dart';
import 'playlist_import.dart';
import 'sync.dart';
import 'system.dart';
import 'text.dart';
import 'updater.dart';
import 'vault.dart';
import 'wallpaper.dart';
import 'xtream.dart';

export 'library.dart' show Prepared, libFingerprint, prepareLibrary, recentOf, sortedByTitle;
export 'sync.dart' show RefreshOut, refreshWorker;

const String kAppTitle = 'IPTV Player';
const String kAppVersion = '4.0';

/// Numéro de compilation (fourni par GitHub Actions), 0 pour une compilation locale.
const int kAppBuild = int.fromEnvironment('APP_BUILD');

/// Version complète, comme sur la page Releases : « 4.0.00 ».
const String kAppFullVersion = String.fromEnvironment('APP_VERSION', defaultValue: kAppVersion);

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

/// Deux dictionnaires lus comme un seul, sans recopier des dizaines de milliers d'entrées.
class _Both extends UnmodifiableMapBase<String, Item> {
  final Map<String, Item> a, b;
  _Both(this.a, this.b);
  @override
  Item? operator [](Object? k) => a[k] ?? b[k];
  @override
  bool containsKey(Object? k) => a.containsKey(k) || b.containsKey(k);
  @override
  Iterable<String> get keys => a.keys.followedBy(b.keys);
}

class AppState extends ChangeNotifier {
  late SharedPreferences _prefs;
  late Directory _dir;
  Map<String, dynamic> cfg = {};

  // bibliothèque : la liste IPTV choisie et la médiathèque Jellyfin, réunies pour l'affichage
  Prepared _iptv = Prepared.empty, _local = Prepared.empty;
  Map<String, List<Item>> byKind = {'live': [], 'movie': [], 'series': []};
  Map<String, Item> byUrl = {};
  List<Item> get items => _local.items.isEmpty ? _iptv.items : _memo('items', () => [..._local.items, ..._iptv.items]);

  /// Vrai tant que seule la « vitrine » (premières pages) est lue : la liste complète arrive.
  bool get partial => _iptv.partial || _local.partial;
  final Map<String, Set<String>> _actorIndex = {};
  String sourceInfo = '';
  bool loading = false;

  /// Vrai dès que la liste de la source courante a été chargée au moins une fois (cache ou réseau).
  bool ready = false;
  String? error;
  int libVersion = 0;

  /// Change seulement quand le contenu change vraiment (pas quand la liste complète remplace la vitrine) :
  /// les pages s'en servent pour ne pas remélanger ce qui est déjà à l'écran.
  int showVersion = 0;
  String _shown = '';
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

  /// Toutes les catégories du fournisseur, masquées comprises, avec leur nombre de titres (administration web).
  List<Cat> rawCats(String kind) => _iptv.rawCats[kind] ?? const [];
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
      if (saved != null) cfg = await _reveal(saved);
    } catch (e) {
      log('⚠ Configuration illisible : $e');
    }
    // configuration absente ou illisible : la dernière sauvegarde automatique, plutôt qu'une application vide
    if (cfg['sources'] is! List) await _recover(saved);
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
      cfg['profiles'] = <dynamic>[
        <String, dynamic>{'id': 'p1', 'name': 'Principal', 'color': kAvatarColors[0], 'emoji': '🦤', 'kids': false, 'pin': ''}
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
      currentSource = srcs.firstWhere((x) => x['id'] == sid);
      _openShowcase(); // premières pages prêtes avant la première image
      unawaited(setSource(sid));
      error = _lost;
    }
    if (localSources.isNotEmpty) {
      _openLocalShowcase();
      unawaited(loadLocal());
    }
    _syncT = Timer(const Duration(seconds: 25), _startSync);
    if (migrated) save(now: true);
  }

  // ------------------------------------------------------------ médiathèque Jellyfin
  List<Item> get localItems => _local.items;
  Map<String, List<Item>> get localByKind => _local.byKind;
  bool localLoading = false;
  List<Map<String, dynamic>> get iptvSources => sources.where((x) => x['type'] != 'jellyfin').toList();
  List<Map<String, dynamic>> get localSources => sources.where((x) => x['type'] == 'jellyfin').toList();
  bool isLocal(Item it) => it.streamId.startsWith('jf:') || it.seriesId.startsWith('jf:');

  /// Serveurs Jellyfin qui n'ont pas répondu au dernier essai : leurs titres restent visibles, mais l'autre
  /// source est proposée d'abord quand elle a le même titre.
  final Set<String> localDown = {};

  /// Les derniers ajouts locaux (plus récents d'abord).
  List<Item> localRecent(String kind, int n) =>
      (_local.newest[kind] ?? _local.recent[kind] ?? const <Item>[]).take(n).toList();

  static String _jfId(Item it) => (it.kind == 'series' ? it.seriesId : it.streamId).replaceFirst('jf:', '');

  /// Source d'un titre : son serveur Jellyfin, ou la liste IPTV choisie.
  Map<String, dynamic>? sourceOf(Item it) => isLocal(it) ? _jfSource(it.tvgId) : currentSource;
  Map<String, dynamic>? _jfSource(String id) => localSources.where((x) => x['id'] == id).firstOrNull ?? localSources.firstOrNull;

  /// « Jellyfin · Salon » ou le nom de la liste IPTV.
  String sourceName(Item it) => isLocal(it) ? 'Jellyfin · ${sourceOf(it)?['name'] ?? ''}' : '${currentSource?['name'] ?? 'IPTV'}';

  // ------------------------------------------------------------ favoris et reprise partagés avec Jellyfin
  /// Le compte Jellyfin est celui du premier profil : les autres profils gardent leurs propres favoris et reprises.
  bool get _jfShared => profile != null && profile!['id'] == profiles.first['id'] && pset['jf_sync'] != false;

  void _jfSend(Map<String, dynamic>? src, Future<void> Function(JellyfinClient c) task) {
    if (src == null || !_jfShared || '${src['token'] ?? ''}'.isEmpty) return;
    unawaited(task(JellyfinClient.of(src)).catchError((Object e) => log('Jellyfin « ${src['name']} » : synchronisation remise à plus tard ($e)')));
  }

  /// Reprend du serveur les favoris et les titres commencés sur un autre appareil.
  Future<void> _pullUserData(Map<String, dynamic> src) async {
    if (!_jfShared || _local.partial) return;
    final cl = JellyfinClient.of(src);
    final (favs, resume) = await cl.userData();
    if (cl.token != src['token']) {
      // jeton expiré, renouvelé : les liens suivent
      _replaceInConfig('api_key=${src['token']}', 'api_key=${cl.token}');
      src['token'] = cl.token;
      await _openLocal();
    }
    if (!_jfShared) return;
    final mine = {for (final it in _local.items) if (it.tvgId == src['id']) _jfId(it): it};
    final known = {for (final x in (src['favs'] as List?) ?? const []) '$x'};
    for (final id in favs.difference(known)) {
      final it = mine[id];
      if (it != null) favorites.add(it.url);
    }
    for (final id in known.difference(favs)) {
      favorites.remove(mine[id]?.url); // retiré sur un autre appareil
    }
    if (src['favs'] == null) {
      // première fois : les favoris choisis ici sont envoyés au serveur
      for (final u in favorites) {
        final it = byUrl[u];
        if (it != null && isLocal(it) && it.tvgId == src['id'] && !favs.contains(_jfId(it))) {
          _jfSend(src, (c) => c.setFavorite(_jfId(it), true));
        }
      }
    }
    src['favs'] = favs.where(mine.containsKey).toList();
    for (final r in resume) {
      final it = mine[r.seriesId.isEmpty ? r.id : r.seriesId];
      if (it == null || r.position <= 0 || r.length <= 0) continue;
      PlayItem? play;
      if (it.kind == 'movie') {
        play = PlayItem.of(it);
      } else {
        for (final e in (it.episodes ?? const <String, List<Ep>>{}).entries) {
          for (final ep in e.value) {
            if (jellyfinIdOf(ep.url) != r.id) continue;
            final s = int.tryParse(e.key) ?? 1;
            play = PlayItem(
                name: '${it.title} — S${'$s'.padLeft(2, '0')}E${'${ep.number}'.padLeft(2, '0')}  ${ep.name}',
                url: ep.url, kind: 'episode', logo: it.logo,
                series: {'url': it.url, 'name': it.title, 'logo': it.logo, 'season': s, 'num': ep.number, 'ep_name': ep.name});
          }
        }
      }
      if (play == null) continue;
      final here = progress[play.url];
      if (here is Map && ((here['t'] as num?) ?? 0) >= r.at) continue; // plus récent ici
      _putProgress(play, r.position, r.length, at: r.at);
    }
    save();
    notifyListeners();
  }

  /// Début et fin de lecture d'un titre Jellyfin, signalés au serveur (position reprise sur les autres appareils).
  void reportPlayback(PlayItem it, int posMs, String event, {bool paused = false}) {
    final id = jellyfinIdOf(it.url);
    if (id.isEmpty) return;
    final src = localSources.where((x) => it.url.contains('api_key=${x['token']}')).firstOrNull;
    _jfSend(src, (c) => c.report(id, posMs, event, paused: paused));
  }

  LoadJob _localJob() {
    final srcs = localSources;
    return LoadJob('${_dir.path}/cache/jellyfin',
        LibOptions(kids: profile?['kids'] == true, order: [for (final x in srcs) '${x['id']}:${x['fp'] ?? ''}']),
        secrets: [for (final x in srcs) ...secretsOf(x)], keep: _keep());
  }

  void _openLocalShowcase() {
    final j = _localJob();
    final p = readLibrary('${j.base}${j.opts.kids ? '-k' : ''}.top', key: j.opts.key, secrets: j.secrets);
    if (p != null) _install(local: p);
  }

  int _localTok = 0;
  Future<void> _openLocal() async {
    final tok = ++_localTok; // un chargement plus récent remplace celui-ci
    final j = _localJob();
    final parts = [for (final x in localSources) (_base('${x['id']}'), secretsOf(x))];
    final p = parts.isEmpty ? null : await compute(openLocal, (parts, j));
    if (tok == _localTok) _install(local: p ?? Prepared.empty);
  }

  /// Charge les serveurs Jellyfin : d'abord ce qui est enregistré, puis, si [force] ou rien d'enregistré, le serveur.
  /// Chaque serveur est indépendant : celui qui ne répond pas garde ses titres enregistrés.
  Future<void> loadLocal({String? only, bool force = false}) async {
    localLoading = true;
    notifyListeners();
    try {
      final todo = [
        for (final src in localSources)
          if (!_cached('${src['id']}') || (force && (only == null || only == src['id']))) src,
      ];
      if (_local.items.isEmpty || _local.partial || !force) {
        await _openLocal();
        notifyListeners();
      }
      var changed = false;
      await Future.wait([
        for (final src in todo)
          () async {
            final sid = '${src['id']}';
            try {
              final res = await compute(refreshWorker, <String, dynamic>{
                'src': Map<String, dynamic>.from(src), 'job': LoadJob(_base(sid), const LibOptions()),
                'oldFp': _cached(sid) ? '${src['fp'] ?? ''}' : '',
              });
              final before = '${src['token'] ?? src['old_token'] ?? ''}', after = '${res.patch['token'] ?? ''}';
              res.patch.forEach((k, v) => src[k] = v);
              if (before.isNotEmpty && after.isNotEmpty && before != after) _replaceInConfig('api_key=$before', 'api_key=$after');
              if (src['fp'] != res.fp || before != after) changed = true;
              src['fp'] = res.fp;
              src['updated_ts'] = DateTime.now().millisecondsSinceEpoch ~/ 1000;
              src.remove('old_token');
              localDown.remove(sid);
              save();
              log('Jellyfin « ${src['name']} » : ${res.info.isEmpty ? 'aucun changement' : '${res.count} films et séries'}');
            } catch (e) {
              localDown.add(sid);
              log('⚠ Jellyfin « ${src['name']} » injoignable : $e');
            }
          }(),
      ]);
      if (changed) await _openLocal();
    } catch (e) {
      log('⚠ Médiathèque Jellyfin illisible : $e');
    } finally {
      localLoading = false;
      notifyListeners();
    }
    await _syncUserData();
  }

  Future<void> _syncUserData() async {
    final down = {...localDown};
    await Future.wait([
      for (final src in localSources)
        if (_cached('${src['id']}'))
          () async {
            try {
              await _pullUserData(src);
              localDown.remove('${src['id']}');
            } catch (e) {
              localDown.add('${src['id']}');
              log('Jellyfin « ${src['name']} » ne répond pas : ses titres enregistrés restent affichés');
            }
          }(),
    ]);
    if (!setEquals(down, localDown)) {
      _install(); // l'autre source passe devant pour les titres en double
      notifyListeners();
    }
  }

  /// Remplace un identifiant périmé partout dans la configuration (favoris, reprises : leurs liens le contiennent).
  void _replaceInConfig(String old, String now) {
    // les fiches des sources et les mesures gardent leurs objets : d'autres tâches les utilisent
    final keep = {for (final k in const ['sources', 'stream_stats']) k: cfg.remove(k)};
    if (profile != null) pdata['favorites'] = favorites.toList();
    cfg = {...Map<String, dynamic>.from(jsonDecode(jsonEncode(cfg).replaceAll(old, now)) as Map), ...keep};
    if (profile != null) favorites = {for (final u in (pdata['favorites'] as List?) ?? const []) '$u'};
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
    if (now) {
      _write();
    } else {
      _saveTimer = Timer(const Duration(seconds: 2), _write);
    }
  }

  // ------------------------------------------------------------ identifiants (coffre de l'appareil)
  @visibleForTesting
  static Vault vault = const Vault();
  Map<String, dynamic> _safe = {}; // contenu connu du coffre
  String? _lost; // identifiants que l'appareil n'a pas su rendre
  bool _unread = false; // coffre illisible au démarrage : à relire avant d'y écrire
  bool? _vaultOk; // nul : pas encore essayé
  bool _vaultBusy = false;

  Future<void> _recover(String? unreadable) async {
    try {
      if (unreadable != null) await _prefs.setString('config_illisible', unreadable);
      final d = Directory('${_dir.path}/sauvegardes');
      if (!await d.exists()) return;
      final all = [
        await for (final f in d.list())
          if (f is File && f.uri.pathSegments.last.startsWith('config-') && f.path.endsWith('.json')) f,
      ]..sort((a, b) => b.path.compareTo(a.path));
      for (final f in all) {
        try {
          final c = await _reveal(await f.readAsString());
          if (c['sources'] is! List || c['profiles'] is! List) continue;
          cfg = c..removeWhere((k, _) => k.startsWith('_'));
          log('Configuration reprise de la sauvegarde ${f.uri.pathSegments.last}');
          return;
        } catch (_) {}
      }
    } catch (_) {}
  }

  Future<Map<String, dynamic>> _reveal(String saved) async {
    final inside = saved.contains('"vault":true') || saved.contains('\u2039tmdb\u203a');
    try {
      _safe = await vault.read() ?? {};
      if (inside) _vaultOk = true;
    } catch (e) {
      _unread = true;
      if (inside) log('⚠ Coffre des identifiants illisible : $e');
    }
    final c = revealConfig(saved, _safe);
    for (final x in (c['sources'] as List?) ?? const []) {
      if (x is Map && x['vault'] == true) {
        _lost = 'Le mot de passe de « ${x['name']} » doit être saisi à nouveau (Paramètres, Sources, Modifier).';
      }
    }
    return c;
  }

  /// Enregistre la configuration. Nouveaux identifiants : la version complète n'est remplacée par celle sans
  /// identifiants qu'une fois ceux-ci relus depuis le coffre, pour ne jamais perdre un compte.
  void _write() {
    final (text, secrets) = protectConfig(cfg);
    final known = secrets.entries.every((e) => jsonEncode(_safe[e.key]) == jsonEncode(e.value));
    if (known && _vaultOk != false) {
      _prefs.setString('config', text);
      return;
    }
    _prefs.setString('config', jsonEncode(cfg));
    if (_vaultOk == false || _vaultBusy) return;
    _vaultBusy = true;
    // les comptes supprimés restent quelques jours dans le coffre : les sauvegardes automatiques en ont besoin
    final next = <String, dynamic>{..._safe, ...secrets};
    while (next.length > 40) {
      next.remove(next.keys.firstWhere((k) => !secrets.containsKey(k), orElse: () => next.keys.first));
    }
    unawaited(() async {
      var ok = false;
      try {
        if (_unread) next.addAll({...?await vault.read(), ...next});
        ok = await vault.write(next);
      } catch (_) {}
      _vaultBusy = false;
      if (_vaultOk != true) _vaultOk = ok;
      if (!ok) {
        log('⚠ Coffre de l’appareil indisponible : identifiants gardés dans la configuration de l’application');
        return;
      }
      _safe = next;
      if (!_disposed) _write();
      await _protectBackups();
    }());
  }

  /// Sauvegardes automatiques des versions précédentes : réécrites sans identifiants.
  Future<void> _protectBackups() async {
    try {
      await for (final f in Directory('${_dir.path}/sauvegardes').list()) {
        if (f is! File || !f.uri.pathSegments.last.startsWith('config-')) continue;
        final d = Map<String, dynamic>.from(jsonDecode(await f.readAsString()) as Map);
        final (text, secrets) = protectConfig(d);
        // un compte absent du coffre reste dans sa sauvegarde
        if (secrets.isEmpty || secrets.keys.any((k) => !_safe.containsKey(k))) continue;
        await f.writeAsString(text);
      }
    } catch (_) {}
  }

  /// Texte sans identifiants (journal, messages d'erreur).
  String _mask(String m) => hideSecrets(m, [
        for (final x in (cfg['sources'] as List?) ?? const [])
          if (x is Map) for (final (real, _) in secretsOf(Map<String, dynamic>.from(x))) (real, real.startsWith('/') ? '/•••/' : '•••'),
      ]);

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
  String _base(String sid) => '${_dir.path}/cache/$sid';
  bool _cached(String sid) => File('${_base(sid)}.raw').existsSync() || File('${_base(sid)}.json').existsSync();

  LibOptions _opts() => LibOptions(
      kids: profile?['kids'] == true, hidden: _hiddenSet(), dedupe: pset['dedupe'] != false,
      order: [for (final g in (cfg['group_order'] as List?) ?? const []) '$g']);

  final Set<String> _matched = {}; // titres des rangées TMDB vus pendant cette session

  /// Liens à garder dans la vitrine : ils servent aux premières pages.
  Set<String> _keep() => {
        ..._matched.take(300), ...favorites.take(300), ...liveHist.keys.take(60),
        for (final v in progress.values.whereType<Map>()) '${(v['series'] as Map?)?['url'] ?? (v['item'] as Map?)?['url'] ?? ''}',
      };

  LoadJob _job(Map<String, dynamic> src) => LoadJob(_base('${src['id']}'), _opts(),
      secrets: secretsOf(src), keep: _keep(), favs: favorites.toList()..sort(),
      favKeys: (cfg['fav_keys'] as Map).map((k, v) => MapEntry('$k', '$v')),
      remapFp: '${(cfg['remap'] as Map?)?['${src['id']}|${profile?['id']}'] ?? ''}');

  /// Affiche tout de suite les premières pages enregistrées (quelques centaines de titres).
  bool _openShowcase() {
    final src = currentSource;
    if (src == null) return false;
    final o = _opts();
    final p = readLibrary('${_base('${src['id']}')}${o.kids ? '-k' : ''}.top', key: o.key, secrets: secretsOf(src));
    if (p == null) return false;
    _install(iptv: p);
    ready = true;
    return true;
  }

  int _openTok = 0;

  /// Lit la bibliothèque enregistrée de la source courante, hors de l'écran principal. Faux si rien d'enregistré.
  Future<bool> _open() async {
    final src = currentSource!;
    final tok = ++_openTok;
    final sw = Stopwatch()..start();
    final r = await compute(openLibrary, _job(src));
    if (r == null) return false;
    if (tok != _openTok || currentSource?['id'] != src['id']) return true;
    final (p, remap) = r;
    _install(iptv: p, remap: remap);
    ready = true;
    log('Liste « ${src['name']} » ouverte depuis le cache en ${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1)} s (${p.items.length} éléments)');
    _showcaseT?.cancel();
    _showcaseT = Timer(const Duration(seconds: 30), _updateShowcase);
    return true;
  }

  Timer? _showcaseT;
  Future<void> _updateShowcase() async {
    final src = currentSource;
    if (src == null || _iptv.partial || _iptv.items.isEmpty || _disposed) return;
    final o = _opts();
    try {
      await compute(saveShowcase,
          ('${_base('${src['id']}')}${o.kids ? '-k' : ''}.top', showcase(_iptv, o, _keep()), o.key, secretsOf(src)));
    } catch (_) {}
  }

  Future<void> setSource(String sid, {bool force = false}) async {
    final i = sources.indexWhere((s) => s['id'] == sid);
    if (i < 0) return;
    // un serveur Jellyfin ne remplace jamais la liste IPTV : ses titres s'ajoutent à côté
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
    loading = true;
    if (changed) {
      _install(iptv: Prepared.empty);
      _openShowcase();
    }
    notifyListeners();
    final cached = _cached(sid);
    if (cached && (!force || _iptv.items.isEmpty || _iptv.partial)) {
      try {
        final ok = await _open();
        if (currentSource?['id'] != sid) return;
        if (ok && !force) {
          loading = false;
          notifyListeners();
          // liste Xtream enregistrée incomplète (chaînes ou séries manquantes) : nouvel essai en arrière-plan, une fois
          // (pas à chaque démarrage : seulement si la liste date de plus de 6 h — sinon le serveur n'en a simplement pas)
          if (src['type'] == 'xtream' && !_retried.contains(sid) && _age(src) > 6 * 3600 &&
              ((_iptv.byKind['live'] ?? const []).isEmpty || (_iptv.byKind['series'] ?? const []).isEmpty)) {
            _retried.add(sid);
            log('Liste enregistrée incomplète : nouveau chargement depuis le serveur');
            unawaited(setSource(sid, force: true));
          }
          return;
        }
      } catch (e) {
        log('Cache illisible, nouvelle lecture depuis la source : $e');
      }
    }
    try {
      final sw = Stopwatch()..start();
      // Premier chargement d'un compte Xtream : rubrique par rubrique, chacune s'affiche dès qu'elle est prête.
      final steps = !cached && src['type'] == 'xtream' ? [for (final k in kKinds) [k]] : [kKinds];
      final failed = <String, String>{};
      for (final kinds in steps) {
        // Téléchargement, analyse, préparation et enregistrement se font hors de l'écran principal :
        // l'interface reste fluide pendant l'actualisation, y compris sur une TV modeste.
        final res = await compute(refreshWorker, <String, dynamic>{
          'src': Map<String, dynamic>.from(src), 'job': _job(src), 'kinds': kinds,
          'oldFp': currentSource?['id'] == sid && !_iptv.partial ? _iptv.fp : '',
        });
        if (!sources.any((x) => x['id'] == sid)) return; // source supprimée entre-temps
        if (res.head.isNotEmpty) _noteEpgHeader(src, res.head);
        res.patch.forEach((k, v) => src[k] = v);
        failed.addAll(res.failed);
        if (currentSource?['id'] != sid) return;
        final prep = res.prep;
        if (prep == null) {
          if (res.info.isNotEmpty) sourceInfo = res.info;
          log('Actualisation : aucune nouveauté (${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1)} s)');
        } else {
          final before = _iptv.partial ? const <String, int>{} : _iptv.counts;
          _install(iptv: prep, remap: res.remap);
          log('Actualisation en ${(sw.elapsedMilliseconds / 1000).toStringAsFixed(1)} s : ${res.count} éléments${_delta(before, prep.counts)}');
          notifyListeners();
        }
      }
      if (failed.isNotEmpty) {
        const names = {'live': 'chaînes TV', 'movie': 'films', 'series': 'séries'};
        for (final e in failed.entries) {
          log('⚠ ${names[e.key]} non reçues du serveur Xtream : ${e.value}');
        }
        error = "Le serveur n'a pas envoyé les ${failed.keys.map((k) => names[k]).join(' et ')}"
            ". Réessayez avec « Actualiser » dans quelques minutes.";
      }
      src['updated_ts'] = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      save();
    } catch (e) {
      error = _mask('Impossible de charger « ${src['name']} » : $e');
      log('⚠ $error');
    } finally {
      if (currentSource?['id'] == sid) {
        loading = false;
        ready = true;
        notifyListeners();
      }
    }
  }

  /// « (+12 films, -3 séries) »
  static String _delta(Map<String, int> a, Map<String, int> b) {
    if (a.values.every((v) => v == 0)) return '';
    final l = [
      for (final (k, n) in const [('live', 'chaînes'), ('movie', 'films'), ('series', 'séries')])
        if ((b[k] ?? 0) != (a[k] ?? 0)) '${(b[k] ?? 0) > (a[k] ?? 0) ? '+' : ''}${(b[k] ?? 0) - (a[k] ?? 0)} $n',
    ];
    return l.isEmpty ? '' : ' (${l.join(', ')})';
  }

  /// Âge de la liste enregistrée d'une source, en secondes.
  static int _age(Map<String, dynamic> src) =>
      DateTime.now().millisecondsSinceEpoch ~/ 1000 - ((src['updated_ts'] as num?)?.toInt() ?? 0);

  /// Actualisation demandée à la main : la liste IPTV et tous les serveurs Jellyfin.
  Future<void> refreshAll() async {
    DiskImage.retryAll();
    await Future.wait([
      if (currentSource != null) setSource('${currentSource!['id']}', force: true),
      if (localSources.isNotEmpty) loadLocal(force: true),
    ]);
  }

  /// Affiches des premières pages téléchargées d'avance, quand la connexion est libre.
  Future<void> _warmImages() async {
    if (_disposed) return;
    final urls = [
      for (final k in const ['movie', 'series']) ...[
        for (final i in recent(k, 60)) i.logo,
        for (final i in topRated(k).take(20)) i.logo,
        for (final c in categories(k, limit: 5)) for (final i in inGroup(k, c.group).take(20)) i.logo,
      ],
      for (final i in trendingChannels(24)) i.logo,
    ];
    final n = await DiskImage.prefetch(urls, parallel: 3, max: 400);
    if (n > 0) log('$n affiches préparées pour les premières pages');
  }

  Timer? _syncT;

  /// Peu après l'ouverture : si les listes sont anciennes, elles sont actualisées en arrière-plan.
  void _startSync() {
    if (playing || loading) {
      _syncT = Timer(const Duration(seconds: 60), _startSync);
      return;
    }
    unawaited(_warmImages());
    _autoRefresh('après l’ouverture');
  }

  bool _autoRefresh(String when) {
    final h = (pset['auto_refresh_h'] as num? ?? 24).toInt();
    if (h <= 0 || playing) return false;
    var any = false;
    if (!localLoading) {
      // Jellyfin : une petite question suffit à savoir si la médiathèque a changé, donc vérifiée chaque heure
      if (localSources.any((x) => _age(x) > 3600)) {
        unawaited(loadLocal(force: true));
        any = true;
      }
    }
    final src = currentSource;
    if (src != null && !loading && _age(src) > h * 3600) {
      log('Actualisation automatique de « ${src['name']} » ($when)');
      unawaited(setSource('${src['id']}', force: true));
      any = true;
    }
    return any;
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

  /// Fiche d'une source modifiée. Identifiants changés : les liens déjà enregistrés (favoris, reprises) suivent.
  void updateSource(Map<String, dynamic> src, Map<String, dynamic> next) {
    const link = ['type', 'url', 'server', 'user', 'password', 'live_ext'];
    final id = '${src['id']}';
    final changed = link.any((k) => '${src[k]}' != '${next[k]}');
    final before = secretsOf(src);
    final keep = {
      for (final e in src.entries)
        if (!link.contains(e.key) && !const ['id', 'name', 'file'].contains(e.key) &&
            (!changed || const ['epg', 'epg_auto', 'updated_ts', 'device', 'vault'].contains(e.key))) e.key: e.value,
      if (changed && src['type'] == 'jellyfin') 'old_token': src['token'],
    };
    src
      ..clear()
      ..addAll(next)
      ..addAll(keep)
      ..['id'] = id;
    final after = secretsOf(src);
    if (keep.remove('vault') == true) {
      // identifiants perdus par l'appareil et saisis à nouveau : les liens enregistrés les retrouvent
      src.remove('vault');
      for (final (real, mark) in after) {
        _replaceInConfig(mark, real);
      }
    }
    if (before.length == after.length) {
      for (final (i, x) in before.indexed) {
        if (x.$1 != after[i].$1) _replaceInConfig(x.$1, after[i].$1);
      }
    }
    save();
    if (changed || currentSource?['id'] == id) {
      unawaited(setSource(id, force: changed));
    } else {
      notifyListeners();
    }
  }

  /// Vrai si [sid] est un serveur Jellyfin (bibliothèque locale).
  bool isLocalSource(String sid) => sources.any((x) => x['id'] == sid && x['type'] == 'jellyfin');

  Future<void> deleteSource(String sid) async {
    sources.removeWhere((s) => s['id'] == sid);
    for (final f in cacheFiles(_base(sid))) {
      try {
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
    try {
      await File('${_dir.path}/playlists/$sid.m3u').delete();
    } catch (_) {}
    if (currentSource?['id'] == sid) {
      currentSource = null;
      _install(iptv: Prepared.empty);
      if (iptvSources.isNotEmpty) unawaited(setSource(iptvSources.first['id'] as String));
    }
    unawaited(loadLocal());
    save();
    notifyListeners();
  }

  // ------------------------------------------------------------ bibliothèque
  /// Reconstruit la bibliothèque affichée (profil enfant, doublons, catégories masquées) sans bloquer l'écran.
  Future<void> _rebuild({bool hideFirst = false}) async {
    if (hideFirst) _install(iptv: Prepared.empty, local: Prepared.empty); // profil enfant : l'ancien contenu disparaît d'abord
    if (localSources.isNotEmpty) {
      _openLocalShowcase();
      unawaited(loadLocal());
    }
    final src = currentSource;
    if (src == null || !_cached('${src['id']}')) {
      notifyListeners();
      return;
    }
    if (hideFirst) _openShowcase();
    loading = true;
    notifyListeners();
    try {
      await _open();
    } catch (e) {
      log('Reconstruction de la liste impossible : $e');
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  Set<String> _hiddenSet() => ((cfg['hidden_groups'] as List?) ?? const []).map((e) => '$e').toSet();

  /// Met en place une nouvelle liste IPTV et / ou une nouvelle médiathèque Jellyfin.
  void _install({Prepared? iptv, Prepared? local, Remap? remap}) {
    if (local != null) _local = local;
    if (iptv != null) {
      _iptv = iptv;
      sourceInfo = iptv.info;
      if (remap != null) _applyRemap(remap);
      if (iptv.alias.isNotEmpty) _applyAlias(iptv.alias);
    }
    libVersion++;
    _derived.clear();
    _twins = null;
    byKind = {
      'live': _iptv.byKind['live'] ?? const [],
      for (final k in const ['movie', 'series'])
        k: _joined(_iptv.byKind[k] ?? const [], _local.byKind[k] ?? const []),
    };
    byUrl = _local.items.isEmpty ? _iptv.byUrl : _Both(_local.byUrl, _iptv.byUrl);
    final shown = '${currentSource?['id']}|${_iptv.fp}|${_iptv.counts}|${_local.fp}|${_local.counts}';
    if (shown != _shown) {
      _shown = shown;
      showVersion++;
    }
  }

  static List<Item> _joined(List<Item> a, List<Item> b) => b.isEmpty ? a : (a.isEmpty ? b : [...b, ...a]);

  /// Favoris dont le lien a changé à l'actualisation, retrouvés par nom de chaîne ou par titre.
  void _applyRemap(Remap r) {
    final (favs, keys, moved, fp) = r;
    final before = {for (final u in keys.keys) u};
    if (moved > 0) {
      // les favoris ajoutés ou retirés pendant la lecture sont respectés
      final kept = favorites.where((u) => !before.contains(u) || favs.contains(u));
      favorites = {...kept, ...favs};
      log('$moved favori(s) retrouvé(s) après l\'actualisation de la liste');
    }
    cfg['fav_keys'] = <String, dynamic>{...(cfg['fav_keys'] as Map).cast<String, dynamic>(), ...keys};
    (cfg['remap'] ??= <String, dynamic>{})['${currentSource?['id']}|${profile?['id']}'] = fp;
    save();
  }

  /// Chaînes regroupées : favoris et historique suivent le lien qui représente la chaîne.
  void _applyAlias(Map<String, String> alias) {
    final moved = favorites.where(alias.containsKey).map((u) => alias[u]!).toSet();
    if (moved.isNotEmpty) favorites = favorites.where((u) => !alias.containsKey(u)).toSet()..addAll(moved);
    final h = liveHist;
    for (final u in h.keys.where(alias.containsKey).toList()) {
      final to = alias[u]!;
      h[to] = ((h[to] as num?) ?? 0) + ((h.remove(u) as num?) ?? 0);
    }
  }

  // ------------------------------------------------------------ même titre dans plusieurs sources
  Map<String, List<Item>>? _twins; // lien → les autres versions (dans l'autre source)
  final Set<String> _hiddenTwins = {}; // versions non répétées dans les listes communes

  Map<String, List<Item>> get _twinMap {
    final known = _twins;
    if (known != null) return known;
    final m = <String, List<Item>>{};
    _hiddenTwins.clear();
    if (pset['merge_sources'] != false) {
      for (final k in const ['movie', 'series']) {
        (_local.titles[k] ?? const {}).forEach((key, mine) {
          final theirs = _iptv.titles[k]?[key];
          if (theirs == null) return;
          for (final a in mine) {
            for (final b in theirs) {
              if (a.year.isNotEmpty && b.year.isNotEmpty && a.year != b.year) continue;
              (m[a.url] ??= []).add(b);
              (m[b.url] ??= []).add(a);
              _hiddenTwins.add(localDown.contains(a.tvgId) ? a.url : b.url);
            }
          }
        });
      }
    }
    return _twins = m;
  }

  /// Le même titre dans une autre source (Jellyfin ou liste IPTV), pour pouvoir choisir ou se dépanner.
  List<Item> alternates(Item it) => _twinMap[it.url] ?? const [];

  /// Réunit deux listes déjà triées, sans répéter un titre présent dans les deux sources.
  List<Item> _mix(List<Item> a, List<Item> b, num Function(Item) key) {
    if (b.isEmpty) return a;
    _twinMap;
    final out = <Item>[];
    var i = 0, j = 0;
    while (i < a.length || j < b.length) {
      final it = j >= b.length || (i < a.length && key(a[i]) > key(b[j])) ? a[i++] : b[j++];
      if (!_hiddenTwins.contains(it.url)) out.add(it);
    }
    return out;
  }

  /// Les derniers ajouts d'un type, toutes sources réunies.
  List<Item> recent(String kind, int n) => _memo('recent|$kind',
      () => _mix(_iptv.recent[kind] ?? const [], _local.recent[kind] ?? const [], (i) => i.addedInt)).take(n).toList();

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
      () => _mix(_iptv.newest[kind] ?? _iptv.byKind[kind] ?? const [], _local.newest[kind] ?? const [], (i) => i.addedInt));

  static double _rate(Item i) => double.tryParse(i.ratingStr) ?? 0;

  /// Tous les titres d'un type, les mieux notés d'abord (ne pas modifier la liste renvoyée).
  List<Item> topRated(String kind) => _memo('top|$kind',
      () => _mix(_iptv.top[kind] ?? _iptv.byKind[kind] ?? const [], _local.top[kind] ?? const [], _rate));

  /// « Pour vous » : les mieux notés des genres de Ma liste et des titres déjà commencés, sans ceux déjà vus.
  /// Vide tant qu'il n'y a ni favori ni lecture.
  List<Item> recommended(String kind, [int n = 30]) => _memo('reco|${profile?['id']}|$kind|${favorites.length}|${progress.length}|$n', () {
        final known = <String>{...favorites, ...progress.keys};
        for (final v in progress.values) {
          final ser = v is Map ? v['series'] : null;
          if (ser is Map) known.add('${ser['url']}');
        }
        final weight = <String, int>{};
        for (final url in known) {
          final it = byUrl[url];
          if (it == null || it.kind != kind) continue;
          for (final g in shownGroups(it)) {
            weight[g] = (weight[g] ?? 0) + 1;
          }
        }
        final best = (weight.keys.toList()..sort((a, b) => weight[b]!.compareTo(weight[a]!))).take(4).toSet();
        if (best.isEmpty) return const <Item>[];
        return topRated(kind).where((i) => !known.contains(i.url) && shownGroups(i).any(best.contains)).take(n).toList();
      });

  /// Titres d'une catégorie (genre), dans l'ordre du fournisseur (ne pas modifier la liste renvoyée).
  List<Item> inGroup(String kind, String group, {bool local = false}) => _memo('group|$kind|$group|$local', () {
        if (local) return _local.groups[kind]?[group] ?? const <Item>[];
        final mine = _local.groups[kind]?[_genres(kind)[group] ?? group] ?? const <Item>[];
        return _joined(_iptv.groups[kind]?[group] ?? const [], mine);
      });

  /// Catégories sous lesquelles un titre est affiché (un genre Jellyfin rejoint la catégorie IPTV de même nom).
  Iterable<String> shownGroups(Item it) => it.genres.isEmpty ? [it.group] : it.groups.map((g) => _iptvGroup(it.kind)[g] ?? g);
  Map<String, String> _iptvGroup(String kind) =>
      _memo('ungenres|$kind', () => {for (final e in _genres(kind).entries) e.value: e.key});

  /// Catégorie IPTV → genre Jellyfin de même nom (« VOD | ACTION » et « Action »).
  Map<String, String> _genres(String kind) => _memo('genres|$kind', () {
        final mine = {for (final c in _local.cats[kind] ?? const <Cat>[]) norm(prettyGroup(c.$1)): c.$1};
        if (mine.isEmpty) return const {};
        final out = <String, String>{};
        for (final c in _iptv.cats[kind] ?? const <Cat>[]) {
          final g = mine.remove(norm(prettyGroup(c.$1)));
          if (g != null) out[c.$1] = g;
        }
        return out;
      });

  Item? matchTitle(String kind, String title, [String original = '', String year = '']) {
    for (final t in [title, original]) {
      if (t.isEmpty) continue;
      final key = titleKey(t);
      final c = _joined(_iptv.titles[kind]?[key] ?? const [], _local.titles[kind]?[key] ?? const []);
      if (c.isEmpty) continue;
      final it = c.firstWhere((x) => year.isNotEmpty && x.year == year, orElse: () => c.first);
      _matched.add(it.url);
      return it;
    }
    return null;
  }

  List<Item> titlesWithActor(String name) {
    return [for (final u in _actorIndex[norm(name)] ?? const <String>{}) if (byUrl[u] != null) byUrl[u]!];
  }

  static final _yearRe = RegExp(r'^(19|20)\d\d$');

  /// Recherche par mots du titre et/ou par année (« 2024 », « dune 2021 »).
  /// [local] : dans Jellyfin au lieu de la liste IPTV.
  List<Item> search(String query, String kind, {int limit = 80, bool local = false}) {
    final terms = norm(query).split(whitespaceRe).where((e) => e.isNotEmpty).toList();
    if (terms.isEmpty) return [];
    final years = terms.where(_yearRe.hasMatch).toList();
    final words = terms.where((t) => !_yearRe.hasMatch(t)).toList();
    final pool = (local ? _local : _iptv).byKind[kind] ?? const <Item>[];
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
    final top = _iptv.topCountry;
    for (final i in live) {
      if (out.length >= n) break;
      if ((top.isEmpty || i.country == top) && seen.add(i.url)) out.add(i);
    }
    return out.take(n).toList();
  }

  /// Catégories d'un type, dans l'ordre choisi puis les plus fournies d'abord ; les genres de Jellyfin s'y ajoutent.
  List<CatTile> categories(String kind, {int limit = 10000, bool special = false}) =>
      _memo('cats|$kind|$limit|$special', () => _categories(kind, limit: limit, special: special));

  List<CatTile> _categories(String kind, {int limit = 10000, bool special = false}) {
    final unit = kind == 'live' ? 'chaîne' : 'titre';
    final out = <CatTile>[
      if (special)
        CatTile(kind: kind, special: true, name: {
          'movie': 'Films par catégories', 'series': 'Séries par catégories', 'live': 'Chaînes par catégories'
        }[kind]!),
    ];
    final same = _genres(kind);
    final mine = {for (final c in _local.cats[kind] ?? const <Cat>[]) c.$1: c};
    final all = <Cat>[
      for (final c in _iptv.cats[kind] ?? const <Cat>[])
        if (mine.remove(same[c.$1]) case final m?) (c.$1, c.$2 + m.$2, m.$3.isNotEmpty ? m.$3 : c.$3) else c,
      ...mine.values,
    ];
    for (final (group, n, logo) in orderedCats(all, _opts().order).take(limit)) {
      final cc = kind == 'live' ? detectCountry(group: group) : 'ZZ';
      final u = n > 1 ? '${unit}s' : unit;
      out.add(CatTile(kind: kind, group: group, name: prettyGroup(group),
          sub: cc != 'ZZ' ? '${countryName(cc)} · $n $u' : '$n $u', logo: logo));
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
    final local = byUrl[url];
    if (local != null && isLocal(local)) {
      final src = sourceOf(local), on = favorites.contains(url), id = _jfId(local);
      if (src != null) {
        src['favs'] = {for (final x in (src['favs'] as List?) ?? const []) if ('$x' != id) '$x', if (on) id}.toList();
        _jfSend(src, (c) => c.setFavorite(id, on));
      }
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
    _putProgress(it, pos, len);
    save();
  }

  void _putProgress(PlayItem it, int pos, int len, {int? at}) {
    progress[it.url] = {
      'pos': pos, 'len': len, 't': at ?? DateTime.now().millisecondsSinceEpoch, 'done': pos / len >= 0.95,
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
      // les titres Jellyfin se reprennent quelle que soit la liste IPTV choisie
      if ((v['src'] != src && !(jellyfinIsDirect(e.key) && localSources.isNotEmpty)) || v['done'] == true || ((v['len'] as num?) ?? 0) <= 0) continue;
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

  String _metaKey(Item item) => 'v3|${item.kind}|${isLocal(item) ? 'jf4' : currentSource?['id']}|${isLocal(item) ? _jfId(item) : item.url}|$lang|${tmdbKey.isNotEmpty}';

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
      final src = isLocal(item) ? sourceOf(item) : currentSource; // chaque fiche est demandée à son propre serveur
      return await (item.kind == 'series'
          ? seriesMeta(src, item, tmdbKey, lang)
          : movieMeta(src, item, tmdbKey, lang)).timeout(const Duration(seconds: 25));
    } finally {
      _metaRunning--;
      if (_metaQueue.isNotEmpty) _metaQueue.removeLast().complete(); // la dernière demandée est celle à l'écran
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
    if (key == 'merge_sources' && old != v) _install();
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
    m = _mask(m);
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
    _syncT?.cancel();
    _showcaseT?.cancel();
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

  // ------------------------------------------------------------ maintenance
  DateTime _lastClean = DateTime.fromMillisecondsSinceEpoch(0);

  Timer? _idleT;
  void _idleRefresh() {
    if (idle) _autoRefresh('télécommande au repos');
  }

  Future<void> maintenanceTick() async {
    final now = DateTime.now();
    if (pset['auto_backup'] != false) await autoBackup();
    unawaited(DiskImage.touchSeen());
    if (now.difference(_lastClean).inHours >= 24) unawaited(cleanNow());
    if (autoCacheRelax(cfg)) log('Profil AUTO : connexion stable, mémoire tampon ramenée à ${cfg['auto_live_cache']} s');
    save();
  }

  /// Dernière touche de télécommande / clavier ou toucher d'écran.
  DateTime lastInput = DateTime.now();
  bool get idle => DateTime.now().difference(lastInput) > const Duration(minutes: 3);

  /// Vrai pendant la lecture (pas d'actualisation automatique à ce moment-là).
  bool get playing => _playing;
  bool _playing = false;
  set playing(bool v) {
    _playing = v;
    DiskImage.paused = v; // toute la connexion pour la vidéo
  }

  /// Mesures du lecteur en cours (panneau Diagnostic et administration web).
  Map<String, dynamic> Function()? diag;

  /// Chaîne → (qualité maximale après un repli, heure) : mémorisé le temps de la session.
  final Map<String, (int, DateTime)> degraded = {};

  Future<int> cleanNow() async {
    _lastClean = DateTime.now();
    final mb = (pset['cache_max_mb'] as num? ?? 500).toInt();
    await DiskImage.touchSeen();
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
      await f.writeAsString(_vaultOk == true ? protectConfig(backupData()).$1 : jsonEncode(backupData()));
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
    data = revealConfig(jsonEncode(data), _safe); // sauvegarde automatique : identifiants repris du coffre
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
