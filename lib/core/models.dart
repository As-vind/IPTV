// Modèles de données : éléments (chaîne, film, série) et épisodes.
import 'dart:convert';

import 'countries.dart';
import 'text.dart';

class Ep {
  String name;
  int number;
  String url;
  List<String> opts;
  String plot;
  int runtime;
  String still;
  String rating;
  String airDate;

  Ep({
    required this.name,
    required this.number,
    required this.url,
    this.opts = const [],
    this.plot = '',
    this.runtime = 0,
    this.still = '',
    this.rating = '',
    this.airDate = '',
  });

  Map<String, dynamic> toJson() => {
        'name': name, 'num': number, 'url': url, 'opts': opts, 'plot': plot,
        'runtime': runtime, 'still': still, 'rating': rating, 'air_date': airDate,
      };

  factory Ep.fromJson(Map<String, dynamic> j) => Ep(
        name: '${j['name'] ?? ''}',
        number: (j['num'] as num?)?.toInt() ?? 0,
        url: '${j['url'] ?? ''}',
        opts: ((j['opts'] as List?) ?? const []).map((e) => '$e').toList(),
        plot: '${j['plot'] ?? ''}',
        runtime: (j['runtime'] as num?)?.toInt() ?? 0,
        still: '${j['still'] ?? ''}',
        rating: '${j['rating'] ?? ''}',
        airDate: '${j['air_date'] ?? ''}',
      );
}

/// Un des flux d'une chaîne regroupée (SD, HD, FHD, 4K, secours).
class Variant {
  final String url;
  final String name;
  final int q; // 4 = 4K, 3 = FHD, 2 = HD, 1 = SD, 0 = inconnue
  final String group;
  final List<String> opts;
  const Variant({required this.url, required this.name, required this.q, this.group = '', this.opts = const []});

  List<Object> toJson() => [url, name, q, group, if (opts.isNotEmpty) opts];
  factory Variant.fromJson(List<dynamic> j) => Variant(
      url: '${j[0]}', name: '${j[1]}', q: (j[2] as num).toInt(), group: '${j[3]}',
      opts: j.length > 4 ? [for (final o in j[4] as List) '$o'] : const []);
}

class Item {
  String name;
  String url;
  String logo;
  String group;
  String kind; // live | movie | series
  String country;
  String streamId;
  String seriesId;
  String rating;
  String added;
  String tvgId;
  List<String> opts;

  /// Genres donnés par la source (Jellyfin), séparés par « | » ; vide pour l'IPTV (la catégorie en tient lieu).
  String genres;

  /// Identifiants publics du titre (« tmdb:603 imdb:tt0133093 ») : même titre dans deux sources.
  String ids;

  /// Épisodes d'une série reconstituée depuis une liste M3U (ou Jellyfin). Lus du cache au premier accès :
  /// ouvrir une grosse liste ne décode pas des dizaines de milliers d'épisodes que personne ne regarde.
  Map<String, List<Ep>>? _episodes;
  String episodesJson = '';
  Map<String, List<Ep>>? get episodes {
    if (_episodes == null && episodesJson.isNotEmpty) {
      _episodes = epsFrom(jsonDecode(episodesJson));
      episodesJson = '';
    }
    return _episodes;
  }

  set episodes(Map<String, List<Ep>>? v) {
    _episodes = v;
    episodesJson = '';
  }

  // Champs calculés
  String title = '';
  String year = '';

  /// Texte de recherche (minuscules sans accents), calculé à la première recherche.
  String? _q;
  String get q => _q ??= norm('$name $title');
  set q(String v) => _q = v;
  String ratingStr = '';
  String sub = '';
  // Chaînes regroupées (non sauvegardé)
  List<Variant>? _variants;
  String variantsJson = '';
  int vq = -1; // qualité de l'unique flux d'une chaîne relue du cache (-1 = pas de flux noté)
  List<Variant> get variants {
    final v = _variants;
    if (v != null) return v;
    if (variantsJson.isNotEmpty) {
      _variants = [for (final x in jsonDecode(variantsJson) as List) Variant.fromJson(x as List)];
      variantsJson = '';
    } else {
      _variants = vq < 0 ? [] : [Variant(url: url, name: name, q: vq, group: group, opts: opts)];
    }
    return _variants!;
  }

  set variants(List<Variant> v) {
    _variants = v;
    variantsJson = '';
  }

  String ckey = '';
  String qlabels = '';
  bool grouped = false;

  Item({
    required this.name,
    required this.url,
    this.logo = '',
    this.group = 'Sans catégorie',
    this.kind = 'live',
    String? country,
    this.streamId = '',
    this.seriesId = '',
    this.rating = '',
    this.added = '',
    this.tvgId = '',
    this.opts = const [],
    this.genres = '',
    this.ids = '',
    Map<String, List<Ep>>? episodes,
  })  : _episodes = episodes,
        country = country ?? detectCountry(group: group, name: name);

  static Item make(String name, String url,
      {String? logo, String? group, String kind = 'live', String? country, String streamId = '',
      String seriesId = '', String rating = '', String added = '', String tvgId = '', List<String> opts = const []}) {
    final g = (group ?? '').trim().isEmpty ? 'Sans catégorie' : group!.trim();
    final n = name.trim().isEmpty ? 'Sans nom' : name.trim();
    return Item(
      name: n, url: url, logo: (logo ?? '').trim(), group: g, kind: kind,
      country: country ?? detectCountry(group: g, name: n), streamId: streamId, seriesId: seriesId,
      rating: rating, added: added, tvgId: tvgId, opts: opts,
    );
  }

  int get addedInt => int.tryParse(added) ?? 0;

  Item copy() => Item(
        name: name, url: url, logo: logo, group: group, kind: kind, country: country, streamId: streamId,
        seriesId: seriesId, rating: rating, added: added, tvgId: tvgId, opts: opts, genres: genres, ids: ids, episodes: _episodes,
      )..episodesJson = episodesJson;

  Map<String, dynamic> toJson() => {
        'name': name, 'url': url, 'logo': logo, 'group': group, 'kind': kind, 'country': country,
        if (streamId.isNotEmpty) 'stream_id': streamId,
        if (seriesId.isNotEmpty) 'series_id': seriesId,
        if (rating.isNotEmpty) 'rating': rating,
        if (added.isNotEmpty) 'added': added,
        if (tvgId.isNotEmpty) 'tvg_id': tvgId,
        if (opts.isNotEmpty) 'opts': opts,
        if (genres.isNotEmpty) 'genres': genres,
        if (ids.isNotEmpty) 'ids': ids,
        if (episodes != null)
          'episodes': episodes!.map((k, v) => MapEntry(k, v.map((e) => e.toJson()).toList())),
      };

  factory Item.fromJson(Map<String, dynamic> j) {
    final e = j['episodes'];
    final eps = e is Map ? epsFrom(e) : null;
    return Item(
      name: '${j['name'] ?? ''}',
      url: '${j['url'] ?? ''}',
      logo: '${j['logo'] ?? ''}',
      group: '${j['group'] ?? 'Sans catégorie'}',
      kind: '${j['kind'] ?? 'live'}',
      country: j['country'] == null ? null : '${j['country']}',
      streamId: '${j['stream_id'] ?? ''}',
      seriesId: '${j['series_id'] ?? ''}',
      rating: '${j['rating'] ?? ''}',
      added: '${j['added'] ?? ''}',
      tvgId: '${j['tvg_id'] ?? ''}',
      opts: ((j['opts'] as List?) ?? const []).map((x) => '$x').toList(),
      genres: '${j['genres'] ?? ''}',
      ids: '${j['ids'] ?? ''}',
      episodes: eps,
    );
  }

  /// Catégories où le titre est rangé : celle du fournisseur, ou tous les genres donnés par Jellyfin.
  List<String> get groups => genres.isEmpty ? [group] : genres.split('|');

  static Map<String, List<Ep>> epsFrom(dynamic e) => (e as Map).map((k, v) => MapEntry(
      '$k', [for (final x in (v as List?) ?? const []) Ep.fromJson(Map<String, dynamic>.from(x as Map))]));

  /// Épisodes en texte, sans les décoder s'ils viennent du cache.
  String get episodesText => episodesJson.isNotEmpty
      ? episodesJson
      : _episodes == null
          ? ''
          : jsonEncode(_episodes!.map((k, v) => MapEntry(k, [for (final x in v) x.toJson()])));

  /// Flux d'une chaîne regroupée en texte ; vide si un seul flux ([vq] suffit alors).
  String get variantsText =>
      variantsJson.isNotEmpty || (_variants?.length ?? 0) < 2 ? variantsJson : jsonEncode(_variants);

  /// Qualité de l'unique flux (-1 = plusieurs flux, ou aucun).
  int get singleQuality => _variants == null ? vq : (_variants!.length == 1 ? _variants!.first.q : -1);
}

/// Élément à lire dans le lecteur (chaîne, film ou épisode).
class PlayItem {
  final String name;
  final String url;
  final String kind; // live | movie | episode
  final String logo;
  final String group;
  final String streamId;
  final List<String> opts;
  final Map<String, dynamic>? series; // {url, name, logo, season, num, ep_name}
  final List<Variant> variants; // chaînes regroupées : tous les flux
  final String ckey;
  final String tvgId;

  const PlayItem({
    required this.name,
    required this.url,
    required this.kind,
    this.logo = '',
    this.group = '',
    this.streamId = '',
    this.opts = const [],
    this.series,
    this.variants = const [],
    this.ckey = '',
    this.tvgId = '',
  });

  factory PlayItem.of(Item it) => PlayItem(
        name: it.kind == 'live' ? (it.title.isEmpty ? it.name : it.title) : it.name,
        url: it.url, kind: it.kind, logo: it.logo, group: it.group, streamId: it.streamId, opts: it.opts,
        variants: it.variants, ckey: it.ckey, tvgId: it.tvgId,
      );

  Map<String, dynamic> toJson() => {
        'name': name, 'url': url, 'kind': kind, 'logo': logo, 'group': group,
        'stream_id': streamId, 'opts': opts, if (series != null) 'series': series,
      };

  factory PlayItem.fromJson(Map<String, dynamic> j) => PlayItem(
        name: '${j['name'] ?? ''}',
        url: '${j['url'] ?? ''}',
        kind: '${j['kind'] ?? 'movie'}',
        logo: '${j['logo'] ?? ''}',
        group: '${j['group'] ?? ''}',
        streamId: '${j['stream_id'] ?? ''}',
        opts: ((j['opts'] as List?) ?? const []).map((x) => '$x').toList(),
        series: j['series'] is Map ? Map<String, dynamic>.from(j['series'] as Map) : null,
      );
}
