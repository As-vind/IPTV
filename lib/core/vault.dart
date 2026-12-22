// Identifiants des sources (mots de passe, jetons, liens avec compte) : gardés dans le coffre de l'appareil
// (Keystore d'Android, trousseau d'Apple, DPAPI de Windows) et jamais en clair dans la configuration.
import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'library.dart' show Secrets;
import 'sync.dart' show secretsOf;

/// Accès au coffre. [read] : null si rien n'y est encore ; erreur si le coffre est illisible ou absent.
class Vault {
  static const _key = 'identifiants';
  static const _store = FlutterSecureStorage(
    aOptions: AndroidOptions(resetOnError: false), // une erreur passagère ne doit jamais effacer les comptes
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );
  const Vault();

  Future<Map<String, dynamic>?> read() async {
    final t = await _store.read(key: _key).timeout(const Duration(seconds: 8));
    return t == null ? null : Map<String, dynamic>.from(jsonDecode(t) as Map);
  }

  /// Écrit puis relit : renvoie vrai seulement si les identifiants sont vraiment à l'abri.
  Future<bool> write(Map<String, dynamic> d) async {
    final t = jsonEncode(d);
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        await _store.write(key: _key, value: t).timeout(const Duration(seconds: 8));
        if (await _store.read(key: _key).timeout(const Duration(seconds: 8)) == t) return true;
      } catch (_) {
        // clé devenue inutilisable (appareil restauré…) : coffre recréé, son contenu est réécrit aussitôt
        try {
          await _store.deleteAll().timeout(const Duration(seconds: 8));
        } catch (_) {
          return false;
        }
      }
    }
    return false;
  }
}

const _fields = ['password', 'token', 'old_token'];

/// Configuration sans identifiants : ils sont rendus à part, et les liens qui les contiennent
/// (favoris, reprises, téléchargements…) portent une marque à leur place.
(String text, Map<String, dynamic> secrets) protectConfig(Map<String, dynamic> cfg) {
  final secrets = <String, dynamic>{};
  final marks = <(String, String)>[];
  final sources = [
    for (final x in (cfg['sources'] as List?) ?? const [])
      if (x is Map)
        () {
          final src = Map<String, dynamic>.from(x);
          final sec = secretsOf(src);
          marks.addAll(sec);
          final s = <String, dynamic>{for (final k in _fields) if ('${src[k] ?? ''}'.isNotEmpty) k: src.remove(k)};
          if (src['type'] == 'm3u' && sec.isNotEmpty) s['url'] = src['url'];
          if (s.isEmpty) return src;
          secrets['${src['id']}'] = s;
          return src..['vault'] = true;
        }(),
  ];
  final key = '${cfg['tmdb_key'] ?? ''}';
  if (key.isNotEmpty) secrets['_tmdb'] = key;
  return (hideSecrets(jsonEncode({...cfg, 'sources': sources, if (key.isNotEmpty) 'tmdb_key': '\u2039tmdb\u203a'}), marks), secrets);
}

/// Configuration complète, à partir du texte enregistré et du contenu du coffre.
Map<String, dynamic> revealConfig(String text, Map<String, dynamic> secrets) {
  final marks = <(String, String)>[];
  for (final x in ((jsonDecode(text) as Map)['sources'] as List?) ?? const []) {
    if (x is! Map) continue;
    final s = secrets['${x['id']}'];
    if (s is Map) marks.addAll(secretsOf({...x, ...s}));
  }
  for (final (real, mark) in marks) {
    text = text.replaceAll(mark, real);
  }
  final cfg = Map<String, dynamic>.from(jsonDecode(text) as Map);
  for (final x in (cfg['sources'] as List?) ?? const []) {
    if (x is! Map) continue;
    final s = secrets['${x['id']}'];
    if (s is Map) {
      s.forEach((k, v) => x[k] = v);
      x.remove('vault');
    }
  }
  if (cfg['tmdb_key'] == '\u2039tmdb\u203a') cfg['tmdb_key'] = '${secrets['_tmdb'] ?? ''}';
  return cfg;
}

String hideSecrets(String text, Secrets marks) {
  for (final (real, mark) in marks) {
    text = text.replaceAll(real, mark);
  }
  return text;
}
