// Mises à jour : la dernière version publiée sur GitHub (As-vind/IPTV, page Releases), téléchargée et installée
// depuis l'application. Pas dans les versions des stores : Google Play et l'App Store s'en chargent eux-mêmes.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'net.dart';
import 'store.dart';

const kReleasesPage = 'https://github.com/As-vind/IPTV/releases/latest';
const _kLatestApi = 'https://api.github.com/repos/As-vind/IPTV/releases/latest';
const _kAllApi = 'https://api.github.com/repos/As-vind/IPTV/releases?per_page=10';

/// Version publiée sur GitHub.
class Release {
  final String version; // « 3.0.90 »
  final String notes;
  final String page;
  final Map<String, String> assets; // nom du fichier → lien de téléchargement
  final bool trial; // version d'essai, proposée seulement à qui le demande
  const Release(this.version, this.notes, this.page, this.assets, {this.trial = false});

  /// La plus récente des versions publiées, essais compris, qui a un fichier pour cet appareil.
  static Release? newest(List<dynamic> all, String os) {
    Release? best;
    for (final j in all.whereType<Map<String, dynamic>>()) {
      if (j['draft'] == true) continue;
      final r = Release.fromJson(j);
      if (r.assetFor(os) != null && (best == null || compareVersions(r.version, best.version) > 0)) best = r;
    }
    return best;
  }

  factory Release.fromJson(Map<String, dynamic> j) => Release(
        '${j['tag_name'] ?? ''}'.replaceFirst(RegExp(r'^v'), ''),
        '${j['body'] ?? ''}',
        '${j['html_url'] ?? kReleasesPage}',
        {
          for (final a in (j['assets'] as List? ?? const []))
            if (a is Map) '${a['name']}': '${a['browser_download_url']}',
        },
        trial: j['prerelease'] == true,
      );

  /// Fichier à installer sur cet appareil (APK, installateur Windows, Mac, iPad), ou null.
  MapEntry<String, String>? assetFor(String os) {
    bool want(String n) => switch (os) {
          'android' => n.endsWith('.apk'),
          'windows' => n.endsWith('-Windows-Setup.exe'),
          'macos' => n.endsWith('-Mac.zip'),
          'ios' => n.endsWith('.ipa'),
          _ => false,
        };
    for (final e in assets.entries) {
      if (want(e.key)) return e;
    }
    return null;
  }
}

/// Compare deux versions « 3.0.88 » chiffre par chiffre : positif si [a] est plus récente que [b].
int compareVersions(String a, String b) {
  List<int> p(String v) => [for (final x in v.split('.')) int.tryParse(x.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0];
  final x = p(a), y = p(b);
  for (var i = 0; i < (x.length > y.length ? x.length : y.length); i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d;
  }
  return 0;
}

/// Mises à jour possibles ici : pas dans les versions des stores, ni dans une compilation locale (sans numéro).
bool get updatesSupported => !kStoreBuild && kAppBuild > 0;

class Updater extends ChangeNotifier {
  final AppState s;
  Updater(this.s);

  Release? latest;
  bool checking = false;
  String? error;
  double? progress; // téléchargement en cours (0 → 1)
  DateTime? checkedAt;

  /// Versions d'essai proposées aussi (Paramètres → Mises à jour) ; non par défaut.
  bool get trials => s.pset['update_trials'] == true;

  Future<void> setTrials(bool v) async {
    s.setSetting('update_trials', v);
    await check();
  }

  /// Une version plus récente que celle-ci est publiée.
  bool get available => latest != null && compareVersions(latest!.version, kAppFullVersion) > 0;

  Future<Release?> check() async {
    if (checking) return latest;
    checking = true;
    error = null;
    notifyListeners();
    try {
      Future<dynamic> ask(String url) async => jsonDecode(await getText(url,
          headers: const {'Accept': 'application/vnd.github+json'}, timeout: const Duration(seconds: 20)));
      final trial = trials ? Release.newest(await ask(_kAllApi) as List, Platform.operatingSystem) : null;
      latest = trial ?? Release.fromJson(Map<String, dynamic>.from(await ask(_kLatestApi) as Map));
      checkedAt = DateTime.now();
      s.cfg['update_checked'] = checkedAt!.millisecondsSinceEpoch;
      s.save();
      if (available) s.log('Mise à jour disponible : ${latest!.version} (installée : $kAppFullVersion)');
    } catch (e) {
      error = 'Impossible de joindre GitHub : $e';
    } finally {
      checking = false;
      notifyListeners();
    }
    return latest;
  }

  /// Vérification automatique au démarrage, au plus deux fois par jour.
  Future<bool> autoCheck() async {
    if (!updatesSupported || s.pset['update_check'] == false) return false;
    final last = (s.cfg['update_checked'] as num?)?.toInt() ?? 0;
    if (DateTime.now().millisecondsSinceEpoch - last < const Duration(hours: 12).inMilliseconds) return false;
    await check();
    return available;
  }

  /// Télécharge la nouvelle version et lance son installation. Renvoie un message pour l'utilisateur,
  /// ou null quand l'installateur a pris le relais.
  Future<String?> install() async {
    final r = latest;
    if (r == null) return 'Recherchez d’abord une mise à jour.';
    final a = r.assetFor(Platform.operatingSystem);
    if (a == null || Platform.isIOS || Platform.isMacOS || Platform.isLinux) {
      // iPad : à installer avec Sideloadly / AltStore ; Mac : à glisser dans Applications → page de la version
      return 'page';
    }
    try {
      final dir = Directory('${(await getTemporaryDirectory()).path}/updates');
      await dir.create(recursive: true);
      final f = File('${dir.path}/${a.key}');
      progress = 0;
      notifyListeners();
      await _download(a.value, f);
      s.log('Mise à jour ${r.version} téléchargée');
      if (Platform.isAndroid) {
        await const MethodChannel('iptv/system').invokeMethod('installApk', {'path': f.path});
        return null;
      }
      if (Platform.isWindows) {
        // l'installateur ferme l'application, la remplace et propose de la relancer
        await Process.start(f.path, const [], mode: ProcessStartMode.detached);
        exit(0);
      }
      return 'page';
    } catch (e) {
      return 'Mise à jour impossible : $e';
    } finally {
      progress = null;
      notifyListeners();
    }
  }

  Future<void> _download(String url, File f) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 30);
    try {
      final rq = await c.getUrl(Uri.parse(url));
      rq.headers.set('User-Agent', kUserAgent);
      final rs = await rq.close();
      if (rs.statusCode >= 400) throw HttpStatusError(rs.statusCode, url);
      final total = rs.contentLength;
      var got = 0;
      final sink = f.openWrite();
      try {
        await for (final chunk in rs.timeout(const Duration(seconds: 60))) {
          sink.add(chunk);
          got += chunk.length;
          if (total > 0 && (got * 100 ~/ total) != ((progress ?? 0) * 100).floor()) {
            progress = got / total; // un rafraîchissement par pour cent, pas un par morceau reçu
            notifyListeners();
          }
        }
      } finally {
        await sink.close();
      }
      if (total > 0 && got != total) throw const HttpException('téléchargement incomplet');
    } finally {
      c.close();
    }
  }
}
