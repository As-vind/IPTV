// Mises à jour depuis GitHub : comparaison des versions et choix du fichier selon l'appareil.
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/core/updater.dart';

void main() {
  test('comparaison des versions', () {
    expect(compareVersions('3.0.90', '3.0.88'), greaterThan(0));
    expect(compareVersions('3.0.88', '3.0.88'), 0);
    expect(compareVersions('3.0.9', '3.0.10'), lessThan(0), reason: 'chiffre par chiffre, pas en texte');
    expect(compareVersions('3.1', '3.0.99'), greaterThan(0));
    expect(compareVersions('3.0.88', '3.0'), greaterThan(0));
  });

  test('version GitHub : fichier à installer selon l’appareil', () {
    final r = Release.fromJson({
      'tag_name': 'v3.0.90',
      'html_url': 'https://github.com/As-vind/IPTV/releases/tag/v3.0.90',
      'body': 'Notes',
      'assets': [
        for (final n in ['IPTV-Player-3.0.90.apk', 'IPTV-Player-3.0.90.ipa', 'IPTV-Player-3.0.90-Mac.zip',
          'IPTV-Player-3.0.90-Windows-Portable.zip', 'IPTV-Player-3.0.90-Windows-Setup.exe'])
          {'name': n, 'browser_download_url': 'https://github.com/dl/$n'},
      ],
    });
    expect(r.version, '3.0.90');
    expect(r.assetFor('android')?.key, 'IPTV-Player-3.0.90.apk');
    expect(r.assetFor('windows')?.key, 'IPTV-Player-3.0.90-Windows-Setup.exe');
    expect(r.assetFor('macos')?.key, 'IPTV-Player-3.0.90-Mac.zip');
    expect(r.assetFor('ios')?.key, 'IPTV-Player-3.0.90.ipa');
    expect(r.assetFor('linux'), isNull);
    expect(Release.fromJson({'tag_name': 'v3.0.91'}).assets, isEmpty);
  });
}
