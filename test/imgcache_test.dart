// Images : affiches TMDB téléchargées à une taille adaptée à l'affichage.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/core/channels.dart';
import 'package:iptv_player/core/imgcache.dart';
import 'package:iptv_player/core/text.dart';

void main() {
  test('affiche TMDB affichée en petit : w500 au lieu de l’originale', () {
    const orig = 'https://image.tmdb.org/t/p/original/abc.jpg';
    expect(fitTmdb(orig, 300), 'https://image.tmdb.org/t/p/w500/abc.jpg');
    expect(fitTmdb('https://image.tmdb.org/t/p/w600_and_h900_bestv2/abc.jpg', 500), 'https://image.tmdb.org/t/p/w500/abc.jpg');
    // déjà légère, ou affichée en grand : inchangée
    expect(fitTmdb('https://image.tmdb.org/t/p/w342/abc.jpg', 300), 'https://image.tmdb.org/t/p/w342/abc.jpg');
    expect(fitTmdb(orig, 1280), orig);
    // autre serveur : inchangée
    expect(fitTmdb('http://srv/images/original/abc.jpg', 300), 'http://srv/images/original/abc.jpg');
  });

  group('cache partagé', () {
    // PNG 1 × 1
    final png = base64.decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');
    late Directory dir;
    late HttpServer srv;
    late String base;
    final asked = <String>[];
    var hold = Completer<void>()..complete();

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      HttpOverrides.global = null;
      dir = await Directory.systemTemp.createTemp('img');
      DiskImage.dir = dir.path;
      DiskImage.retryAll();
      asked.clear();
      srv = await HttpServer.bind('127.0.0.1', 0);
      base = 'http://127.0.0.1:${srv.port}';
      srv.listen((r) async {
        final p = r.uri.path;
        asked.add(p);
        await hold.future;
        if (p.startsWith('/404')) r.response.statusCode = 404;
        if (p.startsWith('/500')) r.response.statusCode = 500;
        if (r.headers.value('if-modified-since') != null) {
          r.response.statusCode = 304;
        } else if (p.startsWith('/html')) {
          r.response.write('<html>erreur</html>' * 5);
        } else if (r.response.statusCode == 200) {
          r.response.add(png);
        }
        await r.response.close();
      });
    });
    tearDown(() async {
      if (!hold.isCompleted) hold.complete();
      await srv.close(force: true);
      await dir.delete(recursive: true);
    });
    File file(String u) => File('${dir.path}/${fnv(u)}.img');
    Future<void> pause([int ms = 60]) => Future<void>.delayed(Duration(milliseconds: ms));

    test('une image n’est téléchargée qu’une fois, même demandée partout', () async {
      final u = '$base/a.png';
      await Future.wait([for (var i = 0; i < 5; i++) DiskImage.bytes(u)]);
      await pause();
      await DiskImage.bytes(u);
      expect(asked, ['/a.png']);
      expect(file(u).readAsBytesSync(), png);
      expect(dir.listSync().where((f) => f.path.endsWith('.tmp')), isEmpty);
    });

    test('image abîmée dans le cache : retéléchargée', () async {
      final u = '$base/b.png';
      file(u).writeAsBytesSync([...png.sublist(0, 30), 1, 2, 3, 4]); // en-tête correct, contenu coupé
      final img = await _decode(DiskImage(u));
      expect(img.width, 1);
      expect(asked, ['/b.png']);
    });

    test('image absente, ou page web à la place : pas redemandée', () async {
      for (final u in ['$base/404.png', '$base/html.png']) {
        await expectLater(DiskImage.bytes(u), throwsA(isA<NoImage>()));
        expect(DiskImage.isMissing(u), isTrue);
        await expectLater(DiskImage.bytes(u), throwsA(isA<NoImage>()));
      }
      expect(asked, hasLength(2));
      DiskImage.retryAll(); // « Actualiser » : on redemande
      await expectLater(DiskImage.bytes('$base/404.png'), throwsA(isA<NoImage>()));
      expect(asked, hasLength(3));
    });

    test('serveur en panne : les images des autres serveurs passent quand même', () async {
      for (var i = 0; i < 4; i++) {
        await expectLater(DiskImage.bytes('$base/500-$i.png'), throwsA(isA<HttpException>()));
      }
      await expectLater(DiskImage.bytes('$base/500-9.png'), throwsA(isA<HostDown>()));
      expect(asked, hasLength(4)); // plus aucune demande inutile
      final ok = 'http://localhost:${srv.port}/c.png'; // autre nom de serveur
      expect(await DiskImage.bytes(ok), png);
    });

    test('la dernière image affichée passe devant celles qui attendent et devant le préchargement', () async {
      hold = Completer<void>();
      final all = <Future<Object?>>[];
      for (var i = 0; i < 6; i++) {
        all.add(DiskImage.bytes('$base/p$i.png'));
      }
      await pause();
      expect(asked, hasLength(6)); // toutes les places de ce serveur sont prises
      final pre = DiskImage.prefetch(['$base/plus-tard.png']);
      for (var i = 0; i < 3; i++) {
        all.add(DiskImage.bytes('$base/q$i.png'));
      }
      await pause();
      hold.complete();
      await Future.wait(all);
      expect(await pre, 1);
      expect(asked[6], '/q2.png');
      expect(asked.last, '/plus-tard.png');
    });

    test('image ancienne : affichée tout de suite, revérifiée sans être retéléchargée', () async {
      final u = '$base/vieille.png';
      file(u).writeAsBytesSync(png);
      file(u).setLastModifiedSync(DateTime.now().subtract(const Duration(days: 30)));
      expect(await DiskImage.bytes(u), png);
      await pause(150);
      expect(asked, ['/vieille.png']);
      expect(DateTime.now().difference(file(u).lastModifiedSync()).inDays, 0);
    });

    test('nettoyage : une affiche regardée récemment reste, même téléchargée il y a longtemps', () async {
      final old = DateTime.now().subtract(const Duration(days: 90));
      for (final n in ['vue', 'oubliée']) {
        File('${dir.path}/$n.img')
          ..writeAsBytesSync(png)
          ..setLastModifiedSync(old)
          ..setLastAccessedSync(n == 'vue' ? DateTime.now() : old);
      }
      await cleanCache([dir], 500);
      expect(File('${dir.path}/vue.img').existsSync(), isTrue);
      expect(File('${dir.path}/oubliée.img').existsSync(), isFalse);
    });

    test('pendant une vidéo, le préchargement attend', () async {
      DiskImage.paused = true;
      final pre = DiskImage.prefetch(['$base/x.png']);
      await pause(200);
      expect(asked, isEmpty);
      DiskImage.paused = false;
      expect(await pre, 1);
    });
  });
}

Future<ui.Image> _decode(ImageProvider p) {
  final c = Completer<ui.Image>();
  p.resolve(ImageConfiguration.empty).addListener(ImageStreamListener((i, _) => c.complete(i.image), onError: c.completeError));
  return c.future;
}
