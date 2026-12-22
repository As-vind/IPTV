// Bibliothèque : préparation d'une liste (titres, index, tris) et cache binaire.
//
// Rien ici ne dépend de l'écran : tout s'exécute dans un isolat. Une liste préparée est enregistrée telle
// quelle ; à la relance elle est relue sans refaire les analyses (pays, titres, regroupement, tris),
// qui prenaient l'essentiel du temps. Deux fichiers par source :
//  • « .top » : ce que montrent les premières pages (quelques centaines de titres), lu avant la première image ;
//  • « .lib » : la bibliothèque complète, lue ensuite en arrière-plan.
// La liste brute (« .raw ») sert à refaire la préparation quand un réglage change (catégorie masquée…).
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'channels.dart';
import 'models.dart';
import 'net.dart' show decodeBody;
import 'text.dart';

const kKinds = ['live', 'movie', 'series'];

/// Catégorie : nom du fournisseur, nombre de titres et première image.
typedef Cat = (String group, int count, String logo);

/// Liste prête à afficher : éléments filtrés / regroupés, titres nettoyés, index et tris.
class Prepared {
  final List<Item> items;
  final Map<String, List<Item>> byKind;
  final Map<String, Item> byUrl;
  final Map<String, Map<String, List<Item>>> titles;
  final String fp; // empreinte de la liste brute (savoir si une actualisation n'apporte rien de neuf)
  final Map<String, List<Item>> recent; // « derniers ajouts » par type
  final Map<String, List<Item>> newest, top; // tout le type : plus récents d'abord, mieux notés d'abord
  final Map<String, Map<String, List<Item>>> groups;
  final Map<String, List<Cat>> cats;
  final Map<String, List<Cat>> rawCats; // toutes les catégories, masquées comprises (administration)
  final String topCountry; // pays le plus représenté dans les chaînes
  final Map<String, String> alias; // flux d'une chaîne regroupée → lien qui la représente
  final Map<String, int> counts;
  final bool partial; // « vitrine » : seulement ce que montrent les premières pages
  String info = '';
  Prepared(this.items, this.byKind, this.byUrl, this.titles, this.fp,
      {this.recent = const {}, this.newest = const {}, this.top = const {}, this.groups = const {},
      this.cats = const {}, this.rawCats = const {}, this.topCountry = '', this.alias = const {},
      this.counts = const {}, this.partial = false});

  static final empty = Prepared(const [], const {'live': [], 'movie': [], 'series': []}, const {}, const {}, '');
}

/// Les derniers ajouts d'une liste (plus récent d'abord).
List<Item> recentOf(List<Item> lst, int want) {
  if (!lst.take(200).any((i) => i.added.isNotEmpty)) return lst.reversed.take(want).toList();
  return _byAdded(lst).take(want).toList();
}

/// Tri stable : à égalité, l'ordre du fournisseur est gardé.
List<Item> _sorted(List<Item> l, num Function(Item) key) {
  final k = [for (final i in l) key(i)];
  final idx = List<int>.generate(l.length, (i) => i)
    ..sort((a, b) {
      final c = k[b].compareTo(k[a]);
      return c != 0 ? c : a - b;
    });
  return [for (final i in idx) l[i]];
}

List<Item> _byAdded(List<Item> l) => _sorted(l, (i) => i.addedInt);
List<Item> _byRating(List<Item> l) => _sorted(l, (i) => double.tryParse(i.ratingStr) ?? 0);

/// Tri alphabétique (sans tenir compte des accents ni de la casse).
List<Item> sortedByTitle(List<Item> l) {
  final t = [for (final i in l) (norm(i.title.isEmpty ? i.name : i.title), i)]..sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final e in t) e.$2];
}

/// Empreinte rapide : deux listes identiques donnent la même. Tout ce qui se voit compte (lien, nom,
/// image, catégorie, note) : une affiche remplacée par le fournisseur est bien une nouveauté.
String libFingerprint(List<Item> its) {
  var h = 0xcbf29ce484222325;
  for (final it in its) {
    for (final s in [it.url, it.name, it.logo, it.group, it.rating, it.added]) {
      h = (h ^ s.hashCode) * 0x100000001b3;
      h ^= h >>> 29;
    }
  }
  return '${its.length}:${(h & 0x7fffffffffffffff).toRadixString(16)}';
}

/// Réglages qui changent la liste affichée.
class LibOptions {
  final bool kids, dedupe;
  final Set<String> hidden;
  final List<String> order; // ordre des catégories choisi
  const LibOptions({this.kids = false, this.hidden = const {}, this.dedupe = true, this.order = const []});
  String get key => fnv('$kids|$dedupe|${(hidden.toList()..sort()).join('\u0001')}|${order.join('\u0001')}');
}

/// Prépare une liste brute (à lancer dans un isolat).
Prepared prepareLibrary((List<Item>, bool, Set<String>, bool) a) {
  final (raw, kids, hidden, dedupe) = a;
  final rawCats = _catsOf(raw);
  var its = raw;
  if (kids) its = raw.where((i) => !adultRe.hasMatch('${i.group} ${i.name}')).toList();
  if (hidden.isNotEmpty) its = its.where((i) => !hidden.contains(i.group)).toList();
  if (dedupe) its = groupVariants(its);
  // quelques centaines de catégories pour des dizaines de milliers d'éléments : nom lisible calculé une fois
  final pretty = <String, String>{};
  String prettyOf(String g) => pretty[g] ??= prettyGroup(g);
  final alias = <String, String>{};
  for (final it in its) {
    if (it.kind == 'movie' || it.kind == 'series') {
      final (t, y) = cleanTitle(it.name);
      it.title = t;
      it.year = y;
      final rv = double.tryParse(it.rating);
      it.ratingStr = (rv != null && rv > 0) ? (rv > 10 ? rv / 10 : rv).toStringAsFixed(1) : '';
      final pg = prettyOf(it.group);
      it.sub = it.year.isEmpty ? pg : (pg.isEmpty ? it.year : '${it.year} · $pg');
    } else {
      // regroupée : nom affiché déjà calculé par groupVariants (displayName)
      it.title = it.grouped ? (it.title.isNotEmpty ? it.title : displayName(it.name)) : stripLeadTags(it.name);
      it.sub = prettyOf(it.group);
      if (it.grouped) {
        for (final v in it.variants) {
          if (v.url != it.url) alias[v.url] = it.url;
        }
      }
    }
  }
  return _index(its, libFingerprint(raw), rawCats: rawCats, alias: alias);
}

Map<String, List<Cat>> _catsOf(List<Item> its) {
  final n = <String, Map<String, int>>{}, logo = <String, Map<String, String>>{};
  for (final i in its) {
    final m = n[i.kind] ??= {};
    for (final g in i.groups) {
      m[g] = (m[g] ?? 0) + 1;
      if (i.logo.isNotEmpty) (logo[i.kind] ??= {}).putIfAbsent(g, () => i.logo);
    }
  }
  return {
    for (final e in n.entries) e.key: [for (final g in e.value.entries) (g.key, g.value, logo[e.key]?[g.key] ?? '')],
  };
}

/// Index et tris d'une liste dont les titres sont déjà préparés. [newest] et [top] : déjà connus (cache).
Prepared _index(List<Item> its, String fp,
    {Map<String, List<Cat>> rawCats = const {}, Map<String, String> alias = const {},
    Map<String, List<Item>>? newest, Map<String, List<Item>>? top}) {
  final byKind = <String, List<Item>>{'live': [], 'movie': [], 'series': []};
  final byUrl = <String, Item>{};
  final titles = <String, Map<String, List<Item>>>{'movie': {}, 'series': {}};
  final groups = <String, Map<String, List<Item>>>{'live': {}, 'movie': {}, 'series': {}};
  final countries = <String, int>{};
  for (final it in its) {
    byUrl[it.url] = it;
    (byKind[it.kind] ??= []).add(it);
    for (final g in it.groups) {
      ((groups[it.kind] ??= {})[g] ??= []).add(it);
    }
    if (it.kind == 'live') {
      if (it.country != 'ZZ') countries[it.country] = (countries[it.country] ?? 0) + 1;
    } else {
      final t = titles[it.kind];
      if (t != null) (t[titleKey(it.title)] ??= []).add(it);
    }
  }
  final vod = [for (final k in const ['movie', 'series']) if (byKind[k]!.isNotEmpty) k];
  newest ??= {for (final k in vod) k: _byAdded(byKind[k]!)};
  top ??= {for (final k in vod) k: _byRating(byKind[k]!)};
  final best = countries.entries.fold<MapEntry<String, int>?>(null, (a, b) => a == null || b.value > a.value ? b : a);
  return Prepared(its, byKind, byUrl, titles, fp,
      recent: {
        for (final e in byKind.entries)
          e.key: newest[e.key] != null && e.value.take(200).any((i) => i.added.isNotEmpty)
              ? newest[e.key]!.take(200).toList()
              : recentOf(e.value, 200),
      },
      newest: newest, top: top, groups: groups, cats: _catsOf(its), rawCats: rawCats,
      topCountry: best?.key ?? '', alias: alias, counts: {for (final e in byKind.entries) e.key: e.value.length});
}

/// Catégories dans l'ordre d'affichage : celui choisi, puis les plus fournies d'abord.
List<Cat> orderedCats(List<Cat> cats, List<String> order) {
  final o = {for (final (i, g) in order.indexed) g: i};
  return List.of(cats)
    ..sort((a, b) {
      final oa = o[a.$1] ?? 1000000, ob = o[b.$1] ?? 1000000;
      return oa != ob ? oa.compareTo(ob) : b.$2.compareTo(a.$2);
    });
}

/// Ce que montrent les premières pages : assez pour un affichage complet avant la lecture de tout le reste.
Prepared showcase(Prepared p, LibOptions o, Set<String> keep) {
  final pick = <Item>{};
  final recent = {for (final e in p.recent.entries) e.key: e.value.take(e.key == 'live' ? 40 : 200).toList()};
  final top = {for (final e in p.top.entries) e.key: e.value.take(60).toList()};
  final groups = <String, Map<String, List<Item>>>{
    for (final k in kKinds)
      k: {
        for (final c in orderedCats(p.cats[k] ?? const [], o.order).take(6))
          c.$1: (p.groups[k]?[c.$1] ?? const <Item>[]).take(40).toList(),
      },
  };
  final country = (p.byKind['live'] ?? const <Item>[]).where((i) => p.topCountry.isEmpty || i.country == p.topCountry).take(30).toList();
  for (final m in [recent, top, ...groups.values, {'c': country}]) {
    m.values.forEach(pick.addAll);
  }
  for (final u in keep) {
    final it = p.byUrl[u];
    if (it != null) pick.add(it);
  }
  final its = pick.toList();
  final byKind = {for (final k in kKinds) k: [for (final i in its) if (i.kind == k) i]};
  final titles = <String, Map<String, List<Item>>>{'movie': {}, 'series': {}};
  for (final i in its) {
    if (i.kind != 'live') (titles[i.kind]![titleKey(i.title)] ??= []).add(i);
  }
  return Prepared(its, byKind, {for (final i in its) i.url: i}, titles, p.fp,
      recent: recent, newest: recent, top: top, groups: groups, cats: p.cats, rawCats: p.rawCats,
      topCountry: p.topCountry, counts: p.counts, partial: true)
    ..info = p.info;
}

// ---------------------------------------------------------------- fichiers
const _magic = 0x334C5049; // « IPL3 »
const _block = 2048;
const _dictCols = 11, _textCols = 11;

/// Identifiants à ne pas écrire en clair dans les fichiers : (texte réel, marque enregistrée à la place).
typedef Secrets = List<(String, String)>;

String _hide(String s, Secrets x) {
  for (final (real, mark) in x) {
    if (s.contains(real)) s = s.replaceAll(real, mark);
  }
  return s;
}

String _show(String s, Secrets x) {
  for (final (real, mark) in x) {
    if (s.contains(mark)) s = s.replaceAll(mark, real);
  }
  return s;
}

/// Début d'une adresse (jusqu'au dernier « / »), commun à des milliers d'éléments.
int _cut(String u) => u.lastIndexOf('/') + 1;

/// Écrit une bibliothèque : d'abord dans un fichier temporaire, puis renommé (jamais de cache à moitié écrit).
void writeLibrary(String path, Prepared p, {String key = '', Secrets secrets = const []}) {
  final tmp = File('$path.tmp');
  final raf = tmp.openSync(mode: FileMode.write);
  try {
    final dict = <String, int>{};
    final words = <String>[];
    int id(String s) => dict[s] ??= () {
          words.add(s);
          return words.length - 1;
        }();
    final at = <Item, int>{for (final (i, it) in p.items.indexed) it: i};
    final body = BytesBuilder(copy: false);
    final n = p.items.length;
    var pos = 16;
    raf.writeFromSync(Uint8List(16));
    void flush() {
      final b = body.takeBytes();
      raf.writeFromSync(b);
      pos += b.length;
    }

    for (var s = 0; s < n; s += _block) {
      final e = min(n, s + _block), c = e - s;
      final ints = Int32List(c * _dictCols), lens = Int32List(c * _textCols);
      final text = StringBuffer();
      for (var i = 0; i < c; i++) {
        final it = p.items[s + i];
        final u = _cut(it.url), l = _cut(it.logo);
        ints.setAll(i * _dictCols, [
          id(it.kind), id(it.group), id(it.country), id(_hide(it.url.substring(0, u), secrets)),
          id(_hide(it.logo.substring(0, l), secrets)), id(it.sub), id('${it.ratingStr}\u0001${it.rating}'),
          id(it.year), id(it.qlabels), id(it.genres),
          (it.grouped ? 1 : 0) | ((it.singleQuality + 1) << 1) | (it.opts.isEmpty ? 0 : id(it.opts.join('\u0001')) + 1) << 8,
        ]);
        final t = [
          it.name, it.title == it.name ? '' : it.title, it.url.substring(u), it.logo.substring(l), it.streamId, it.seriesId,
          it.added, it.tvgId, it.ckey, it.ids, _hide(it.kind == 'live' ? it.variantsText : it.episodesText, secrets),
        ];
        for (var j = 0; j < _textCols; j++) {
          text.write(t[j]);
          lens[i * _textCols + j] = t[j].length;
        }
      }
      final bytes = utf8.encode(text.toString());
      body
        ..add(Uint8List.view(Int32List.fromList([c, bytes.length]).buffer))
        ..add(Uint8List.view(ints.buffer))
        ..add(Uint8List.view(lens.buffer))
        ..add(bytes)
        ..add(Uint8List((4 - bytes.length % 4) % 4));
      flush();
    }
    // tris : numéros des éléments
    List<int> nums(List<Item>? l) => [for (final i in l ?? const <Item>[]) at[i]!];
    final lists = <List<int>>[
      for (final m in [p.newest, p.top]) for (final k in const ['movie', 'series']) nums(m[k]),
    ];
    final counts = Int32List.fromList([for (final l in lists) l.length]);
    body.add(Uint8List.view(counts.buffer));
    for (final l in lists) {
      body.add(Uint8List.view(Int32List.fromList(l).buffer));
    }
    flush();
    final tail = utf8.encode(jsonEncode({
      'key': key, 'fp': p.fp, 'info': p.info, 'n': n, 'words': words, 'country': p.topCountry, 'partial': p.partial,
      'cats': {for (final e in p.cats.entries) e.key: [for (final c in e.value) [c.$1, c.$2, _hide(c.$3, secrets)]]},
      'rawCats': {for (final e in p.rawCats.entries) e.key: [for (final c in e.value) [c.$1, c.$2]]},
      'counts': p.counts,
      if (p.partial) ...{
        'recent': {for (final e in p.recent.entries) e.key: nums(e.value)},
        'groups': {for (final e in p.groups.entries) e.key: {for (final g in e.value.entries) g.key: nums(g.value)}},
      },
    }));
    raf.writeFromSync(tail);
    raf.setPositionSync(0);
    raf.writeFromSync(Uint8List.view(Int32List.fromList([_magic, pos, tail.length, 0]).buffer));
    raf.flushSync();
  } finally {
    raf.closeSync();
  }
  tmp.renameSync(path);
}

/// Relit une bibliothèque. Null si le fichier manque, est abîmé, ou a été préparé avec d'autres réglages ([key]).
Prepared? readLibrary(String path, {String? key, Secrets secrets = const []}) {
  final f = File(path);
  if (!f.existsSync()) return null;
  final raf = f.openSync();
  try {
    final head = raf.readSync(16);
    if (head.length < 16) return null;
    final h = Int32List.view(head.buffer, head.offsetInBytes, 4);
    if (h[0] != _magic || h[1] + h[2] != raf.lengthSync()) return null;
    raf.setPositionSync(h[1]);
    final d = jsonDecode(utf8.decode(raf.readSync(h[2]))) as Map;
    if (key != null && d['key'] != key) return null;
    final n = (d['n'] as num).toInt();
    final words = [for (final w in d['words'] as List) _show(w as String, secrets)];
    final opts = <int, List<String>>{};
    final items = <Item>[];
    raf.setPositionSync(16);
    Uint8List take(int len) {
      final b = raf.readSync(len);
      if (b.length != len) throw const FormatException('cache tronqué');
      return b;
    }

    Int32List ints(int len) {
      final b = take(len * 4);
      return Int32List.view(b.buffer, b.offsetInBytes, len);
    }

    while (items.length < n) {
      final hd = ints(2);
      final c = hd[0];
      final ids = ints(c * _dictCols), lens = ints(c * _textCols);
      final text = utf8.decode(take(hd[1]));
      if (hd[1] % 4 != 0) take(4 - hd[1] % 4);
      var o = 0, j = 0;
      String next() {
        final len = lens[j++];
        if (len == 0) return '';
        final s = text.substring(o, o + len);
        o += len;
        return s;
      }

      for (var i = 0; i < c; i++) {
        final b = i * _dictCols;
        final kind = words[ids[b]], flags = ids[b + 10];
        final name = next(), title = next(), url = next(), logo = next();
        final rate = words[ids[b + 6]];
        final sep = rate.indexOf('\u0001');
        final it = Item(
          name: name, url: words[ids[b + 3]] + url, logo: words[ids[b + 4]] + logo, group: words[ids[b + 1]], kind: kind,
          country: words[ids[b + 2]], streamId: next(), seriesId: next(), added: next(), tvgId: next(),
          rating: rate.substring(sep + 1), genres: words[ids[b + 9]],
          opts: flags >> 8 == 0 ? const [] : opts[flags >> 8] ??= words[(flags >> 8) - 1].split('\u0001'),
        )
          ..ckey = next()
          ..ids = next()
          ..title = title.isEmpty ? name : title
          ..sub = words[ids[b + 5]]
          ..ratingStr = rate.substring(0, sep)
          ..year = words[ids[b + 7]]
          ..qlabels = words[ids[b + 8]]
          ..grouped = flags & 1 == 1
          ..vq = ((flags >> 1) & 0x7f) - 1;
        final more = next();
        if (more.isNotEmpty) {
          if (kind == 'live') {
            it.variantsJson = _show(more, secrets);
          } else {
            it.episodesJson = _show(more, secrets);
          }
        }
        items.add(it);
      }
    }
    final counts = ints(4);
    final lists = [for (final c in counts) [for (final i in ints(c)) items[i]]];
    final newest = {'movie': lists[0], 'series': lists[1]}, top = {'movie': lists[2], 'series': lists[3]};
    Map<String, List<Cat>> cats(String k) => {
          for (final e in (d[k] as Map).entries)
            '${e.key}': [
              for (final c in e.value as List)
                ('${c[0]}', ((c as List)[1] as num).toInt(), c.length > 2 ? _show('${c[2]}', secrets) : ''),
            ],
        };
    List<Item> pick(Object? l) => [for (final i in l as List) items[(i as num).toInt()]];
    final info = '${d['info'] ?? ''}', fp = '${d['fp']}';
    if (d['partial'] != true) {
      final p = _index(items, fp, rawCats: cats('rawCats'), newest: newest, top: top)..info = info;
      return p;
    }
    final titles = <String, Map<String, List<Item>>>{'movie': {}, 'series': {}};
    for (final i in items) {
      if (i.kind != 'live') (titles[i.kind]![titleKey(i.title)] ??= []).add(i);
    }
    return Prepared(items, {for (final k in kKinds) k: [for (final i in items) if (i.kind == k) i]},
        {for (final i in items) i.url: i}, titles, fp,
        recent: {for (final e in (d['recent'] as Map).entries) '${e.key}': pick(e.value)},
        newest: newest, top: top,
        groups: {
          for (final e in (d['groups'] as Map).entries)
            '${e.key}': {for (final g in (e.value as Map).entries) '${g.key}': pick(g.value)},
        },
        cats: cats('cats'), rawCats: cats('rawCats'), topCountry: '${d['country'] ?? ''}',
        counts: {for (final e in (d['counts'] as Map).entries) '${e.key}': (e.value as num).toInt()}, partial: true)
      ..info = info;
  } on Object {
    return null; // fichier abîmé : la liste sera relue ou retéléchargée
  } finally {
    raf.closeSync();
  }
}

/// Liste brute enregistrée (nouveau format, sinon celui des versions 3.0.93 et antérieures).
(List<Item>, String)? readRaw(String base, {Secrets secrets = const []}) {
  final p = readLibrary('$base.raw', secrets: secrets);
  if (p != null) return (p.items, p.info);
  final old = File('$base.json');
  if (!old.existsSync()) return null;
  try {
    return readOldCache(old.path);
  } catch (_) {
    return null;
  }
}

void writeRaw(String base, List<Item> its, String info, String fp, {Secrets secrets = const []}) {
  writeLibrary('$base.raw', Prepared(its, const {}, const {}, const {}, fp)..info = info, secrets: secrets);
  // l'ancien fichier contenait les identifiants en clair dans chaque lien
  final old = File('$base.json');
  if (old.existsSync()) old.deleteSync();
}

/// Enregistre la bibliothèque préparée et sa vitrine.
void writePrepared(String base, Prepared p, LibOptions o, Set<String> keep, {Secrets secrets = const []}) {
  final suffix = o.kids ? '-k' : '';
  writeLibrary('$base$suffix.lib', p, key: o.key, secrets: secrets);
  writeLibrary('$base$suffix.top', showcase(p, o, keep), key: o.key, secrets: secrets);
}

/// Fichiers de cache d'une source.
List<File> cacheFiles(String base) =>
    [for (final x in const ['.json', '.raw', '.lib', '.top', '-k.lib', '-k.top']) File('$base$x')];

/// Cache des versions 3.0.93 et antérieures (JSON).
(List<Item>, String) readOldCache(String path) {
  final raf = File(path).openSync();
  try {
    final first = raf.readSync(16);
    raf.setPositionSync(0);
    // le plus ancien : un seul bloc JSON
    if (!String.fromCharCodes(first).startsWith('{"v":2')) {
      final d = jsonDecode(decodeBody(raf.readSync(raf.lengthSync())));
      final list = (d is Map ? d['items'] : d) as List? ?? const [];
      final its = list.whereType<Map>().map((e) => Item.fromJson(Map<String, dynamic>.from(e))).toList();
      return (its, d is Map ? '${d['info'] ?? ''}' : '');
    }
    // puis : une ligne d'en-tête puis une fiche par ligne, lue par petits morceaux (peu de mémoire)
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
