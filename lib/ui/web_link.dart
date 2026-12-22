// Pages web : ouvertes dans le navigateur, ou montrées en code QR quand l'appareil n'en a pas (TV, boîtier).
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'advanced.dart' show QrView;
import 'scope.dart';
import 'theme.dart';

/// Une TV répond « Aucune application ne peut effectuer cette action » tout en annonçant que le lien est ouvert :
/// on ne peut pas s'y fier, le code QR est donc toujours proposé sur TV.
/// [app] : une application de la TV sait souvent l'ouvrir (YouTube pour les bandes-annonces), ce choix passe en premier.
Future<void> openWeb(BuildContext context, String url, String title, {bool app = false}) async {
  final tv = AppScope.read(context).sys.isTv;
  if (!tv) {
    try {
      if (await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // aucun navigateur : le code QR prend le relais
    }
    if (!context.mounted) return;
  }
  await showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text("Scannez ce code avec l'appareil photo de votre téléphone.", textAlign: TextAlign.center),
          const SizedBox(height: 14),
          QrView(url, size: 200),
          const SizedBox(height: 12),
          Text(url, textAlign: TextAlign.center, style: TextStyle(color: kMuted, fontSize: 13)),
        ]),
      ),
      actions: [
        if (tv)
          OutlinedButton(
            autofocus: app,
            onPressed: () => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication).catchError((_) => false),
            child: const Text('Ouvrir sur la TV'),
          ),
        FilledButton(autofocus: !app, onPressed: () => Navigator.of(c).pop(), child: const Text('Fermer')),
      ],
    ),
  );
}
