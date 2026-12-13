// Images : affiches TMDB téléchargées à une taille adaptée à l'affichage.
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/core/imgcache.dart';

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
}
