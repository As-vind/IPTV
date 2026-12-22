// Serveur Jellyfin (médiathèque locale) : films, séries et épisodes, lus directement depuis le serveur.
import 'dart:convert';
import 'dart:math';

import 'models.dart';
import 'net.dart';

class JellyfinError implements Exception {
  final String message;
  JellyfinError(this.message);
  @override
  String toString() => message;
}

class JellyfinClient {
  final String base;
  final String user;
  final String pwd;
  String token;
  String uid;
  final String deviceId;
  final String sourceId; // la source dans l'application : chaque titre sait de quel serveur il vient

  JellyfinClient(this.base, this.user, this.pwd, {this.token = '', this.uid = '', required this.deviceId, this.sourceId = ''});

  /// Construit le client depuis une source enregistrée ({server, user, password, token?, uid?, device?}).
  factory JellyfinClient.of(Map<String, dynamic> src) {
    var srv = '${src['server'] ?? ''}'.trim();
    if (!srv.contains('://')) srv = 'http://$srv';
    srv = srv.replaceAll(RegExp(r'/+$'), '').replaceAll(RegExp(r'/web(/index\.html)?.*$'), '');
    var dev = '${src['device'] ?? ''}';
    if (dev.isEmpty) {
      dev = List.generate(16, (_) => Random().nextInt(16).toRadixString(16)).join();
      src['device'] = dev;
    }
    return JellyfinClient(srv, '${src['user'] ?? ''}', '${src['password'] ?? ''}',
        token: '${src['token'] ?? ''}', uid: '${src['uid'] ?? ''}', deviceId: dev, sourceId: '${src['id'] ?? ''}');
  }

  String get _authHeader =>
      'MediaBrowser Client="Asvind IPTV", Device="IPTV Player", DeviceId="$deviceId", Version="3.0"'
      '${token.isNotEmpty ? ', Token="$token"' : ''}';

  Map<String, String> get _h => {'X-Emby-Authorization': _authHeader, if (token.isNotEmpty) 'X-Emby-Token': token};

  Future<void> login() async {
    try {
      final r = await postJson('$base/Users/AuthenticateByName', {'Username': user, 'Pw': pwd}, headers: _h);
      token = '${r['AccessToken'] ?? ''}';
      uid = '${(r['User'] as Map?)?['Id'] ?? ''}';
      if (token.isEmpty || uid.isEmpty) throw JellyfinError('Réponse de connexion Jellyfin inattendue.');
    } on HttpStatusError catch (e) {
      if (e.code == 401 || e.code == 400) throw JellyfinError('Jellyfin : identifiant ou mot de passe refusé.');
      throw JellyfinError('Jellyfin : le serveur a répondu ${e.code}.');
    }
  }

  Future<dynamic> _get(String path, [Map<String, String> q = const {}, Duration timeout = const Duration(seconds: 120)]) async {
    if (token.isEmpty) await login();
    final url = '$base$path${q.isEmpty ? '' : '?${Uri(queryParameters: q).query}'}';
    try {
      return await getJson(url, headers: _h, timeout: timeout);
    } on HttpStatusError catch (e) {
      if (e.code != 401) rethrow;
      token = '';
      await login(); // jeton expiré : on se reconnecte une fois
      return getJson(url, headers: _h, timeout: timeout);
    }
  }

  /// Lecture directe du fichier (aucune conversion côté serveur).
  String streamUrl(String id) => '$base/Videos/$id/stream?static=true&api_key=$token';

  String image(String id, {String type = 'Primary', int w = 500, String tag = ''}) =>
      '$base/Items/$id/Images/$type?maxWidth=$w&quality=90${tag.isNotEmpty ? '&tag=$tag' : ''}';

  List<Map<String, dynamic>> _items(dynamic r) =>
      ((r is Map ? r['Items'] : r) as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();

  static const _videoTypes = 'Movie,Series,Episode,Video,MusicVideo';
  static const _page = 500;

  /// Liste lue par pages : le serveur répond vite et la mémoire reste basse, même avec 50 000 épisodes.
  Future<void> _each(Map<String, String> q, void Function(Map<String, dynamic>) onItem) async {
    for (var start = 0;; start += _page) {
      final r = await _get('/Users/$uid/Items', {
        ...q, 'StartIndex': '$start', 'Limit': '$_page', 'EnableTotalRecordCount': 'false', 'SortBy': 'SortName',
      });
      final l = _items(r);
      l.forEach(onItem);
      if (l.length != _page) return; // dernière page (ou serveur qui ignore la pagination et envoie tout)
    }
  }

  /// Repère de la médiathèque : (nombre de titres, date de la dernière modification). Deux petites requêtes :
  /// s'il n'a pas bougé depuis la dernière fois, il est inutile de relire toute la médiathèque.
  Future<String> stamp() async {
    if (token.isEmpty || uid.isEmpty) await login();
    final r = await _get('/Users/$uid/Items', {
      'Recursive': 'true', 'IncludeItemTypes': _videoTypes, 'Limit': '1', 'SortBy': 'DateLastSaved,DateCreated',
      'SortOrder': 'Descending', 'Fields': 'DateLastSaved,DateCreated', 'EnableTotalRecordCount': 'true',
    });
    if (r is! Map || r['TotalRecordCount'] == null) return '';
    final last = _items(r).firstOrNull;
    return '${r['TotalRecordCount']}|${last?['Id'] ?? ''}|${last?['DateLastSaved'] ?? last?['DateCreated'] ?? ''}|${last?['Etag'] ?? ''}';
  }

  /// Toute la médiathèque. Renvoie (éléments, info du compte).
  Future<(List<Item>, String)> loadAll() async {
    if (token.isEmpty || uid.isEmpty) await login();
    final views = _items(await _get('/Users/$uid/Views'));
    final out = <Item>[];
    final seen = <String>{}; // un film rangé dans deux bibliothèques n'apparaît qu'une fois
    var nMovies = 0, nSeries = 0, nEps = 0;
    const fields = 'Genres,DateCreated,ProductionYear,CommunityRating,ProviderIds';
    Item make(Map<String, dynamic> m, String lib, String kind) {
      final id = '${m['Id']}';
      final year = m['ProductionYear'] != null ? ' (${m['ProductionYear']})' : '';
      final genres = [for (final g in (m['Genres'] as List?) ?? const []) if ('$g'.trim().isNotEmpty) '$g'.trim()];
      final ids = (m['ProviderIds'] as Map?) ?? const {};
      final movie = kind == 'movie';
      return Item.make('${m['Name']}$year', movie ? streamUrl(id) : 'jellyfin-series:$id',
          logo: (m['ImageTags'] as Map?)?['Primary'] == null ? '' : image(id, tag: '${(m['ImageTags'] as Map)['Primary']}'),
          group: genres.isNotEmpty ? genres.first : lib, kind: kind,
          streamId: movie ? 'jf:$id' : '', seriesId: movie ? '' : 'jf:$id', tvgId: sourceId,
          rating: '${m['CommunityRating'] ?? ''}', added: _added(m))
        ..genres = genres.length > 1 ? genres.toSet().join('|') : ''
        ..ids = [
          for (final k in const ['Tmdb', 'Imdb']) if ('${ids[k] ?? ''}'.isNotEmpty) '${k.toLowerCase()}:${ids[k]}',
        ].join(' ');
    }

    for (final v in views) {
      final ct = '${v['CollectionType'] ?? ''}';
      final lib = '${v['Name'] ?? 'Jellyfin'}';
      final vid = '${v['Id']}';
      final mixed = ct.isEmpty || ct == 'mixed'; // bibliothèque « contenu mixte » : films et séries ensemble
      if (mixed || ct == 'movies' || ct == 'homevideos' || ct == 'musicvideos') {
        await _each({
          'ParentId': vid, 'Recursive': 'true', 'IncludeItemTypes': ct == 'movies' || mixed ? 'Movie' : 'Movie,Video,MusicVideo',
          'Fields': fields, 'EnableImageTypes': 'Primary', 'ImageTypeLimit': '1',
        }, (m) {
          if (!seen.add('${m['Id']}')) return;
          out.add(make(m, lib, 'movie'));
          nMovies++;
        });
      }
      if (mixed || ct == 'tvshows') {
        final eps = <String, Map<String, List<Ep>>>{};
        await _each({
          'ParentId': vid, 'Recursive': 'true', 'IncludeItemTypes': 'Series',
          'Fields': fields, 'EnableImageTypes': 'Primary', 'ImageTypeLimit': '1',
        }, (m) {
          if (!seen.add('${m['Id']}')) return;
          out.add(make(m, lib, 'series')..episodes = eps['${m['Id']}'] = {});
          nSeries++;
        });
        if (eps.isEmpty) continue;
        await _each({
          'ParentId': vid, 'Recursive': 'true', 'IncludeItemTypes': 'Episode', 'IsMissing': 'false',
          'Fields': 'Overview', 'EnableImageTypes': 'Primary', 'ImageTypeLimit': '1',
        }, (e) {
          final s = eps['${e['SeriesId']}'];
          if (s == null) return;
          final id = '${e['Id']}';
          (s['${e['ParentIndexNumber'] ?? 1}'] ??= []).add(Ep(
              name: '${e['Name'] ?? ''}',
              number: (e['IndexNumber'] as num?)?.toInt() ?? 0,
              url: streamUrl(id),
              plot: '${e['Overview'] ?? ''}',
              runtime: ((e['RunTimeTicks'] as num?)?.toInt() ?? 0) ~/ 600000000,
              still: (e['ImageTags'] as Map?)?['Primary'] != null ? image(id, w: 400, tag: '${(e['ImageTags'] as Map)['Primary']}') : ''));
          nEps++;
        });
        for (final s in eps.values) {
          for (final l in s.values) {
            l.sort((a, b) => a.number.compareTo(b.number));
          }
        }
      }
    }
    final info = jsonEncode({'type': 'jellyfin', 'server': base, 'movies': nMovies, 'series': nSeries, 'episodes': nEps});
    return (out, info);
  }

  /// Fiche complète d'un titre : résumé, genres, acteurs avec leur photo, réalisation, images de fond.
  Future<Map<String, dynamic>> details(String id) async {
    final d = await _get('/Users/$uid/Items/$id', const {}, const Duration(seconds: 15));
    if (d is! Map) return {};
    final tags = (d['ImageTags'] as Map?) ?? const {};
    final back = (d['BackdropImageTags'] as List?) ?? const [];
    final people = _items(d['People']);
    return {
      'title': '${d['Name'] ?? ''}',
      'original_title': '${d['OriginalTitle'] ?? ''}',
      'overview': '${d['Overview'] ?? ''}'.trim(),
      'tagline': '${((d['Taglines'] as List?) ?? const []).firstOrNull ?? ''}',
      'genres': [for (final g in (d['Genres'] as List?) ?? const []) '$g'],
      'year': '${d['ProductionYear'] ?? ''}',
      'rating': d['CommunityRating'] is num ? ((d['CommunityRating'] as num) * 10).round() / 10 : '',
      'runtime': ((d['RunTimeTicks'] as num?)?.toInt() ?? 0) ~/ 600000000,
      'age': '${d['OfficialRating'] ?? ''}'.replaceFirst('FR-', ''),
      if (back.isNotEmpty) 'backdrop': image(id, type: 'Backdrop/0', w: 1280, tag: '${back.first}'),
      if (tags['Primary'] != null) 'poster': image(id, tag: '${tags['Primary']}'),
      if (tags['Logo'] != null) 'title_logo': image(id, type: 'Logo', w: 780, tag: '${tags['Logo']}'),
      'director': [for (final p in people) if (p['Type'] == 'Director') '${p['Name']}'].take(3).join(', '),
      'cast': [
        for (final p in people.where((p) => p['Type'] == 'Actor' || p['Type'] == 'GuestStar').take(24))
          <String, dynamic>{
            'name': '${p['Name'] ?? ''}', 'role': '${p['Role'] ?? ''}',
            'photo': '${p['PrimaryImageTag'] ?? ''}'.isEmpty ? '' : image('${p['Id']}', w: 240, tag: '${p['PrimaryImageTag']}'),
          },
      ],
      'trailer': '${_items(d['RemoteTrailers']).firstOrNull?['Url'] ?? ''}',
      'tmdb_id': int.tryParse('${(d['ProviderIds'] as Map?)?['Tmdb'] ?? ''}'),
    };
  }

  // ------------------------------------------------------------ favoris et reprise, partagés avec les autres appareils
  /// Favoris du compte (identifiants), et titres commencés.
  Future<(Set<String>, List<JellyfinResume>)> userData() async {
    if (token.isEmpty || uid.isEmpty) await login();
    final fav = _items(await _get('/Users/$uid/Items', {
      'Recursive': 'true', 'Filters': 'IsFavorite', 'IncludeItemTypes': 'Movie,Series', 'Limit': '1000',
    }, const Duration(seconds: 20)));
    final res = _items(await _get('/Users/$uid/Items/Resume', {
      'Recursive': 'true', 'MediaTypes': 'Video', 'IncludeItemTypes': 'Movie,Episode', 'Limit': '60',
    }, const Duration(seconds: 20)));
    return ({for (final f in fav) '${f['Id']}'}, [
      for (final r in res)
        if (r['UserData'] case final Map u)
          JellyfinResume(
            id: '${r['Id']}', seriesId: '${r['SeriesId'] ?? ''}',
            position: ((u['PlaybackPositionTicks'] as num?)?.toInt() ?? 0) ~/ 10000,
            length: ((r['RunTimeTicks'] as num?)?.toInt() ?? 0) ~/ 10000,
            at: DateTime.tryParse('${u['LastPlayedDate'] ?? ''}')?.millisecondsSinceEpoch ?? 0,
          ),
    ]);
  }

  Future<void> setFavorite(String id, bool on) => sendRequest(on ? 'POST' : 'DELETE', '$base/Users/$uid/FavoriteItems/$id', headers: _h);

  /// Position de lecture envoyée au serveur ([event] : '' au début, 'Progress' pendant, 'Stopped' à la fin).
  Future<void> report(String id, int positionMs, String event, {bool paused = false}) => sendRequest(
      'POST', '$base/Sessions/Playing${event.isEmpty ? '' : '/$event'}', headers: _h,
      body: {'ItemId': id, 'MediaSourceId': id, 'PositionTicks': positionMs * 10000, 'IsPaused': paused, 'CanSeek': true, 'PlayMethod': 'DirectPlay'});

  static String _added(Map<String, dynamic> m) {
    final d = DateTime.tryParse('${m['DateCreated'] ?? ''}');
    return d == null ? '' : '${d.millisecondsSinceEpoch ~/ 1000}';
  }
}

/// Titre commencé sur le serveur (durées en millisecondes).
class JellyfinResume {
  final String id, seriesId;
  final int position, length, at;
  const JellyfinResume({required this.id, this.seriesId = '', required this.position, required this.length, required this.at});
}

/// Identifiant Jellyfin contenu dans un lien de lecture, ou vide.
String jellyfinIdOf(String url) => RegExp(r'/Videos/([^/]+)/stream\?').firstMatch(url)?.group(1) ?? '';

/// Jellyfin : lien de lecture directe du fichier (`/Videos/<id>/stream?static=true&api_key=…`).
bool jellyfinIsDirect(String u) => u.contains('/Videos/') && u.contains('static=true') && u.contains('api_key=');

/// Repli Jellyfin quand l'appareil ne sait pas lire le fichier tel quel : le serveur le convertit à la volée (HLS H.264/AAC).
/// [keepVideo] : seul le son pose problème → l'image est gardée telle quelle (4K / HDR intacts), seul le son est converti.
String jellyfinTranscodeUrl(String u, {bool keepVideo = false}) {
  final m = RegExp(r'/Videos/([^/]+)/stream\?').firstMatch(u);
  final key = RegExp(r'api_key=([^&]+)').firstMatch(u)?.group(1) ?? '';
  if (m == null) return u;
  final id = m.group(1)!;
  return '${u.substring(0, m.start)}/Videos/$id/master.m3u8?MediaSourceId=$id&api_key=$key'
      '${keepVideo ? '&VideoCodec=hevc,h264,av1,vp9&AllowVideoStreamCopy=true&VideoBitrate=200000000' : '&VideoCodec=h264&VideoBitrate=20000000'}'
      '&AudioCodec=aac,ac3,eac3,mp3&AudioBitrate=640000'
      '&TranscodingMaxAudioChannels=6&SegmentContainer=ts&BreakOnNonKeyFrames=true&DeviceId=asvind-tv';
}
