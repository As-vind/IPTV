// Paramètres → Mises à jour : version installée, dernière version publiée sur GitHub, installation.
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/store.dart';
import '../core/updater.dart';
import 'scope.dart';
import 'theme.dart';
import 'web_link.dart';
import 'widgets.dart';

/// Lance l'installation de la dernière version (ou ouvre sa page GitHub quand l'appareil ne peut pas l'installer seul).
Future<void> installUpdate(AppState s, void Function(String) say) async {
  final r = await s.updater.install();
  if (r == null) return;
  if (r == 'page') {
    final page = s.updater.latest?.page ?? kReleasesPage;
    if (!await launchUrl(Uri.parse(page), mode: LaunchMode.externalApplication)) say('Nouvelle version à télécharger sur $page');
    return;
  }
  say(r);
}

class UpdateCard extends StatelessWidget {
  const UpdateCard({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return ListenableBuilder(
      listenable: s.updater,
      builder: (context, _) {
        final u = s.updater;
        final r = u.latest;
        final lines = <Widget>[
          Text('Version installée : $kAppFullVersion', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
        ];
        if (kStoreBuild) {
          lines.add(Text('Les mises à jour arrivent par le store de l’appareil.', style: TextStyle(color: kMuted)));
        } else if (u.checking) {
          lines.add(Text('Recherche sur GitHub…', style: TextStyle(color: kMuted)));
        } else if (u.error != null) {
          lines.add(Text(u.error!, style: const TextStyle(color: kRed)));
        } else if (r != null) {
          lines.add(Text(
              u.available ? 'Nouvelle version disponible : ${r.version}${r.trial ? ' (essai)' : ''}' : 'Vous avez la dernière version (${r.version}).',
              style: TextStyle(color: u.available ? kAccent : kMuted, fontWeight: u.available ? FontWeight.w800 : FontWeight.w500)));
        } else if (!updatesSupported) {
          lines.add(Text('Version compilée sur cet appareil : vérifiez la page GitHub.', style: TextStyle(color: kMuted)));
        }
        if (u.progress != null) {
          lines.add(Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(children: [
              Expanded(child: LinearProgressIndicator(value: u.progress)),
              const SizedBox(width: 10),
              Text('${(u.progress! * 100).round()} %'),
            ]),
          ));
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ...lines,
          const SizedBox(height: 10),
          Wrap(spacing: 10, runSpacing: 10, children: [
            if (!kStoreBuild)
              OutlinedButton.icon(
                onPressed: u.checking || u.progress != null ? null : () => u.check(),
                icon: const Icon(Icons.refresh),
                label: const Text('Rechercher une mise à jour'),
              ),
            if (!kStoreBuild && u.available)
              FilledButton.icon(
                onPressed: u.progress != null ? null : () => installUpdate(s, (m) => toast(context, m)),
                icon: const Icon(Icons.system_update_alt),
                label: Text('Installer la version ${r!.version}'),
              ),
            OutlinedButton.icon(
              onPressed: () => openWeb(context, r?.page ?? kReleasesPage, 'Page des versions'),
              icon: const Icon(Icons.open_in_new),
              label: const Text('Page des versions (GitHub)'),
            ),
            if (updatesSupported)
              OptChip(
                label: const Text("Proposer aussi les versions d'essai"),
                selected: u.trials,
                onSelected: (_) {
                  if (!u.checking && u.progress == null) u.setTrials(!u.trials);
                },
              ),
          ]),
          if (r != null && u.available && r.notes.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(r.notes.trim(), maxLines: 12, overflow: TextOverflow.ellipsis, style: TextStyle(color: kMuted, fontSize: 12.5, height: 1.4)),
            ),
        ]);
      },
    );
  }
}
