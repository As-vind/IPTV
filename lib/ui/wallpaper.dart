// Fond d'écran affiché derrière toutes les pages, et sélecteur (Paramètres → Affichage).
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../core/desktop.dart';
import '../core/store.dart';
import '../core/wallpaper.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

/// Image du fond choisi, décodée à la taille de l'écran (pas plus : moins de mémoire, affichage immédiat).
ImageProvider? wallpaperImage(AppState s, double widthPx) {
  final w = s.wallpaper;
  if (w == 'none') return null;
  final px = widthPx.clamp(640, 2560).round();
  final base = w == 'custom' ? FileImage(File(s.customWallpaper)) as ImageProvider : AssetImage(wallpaperAsset(w));
  return ResizeImage(base, width: px, policy: ResizeImagePolicy.fit);
}

/// Couche du fond d'écran, sous le navigateur : chaque page la laisse voir à travers son voile.
class WallpaperLayer extends StatelessWidget {
  final AppState state;
  const WallpaperLayer({super.key, required this.state});
  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final img = wallpaperImage(state, mq.size.width * mq.devicePixelRatio);
    if (img == null) return const SizedBox.shrink();
    return RepaintBoundary(
      child: Image(image: img, fit: BoxFit.cover, gaplessPlayback: true, filterQuality: FilterQuality.medium,
          errorBuilder: (_, __, ___) => const SizedBox.shrink()),
    );
  }
}

/// Choix du fond : miniatures des fonds intégrés, « Aucun », et image personnelle.
class WallpaperPicker extends StatelessWidget {
  const WallpaperPicker({super.key});

  Future<void> _pick(BuildContext context, AppState s) async {
    try {
      final r = await FilePicker.pickFiles(type: FileType.image);
      if (r.isEmpty) return;
      final f = r.single;
      await s.setCustomWallpaper(await f.xFile.readAsBytes(), f.name);
      if (context.mounted) toast(context, "Fond d'écran personnel appliqué ✓");
    } catch (e) {
      if (context.mounted) toast(context, 'Image impossible à utiliser : $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final cur = s.wallpaper;
    Widget tile(String code, String label, Widget preview, VoidCallback onTap) => Padding(
          padding: const EdgeInsets.only(right: 10, bottom: 10),
          child: FocusTile(
            radius: 10,
            onTap: onTap,
            builder: (focused) {
              final on = cur == code;
              return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(
                  width: 132,
                  height: 74,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                        color: focused ? kFocus : (on ? kSel : kBorder2), width: focused ? 4 : (on ? 3 : 1)),
                  ),
                  child: Stack(fit: StackFit.expand, children: [
                    preview,
                    if (on)
                      Align(
                        alignment: Alignment.topRight,
                        child: Container(
                          margin: const EdgeInsets.all(5),
                          padding: const EdgeInsets.all(2),
                          decoration: BoxDecoration(color: kSel, shape: BoxShape.circle),
                          child: const Icon(Icons.check, size: 14, color: Colors.white),
                        ),
                      ),
                  ]),
                ),
                const SizedBox(height: 5),
                SizedBox(
                    width: 132,
                    child: Text(label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, fontWeight: on ? FontWeight.w800 : FontWeight.w500))),
              ]);
            },
          ),
        );
    final custom = s.customWallpaper;
    final hasCustom = custom.isNotEmpty && File(custom).existsSync();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text("Fond d'écran", style: TextStyle(color: kMuted)),
        const SizedBox(height: 8),
        Wrap(children: [
          tile('none', 'Aucun', Container(color: kLight ? const Color(0xFFF4F5F8) : const Color(0xFF040506)),
              () => s.setSetting('wallpaper', 'none')),
          for (final (code, label) in kWallpapers)
            tile(code, label, Image.asset(wallpaperAsset(code, mini: true), fit: BoxFit.cover, cacheWidth: 264),
                () => s.setSetting('wallpaper', code)),
          if (hasCustom)
            tile('custom', 'Mon image',
                Image(image: ResizeImage(FileImage(File(custom)), width: 264), fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(color: kPhA)),
                () => s.setSetting('wallpaper', 'custom')),
          tile(
              '_add',
              hasCustom ? 'Changer mon image…' : 'Mon image…',
              Container(
                color: kCard2,
                alignment: Alignment.center,
                child: Icon(Icons.add_photo_alternate_outlined, size: 30, color: kMuted),
              ),
              () => _pick(context, s)),
        ]),
        Text(
            isDesktop
                ? 'Astuce : glissez une image sur la fenêtre pour en faire votre fond d’écran.'
                : 'Choisissez une image de l’appareil pour en faire votre fond d’écran.',
            style: TextStyle(color: kMuted, fontSize: 12)),
      ]),
    );
  }
}
