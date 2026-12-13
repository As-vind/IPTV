// Tests de la revue de décembre : sécurité (identifiants masqués, liens), optimisations sans changement de résultat.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/core/countries.dart';
import 'package:iptv_player/core/m3u.dart';
import 'package:iptv_player/core/meta.dart';
import 'package:iptv_player/core/models.dart';
import 'package:iptv_player/core/net.dart';
import 'package:iptv_player/core/store.dart';
import 'package:iptv_player/core/text.dart';

void main() {
  group('identifiants masqués dans le journal', () {
    test('paramètres Xtream', () {
      final r = redact('Erreur sur http://srv.tv:8080/player_api.php?username=moi&password=s3cr3t&action=get_vod_streams');
      expect(r, isNot(contains('s3cr3t')));
      expect(r, isNot(contains('=moi')));
      expect(r, contains('action=get_vod_streams'));
    });
    test('chemins de flux et jetons Jellyfin', () {
      expect(redact('http://srv:80/movie/moi/s3cr3t/123.mkv'), 'http://srv:80/movie/***/***/123.mkv');
      expect(redact('http://srv:80/live/u/p/9.ts'), 'http://srv:80/live/***/***/9.ts');
      expect(redact('X-Emby-Token: abcdef123'), 'X-Emby-Token: ***');
      expect(redact('/Videos/1/stream?static=true&api_key=abcdef'), '/Videos/1/stream?static=true&api_key=***');
    });
    test('texte ordinaire intact', () {
      const t = 'Liste « as » ouverte depuis le cache en 1.2 s (60 000 films)';
      expect(redact(t), t);
    });
    test("l'erreur HTTP ne contient plus l'adresse", () {
      final e = HttpStatusError(403, 'http://h/player_api.php?username=u&password=p');
      expect('$e', isNot(contains('password')));
      expect(e.code, 403);
    });
  });

  group('bande-annonce', () {
    test('YouTube accepté', () {
      expect(trailerUrl('dQw4w9WgXcQ'), 'https://www.youtube.com/watch?v=dQw4w9WgXcQ');
      expect(trailerUrl('http://www.youtube.com/watch?v=abc123xyz'), 'https://www.youtube.com/watch?v=abc123xyz');
      expect(trailerUrl('https://youtu.be/abc123xyz'), 'https://youtu.be/abc123xyz');
    });
    test('autres sites refusés', () {
      expect(trailerUrl('https://phishing.example/x'), '');
      expect(trailerUrl('javascript:alert(1)'), '');
      expect(trailerUrl(''), '');
    });
  });

  test('empreinte fnv identique à l\'ancienne (noms des jaquettes en cache)', () {
    String ref(String s) {
      var h = BigInt.parse('cbf29ce484222325', radix: 16);
      final prime = BigInt.parse('100000001b3', radix: 16);
      final mask = (BigInt.one << 64) - BigInt.one;
      for (final c in s.codeUnits) {
        h = ((h ^ BigInt.from(c)) * prime) & mask;
      }
      return h.toRadixString(16).padLeft(16, '0');
    }

    for (final t in ['', 'a', 'http://image.tmdb.org/t/p/w500/abc.jpg', 'Été ✓ 漢字', 'x' * 3000]) {
      expect(fnv(t), ref(t), reason: t.length > 40 ? t.substring(0, 40) : t);
    }
  });

  test('certificats : strict pour TMDB seulement', () {
    expect(allowBadCert('api.themoviedb.org'), false);
    expect(allowBadCert('image.tmdb.org'), false);
    expect(allowBadCert('mon-iptv.example'), true);
    expect(allowBadCert('192.168.1.20'), true);
  });

  group('optimisations : mêmes résultats', () {
    test('norm', () {
      expect(norm('Été À Noël'), 'ete a noel');
      expect(norm('ABC def 123'), 'abc def 123');
      expect(norm('Œuvre Straße'), 'oeuvre strasse');
      expect(norm(null), '');
      expect(titleKey('Le Seigneur des Anneaux : 2'), 'leseigneurdesanneaux2');
    });
    test('nom M3U (virgules dans les attributs, attributs après le nom)', () {
      final its = parseM3u('#EXTM3U\n'
          '#EXTINF:-1 tvg-name="A, B" group-title="G, H",Mon Film, le retour\nhttp://x/movie/u/p/1.mkv\n'
          '#EXTINF:-1,Sans attributs\nhttp://x/live/1.ts\n'
          '#EXTINF:-1 tvg-id="x",Nom avant tvg-logo="http://l.png"\nhttp://x/live/2.ts\n'
          '#EXTINF:-1 tvg-name="Repli"\nhttp://x/live/3.ts\n');
      expect(its.map((i) => i.name).toList(), ['Mon Film, le retour', 'Sans attributs', 'Nom avant', 'Repli']);
      expect(its.first.group, 'G, H');
    });
    test('épisodes M3U toujours regroupés', () {
      final its = parseM3u('#EXTM3U\n'
          '#EXTINF:-1 group-title="S",Ma Série S01 E02\nhttp://x/series/u/p/2.mkv\n'
          '#EXTINF:-1 group-title="S",Ma Série S01E01\nhttp://x/series/u/p/1.mkv\n'
          '#EXTINF:-1 group-title="F",Seven (1995)\nhttp://x/movie/u/p/7.mkv\n');
      final s = its.firstWhere((i) => i.kind == 'series');
      expect(s.episodes!['1']!.map((e) => e.number).toList(), [1, 2]);
      expect(its.where((i) => i.kind == 'movie').single.name, 'Seven (1995)');
    });
    test('préparation : sous-titre, profil enfant', () {
      final raw = [
        Item.make('FR - Inception (2010) [4K]', 'http://x/movie/1.mkv', group: 'VOD| ACTION', kind: 'movie'),
        Item.make('Film X', 'http://x/movie/2.mkv', group: 'Adultes', kind: 'movie'),
        Item.make('Erotic tale', 'http://x/movie/3.mkv', group: 'Cinéma', kind: 'movie'),
        Item.make('Sans année', 'http://x/movie/4.mkv', group: 'Cinéma', kind: 'movie'),
      ];
      final p = prepareLibrary((raw, false, <String>{}, false));
      expect(p.items.first.title, 'Inception');
      expect(p.items.first.sub, '2010 · Action');
      expect(p.items.last.sub, 'Cinéma');
      final k = prepareLibrary((raw, true, <String>{}, false));
      expect(k.items.map((i) => i.name), ['FR - Inception (2010) [4K]', 'Sans année']);
    });
    test('pays', () {
      expect(detectCountry(tvgCountry: 'fr;be'), 'FR');
      expect(detectCountry(group: 'FR| Généralistes'), 'FR');
      expect(detectCountry(), 'ZZ');
    });
  });

  test('cache : écriture puis lecture identiques', () async {
    final dir = await Directory.systemTemp.createTemp('c');
    final its = [
      Item.make('Ünï (2020)', 'http://x/movie/1.mkv', group: 'G', kind: 'movie', rating: '7.5', added: '1700000000'),
      Item.make('Chaîne', 'http://x/live/1.ts', group: 'L', tvgId: 'c.fr', opts: ['http-referrer=x']),
    ];
    saveCacheFile('${dir.path}/c.json', 'infos', its);
    final (back, info) = loadCacheFile('${dir.path}/c.json');
    expect(info, 'infos');
    expect(back.map((i) => i.toJson()).toList(), its.map((i) => i.toJson()).toList());
    await dir.delete(recursive: true);
  });
}
