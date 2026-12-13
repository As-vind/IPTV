// Fiches films / séries depuis un serveur Xtream simulé (sans TMDB) et depuis une série reconstituée d'une liste M3U.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/core/meta.dart';
import 'package:iptv_player/core/models.dart';

void main() {
  late HttpServer srv;
  late Map<String, dynamic> src;

  setUp(() async {
    srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    src = {'type': 'xtream', 'server': 'http://127.0.0.1:${srv.port}', 'user': 'u', 'password': 'p'};
    srv.listen((r) async {
      final q = r.uri.queryParameters;
      Object body = {};
      if (q['action'] == 'get_vod_info') {
        body = {
          'info': {
            'plot': ' Un rêve dans un rêve. ',
            'genre': 'Action, Science-fiction / Thriller',
            'rating': '8.8',
            'duration': '02:28:00',
            'director': 'C. Nolan',
            'cast': 'Leonardo DiCaprio, Elliot Page',
            'backdrop_path': ['https://image.tmdb.org/t/p/w300/b.jpg'],
            'movie_image': 'http://i/p.jpg',
            'youtube_trailer': 'abc',
            'age': '12',
            'releasedate': '2010-07-16',
          }
        };
      } else if (q['action'] == 'get_series_info') {
        body = {
          'info': {
            'plot': 'Arsène.',
            'genre': ['Drame', ' '],
            'cover': 'http://i/c.jpg',
            'episode_run_time': '45',
            'releaseDate': '2021-01-08'
          },
          'seasons': [
            {'season_number': 1, 'name': 'Partie 1', 'cover': 'http://i/s1.jpg'}
          ],
          'episodes': {
            '1': [
              {
                'id': 'e2',
                'episode_num': '2',
                'title': 'Lupin S01 E02 Chapitre 2',
                'container_extension': 'mkv',
                'info': {'duration_secs': 2700}
              },
              {
                'id': 'e1',
                'episode_num': '1',
                'title': 'Lupin - S01E01',
                'info': {'plot': 'Le collier.', 'movie_image': 'http://i/e1.jpg'}
              },
              'ignoré',
            ],
          },
        };
      }
      r.response.headers.contentType = ContentType.json;
      r.response.write(jsonEncode(body));
      await r.response.close();
    });
  });

  tearDown(() => srv.close(force: true));

  test('film : fiche Xtream complète, durée, genres, année, bande-annonce', () async {
    final it = Item.make('FR - Inception [4K]', 'http://x/movie/1.mkv', kind: 'movie', streamId: '1', logo: 'http://i/logo.png');
    final m = await movieMeta(src, it, '', 'fr-FR');
    expect(m['title'], 'Inception');
    expect(m['overview'], 'Un rêve dans un rêve.');
    expect(m['genres'], ['Action', 'Science-fiction', 'Thriller']);
    expect(m['runtime'], 148);
    expect(m['year'], '2010');
    expect(m['trailer'], 'https://www.youtube.com/watch?v=abc');
    expect(m['backdrop'], 'https://image.tmdb.org/t/p/w1280/b.jpg');
    expect(m['poster'], 'http://i/p.jpg');
    expect((m['cast'] as List).map((c) => c['name']), ['Leonardo DiCaprio', 'Elliot Page']);
    expect(m.containsKey('_tmdb'), isFalse);
    // sans source Xtream : la fiche de base, tirée du nom
    final b = await movieMeta(null, Item.make('Dune (2021)', 'u', kind: 'movie', rating: '7'), '', 'fr-FR');
    expect(b['year'], '2021');
    expect(b['rating'], '7');
  });

  test('série : saisons et épisodes Xtream triés, noms nettoyés, liens construits', () async {
    final it = Item.make('Lupin', 'xtream-series:5', kind: 'series', seriesId: '5');
    final m = await seriesMeta(src, it, '', 'fr-FR');
    expect(m['genres'], ['Drame']);
    expect(m['runtime'], 45);
    expect(m['year'], '2021');
    final s = (m['seasons'] as List).single as Map;
    expect(s['name'], 'Partie 1');
    final eps = (s['episodes'] as List).cast<Map>();
    expect(eps.map((e) => e['num']), [1, 2]);
    expect(eps[0]['name'], 'Épisode 1');
    expect(eps[0]['plot'], 'Le collier.');
    expect(eps[1]['name'], 'Chapitre 2');
    expect(eps[1]['runtime'], 45);
    expect(eps[1]['url'], endsWith('/series/u/p/e2.mkv'));
    expect(eps[0]['url'], endsWith('/series/u/p/e1.mp4'));
  });

  test('série reconstituée depuis une liste M3U', () async {
    final it = Item.make('Lupin', 'm3u-series:1', kind: 'series')
      ..episodes = {
        '2': [Ep(name: 'A', number: 1, url: 'u2')],
        '1': [Ep(name: 'B', number: 1, url: 'u1')],
      };
    final m = await seriesMeta(null, it, '', 'fr-FR');
    expect((m['seasons'] as List).map((s) => s['number']), [1, 2]);
  });
}
