// Mises à jour depuis GitHub : comparaison des versions et choix du fichier selon l'appareil.
import 'package:flutter_test/flutter_test.dart';
import 'package:iptv_player/core/updater.dart';

void main() {
  test('comparaison des versions', () {
    expect(compareVersions('3.0.90', '3.0.88'), greaterThan(0));
    expect(compareVersions('3.0.88', '3.0.88'), 0);
    expect(compareVersions('3.0.9', '3.0.10'), lessThan(0), reason: 'chiffre par chiffre, pas en texte');
    expect(compareVersions('3.1', '3.0.99'), greaterThan(0));
    expect(compareVersions('4.0.00', '3.0.100'), greaterThan(0));
    expect(compareVersions('4.0.01', '4.0.00'), greaterThan(0));
    expect(compareVersions('4.0.00', '4.0.00'), 0);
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

  test('versions d’essai : la plus récente installable ici, sans les brouillons', () {
    Map<String, dynamic> v(String n, {bool trial = false, bool draft = false, String file = 'a.apk'}) => {
          'tag_name': 'v$n', 'prerelease': trial, 'draft': draft,
          'assets': [{'name': file, 'browser_download_url': 'https://x/$file'}],
        };
    final all = [v('3.0.93'), v('3.0.100', trial: true), v('3.0.99'), v('3.0.101', trial: true, file: 'a-Mac.zip'), v('3.0.102', draft: true)];
    final r = Release.newest(all, 'android')!;
    expect(r.version, '3.0.100');
    expect(r.trial, true);
    expect(Release.newest(all, 'windows'), isNull);
  });
}
