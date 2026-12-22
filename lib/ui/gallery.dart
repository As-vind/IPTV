// Interface « Galerie » : l'application est un petit musée. Chaque page est une salle au mur peint de sa couleur,
// les titres y sont accrochés comme des œuvres, et l'œuvre choisie s'éclaire : cadre et cartel ivoire.
// Navigation, images, données et rangées spéciales (reprise, chaînes, genres…) sont celles des autres interfaces.
import 'package:material_ui/material_ui.dart';

import '../core/models.dart';
import '../core/store.dart';
import '../core/text.dart';
import 'focus_scroll.dart';
import 'nav.dart';
import 'octo.dart';
import 'pages.dart';
import 'scope.dart';
import 'styles.dart';
import 'theme.dart';
import 'widgets.dart';

/// Couleur du mur de chaque salle (même clarté partout : le texte et les cadres restent aussi lisibles).
const _rooms = {
  'movie': Color(0xFF2E232D), // prune
  'series': Color(0xFF1E2A37), // bleu nuit
  'local': Color(0xFF2F2A20), // bronze
  'live': Color(0xFF24282E), // ardoise
  'favorites': Color(0xFF342125), // grenat
};

/// Mur de la salle [key] ; avec un fond d'écran, le voile habituel le remplace.
Color roomColor(String key) => kWallpaperOn ? kBg : (_rooms[key] ?? kBg);

const _label = Color(0xFFF7F4EA), _labelInk = Color(0xFF1C2321), _labelSoft = Color(0xFF55605B);

/// Mur derrière toute la page, qui change doucement de teinte d'une salle à l'autre.
class GalleryWall extends StatelessWidget {
  final String room;
  final Widget child;
  const GalleryWall({super.key, required this.room, required this.child});
  @override
  Widget build(BuildContext context) => Stack(fit: StackFit.expand, children: [
        RepaintBoundary(
            child: AnimatedContainer(duration: const Duration(milliseconds: 420), curve: Curves.easeOut, color: roomColor(room))),
        child,
      ]);
}

/// Les salles, sur une seule ligne : celle où l'on se trouve est écrite en grand et sert de titre à la page.
class GalleryNav extends StatelessWidget {
  final List<StyleNavEntry> entries;
  final String current;
  final ValueChanged<String> onGo;
  final Widget profile;
  const GalleryNav({super.key, required this.entries, required this.current, required this.onGo, required this.profile});
  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    return SafeArea(
      bottom: false,
      child: SizedBox(
        height: 78,
        child: Padding(
          padding: EdgeInsets.only(left: galleryInset(w) - 12, right: 20),
          child: Row(children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  for (final e in entries)
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: NavButton(
                        selected: current == e.key,
                        selectedColor: Colors.transparent,
                        tooltip: e.label,
                        onTap: () => onGo(e.key),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                          child: AnimatedDefaultTextStyle(
                            duration: const Duration(milliseconds: 220),
                            curve: Curves.easeOut,
                            style: DefaultTextStyle.of(context).style.copyWith(
                                fontFamily: kGalleryFont,
                                fontSize: current == e.key ? 34 : 17,
                                height: 1.25,
                                fontWeight: current == e.key ? FontWeight.w300 : FontWeight.w400,
                                color: current == e.key ? kInk : kSoft),
                            child: Text(e.label),
                          ),
                        ),
                      ),
                    ),
                ]),
              ),
            ),
            profile,
          ]),
        ),
      ),
    );
  }
}

/// Marge de toutes les pages de la galerie : titres, images et rangées commencent au même endroit.
double galleryInset(double w) => w < 600 ? 18 : (w * .045).clamp(28.0, 84.0);

class GalleryPage extends StatefulWidget {
  final String? kind;
  const GalleryPage({super.key, this.kind});
  @override
  State<GalleryPage> createState() => _GalleryPageState();
}

class _GalleryPageState extends State<GalleryPage> {
  int _built = -1;
  List<Item> _wall = const [];

  /// Œuvre devant laquelle on se trouve : ses interprètes sont montrés juste en dessous.
  final ValueNotifier<Item?> _near = ValueNotifier(null);

  @override
  void dispose() {
    _near.dispose();
    super.dispose();
  }

  void _prepare(AppState s) {
    if (_built == s.showVersion) return;
    _built = s.showVersion;
    _wall = featuredOf(s, widget.kind, 10);
    final near = _near.value;
    final kept = near != null && _wall.any((e) => e.url == near.url);
    if (kept) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _near.value = _wall.firstOrNull;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    _prepare(s);
    final kind = widget.kind;
    final kinds = kind == null ? const ['movie', 'series'] : [kind];
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth;
      if (w < 120) return const SizedBox.shrink();
      final u = UiK.of(context);
      final phone = u.phone || w < 600;
      final pad = galleryInset(w);
      return UiK(k: u.k, phone: u.phone, inset: pad, child: ListView(
        key: PageStorageKey('gallery-${kind ?? 'home'}-${s.currentSource?['id']}'),
        padding: EdgeInsets.only(top: phone ? 62 : 10, bottom: 90),
        children: [
          if (phone)
            Padding(
              padding: EdgeInsets.fromLTRB(pad, 0, pad, 12),
              child: Text(pageTitleOf(kind), style: TextStyle(fontSize: 34, fontWeight: FontWeight.w300, color: kInk)),
            ),
          if (_wall.isNotEmpty) _Exhibition(items: _wall, kind: kind, w: w, h: c.maxHeight, pad: pad, near: _near),
          OctoRow(title: 'Reprendre', style: CardStyle.resume, items: resumeCards(context, s, kind: kind)),
          if (_wall.isNotEmpty) _Portraits(near: _near, pad: pad),
          ...localRows(context, s, only: kind),
          for (final k in kinds)
            _WallRow(
              title: kind == null ? (k == 'movie' ? 'Nouveaux films' : 'Nouvelles séries') : 'Nouveautés',
              items: s.recent(k, 40), pad: pad, phone: phone, onMore: () => openBrowse(context, k),
            ),
          for (final k in kinds) ...[
            genresRow(context, s, k),
            if (s.recommended(k) case final reco when reco.length > 2)
              _WallRow(title: kind == null ? 'Pour vous, ${k == 'movie' ? 'films' : 'séries'}' : 'Pour vous', items: reco, pad: pad, phone: phone)
            else
              _WallRow(
                title: k == 'movie' ? 'Films les mieux notés' : 'Séries les mieux notées',
                items: s.topRated(k).take(30).toList(), pad: pad, phone: phone,
              ),
          ],
          if (kind == null)
            ChannelsRow(key: ValueKey('ch-${s.showVersion}'), title: 'Les chaînes du moment', channels: s.trendingChannels(24),
                onMore: () => openRoot(context, 'live')),
          trendingRow(s, kind ?? 'movie'),
          if (kind != null) ...[
            if (!kStoreBuild) providersRow(s, kind),
            for (final g in s.categories(kind, limit: 4))
              _WallRow(title: g.name, items: s.inGroup(kind, g.group).take(40).toList(), pad: pad, phone: phone,
                  onMore: () => openCategory(context, g)),
          ],
          actorsRow(s),
        ],
      ));
    });
  }
}

/// L'accrochage : on longe le mur, une grande image et son cartel à la fois, la suivante déjà visible au bord.
class _Exhibition extends StatelessWidget {
  final List<Item> items;
  final String? kind;
  final double w, h, pad;
  final ValueNotifier<Item?> near;
  const _Exhibition({required this.items, required this.kind, required this.w, required this.h, required this.pad, required this.near});
  @override
  Widget build(BuildContext context) {
    final stacked = w < 760; // téléphone, petite tablette : le cartel passe sous l'image
    final double imgW, imgH, cartelW, height;
    if (stacked) {
      imgW = cartelW = (w - 2 * pad - 14).clamp(120.0, 520.0);
      imgH = imgW * 9 / 16;
      height = imgH + 166;
    } else {
      imgW = (h * .56 * 16 / 9).clamp(300.0, w * .5);
      imgH = imgW * 9 / 16;
      cartelW = (w * .27).clamp(220.0, 420.0);
      height = imgH + 12;
    }
    return FocusSection(
      id: 'accrochage',
      child: SizedBox(
        height: height,
        child: ListView.separated(
          key: PageStorageKey('accrochage-${kind ?? 'home'}'),
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          padding: EdgeInsets.symmetric(horizontal: pad),
          itemCount: items.length,
          separatorBuilder: (_, __) => SizedBox(width: stacked ? 16 : 44),
          itemBuilder: (_, i) => _Exhibit(item: items[i], imgW: imgW, imgH: imgH, cartelW: cartelW, stacked: stacked,
              onNear: () => near.value = items[i]),
        ),
      ),
    );
  }
}

class _Exhibit extends StatelessWidget {
  final Item item;
  final double imgW, imgH, cartelW;
  final bool stacked;
  final VoidCallback onNear;
  const _Exhibit({required this.item, required this.imgW, required this.imgH, required this.cartelW, required this.stacked, required this.onNear});

  Widget _art(BuildContext context, Map<String, dynamic>? m) {
    final wide = backdropOf(m), poster = posterOf(item, m);
    final px = decodeWidth(context, imgW);
    Widget framed() => Stack(fit: StackFit.expand, children: [
          BlurredArt(poster),
          const ColoredBox(color: Color(0x73000000)),
          Center(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: AspectRatio(
                  aspectRatio: 2 / 3,
                  child: NetImg(poster, radius: 0, fallbackText: titleOf(item, m), cacheWidth: decodeWidth(context, imgH * .67))),
            ),
          ),
        ]);
    return wide.isEmpty ? framed() : NetImg(wide, radius: 0, cacheWidth: px, alt: framed);
  }

  @override
  Widget build(BuildContext context) => HotTile(
        radius: 3,
        grow: false,
        onHot: onNear,
        onTap: () => openItem(context, item),
        builder: (on) => MetaBuilder(item: item, builder: (m) {
          final ink = on ? _labelInk : kInk, soft = on ? _labelSoft : kSoft;
          final ov = '${m?['overview'] ?? ''}';
          final cast = castOf(m).take(3).map((p) => '${p['name']}').join(', ');
          final small = stacked || imgH < 300;
          final lines = stacked ? 2 : ((imgH - 200) / 21).floor().clamp(1, 5); // ce qui tient à côté de l'image
          final cartel = AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: cartelW,
            color: on ? _label : _label.withValues(alpha: 0),
            padding: stacked ? const EdgeInsets.fromLTRB(12, 10, 12, 10) : const EdgeInsets.all(20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(titleOf(item, m), maxLines: stacked ? 1 : 2, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: small ? 26 : (imgH > 400 ? 44 : 36), fontWeight: FontWeight.w300, height: 1.1, color: ink)),
              const SizedBox(height: 8),
              Text(infoLine(item, m), maxLines: stacked ? 1 : 2, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w500, color: ink)),
              if (ov.isNotEmpty)
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(ov, maxLines: lines, overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 14.5, height: 1.4, color: soft)),
                  ),
                ),
              if (cast.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text('Avec $cast', maxLines: stacked ? 1 : 2, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14, height: 1.3, color: soft)),
              ],
            ]),
          );
          final art = AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: imgW,
            height: imgH,
            foregroundDecoration: BoxDecoration(border: Border.all(color: on ? _label : _label.withValues(alpha: .0), width: 5)),
            decoration: const BoxDecoration(boxShadow: [BoxShadow(color: Color(0x59000000), blurRadius: 22, offset: Offset(0, 10))]),
            child: _art(context, m),
          );
          return stacked
              ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [art, Flexible(child: cartel)])
              : Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    height: imgH,
                    child: Row(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [art, cartel]),
                  ),
                );
        }),
      );
}

/// Les interprètes de l'œuvre la plus proche.
class _Portraits extends StatelessWidget {
  final ValueNotifier<Item?> near;
  final double pad;
  const _Portraits({required this.near, required this.pad});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Item?>(
        valueListenable: near,
        builder: (context, it, _) => it == null
            ? const SizedBox.shrink()
            : MetaBuilder(
                key: ValueKey('portraits-${it.url}'),
                item: it,
                builder: (m) {
                  final cast = castOf(m).take(14).toList();
                  if (cast.isEmpty) return const SizedBox.shrink();
                  const size = 92.0;
                  return FocusSection(
                    id: 'portraits',
                    child: Padding(
                      padding: const EdgeInsets.only(top: 24),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        _RowTitle('Dans « ${titleOf(it, m)} »', pad: pad),
                        SizedBox(
                          height: size * 1.25 + 56,
                          child: ListView.separated(
                            key: PageStorageKey('portraits-${it.url}'),
                            scrollDirection: Axis.horizontal,
                            clipBehavior: Clip.none,
                            padding: EdgeInsets.symmetric(horizontal: pad),
                            itemCount: cast.length,
                            separatorBuilder: (_, __) => const SizedBox(width: 22),
                            itemBuilder: (_, i) => CastFace(cast[i], size: size, rect: true, showRole: true),
                          ),
                        ),
                      ]),
                    ),
                  );
                },
              ),
      );
}

class _RowTitle extends StatelessWidget {
  final String text;
  final double pad;
  final VoidCallback? onMore;
  const _RowTitle(this.text, {required this.pad, this.onMore});
  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(pad, 0, pad, 12),
        child: InkWell(
          onTap: onMore,
          canRequestFocus: false,
          child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 22, fontWeight: titleWeight(), color: kInk)),
        ),
      );
}

/// Rangée d'affiches largement espacées ; chacune a son cartel, qui s'éclaire avec elle.
class _WallRow extends StatelessWidget {
  final String title;
  final List<Item> items;
  final double pad;
  final bool phone;
  final VoidCallback? onMore;
  const _WallRow({required this.title, required this.items, required this.pad, required this.phone, this.onMore});
  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final w = phone ? 116.0 : 158.0;
    final more = onMore;
    return FocusSection(
      id: 'mur-$title',
      child: Padding(
        padding: const EdgeInsets.only(top: 28),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _RowTitle(title, pad: pad, onMore: onMore),
          SizedBox(
            height: w * 1.5 + 54,
            child: ListView.separated(
              key: PageStorageKey('mur-$title'),
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              padding: EdgeInsets.symmetric(horizontal: pad),
              itemCount: items.length + (more == null ? 0 : 1),
              separatorBuilder: (_, __) => SizedBox(width: phone ? 14 : 26),
              itemBuilder: (c, i) => i < items.length
                  ? _Hung(item: items[i], width: w)
                  : MoreCard(size: Size(w, w * 1.5), radius: 3, onTap: more!),
            ),
          ),
        ]),
      ),
    );
  }
}

class _Hung extends StatelessWidget {
  final Item item;
  final double width;
  const _Hung({required this.item, required this.width});
  @override
  Widget build(BuildContext context) {
    final t = item.title.isEmpty ? item.name : item.title;
    final px = decodeWidth(context, width);
    final info = [if (item.year.isNotEmpty) item.year, if (item.ratingStr.isNotEmpty) '★ ${item.ratingStr}', prettyGroup(item.group)]
        .where((e) => e.isNotEmpty).join(' · ');
    return SizedBox(
      width: width,
      child: HotTile(
        radius: 3,
        onTap: () => openItem(context, item),
        builder: (on) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(
            height: width * 1.5,
            child: Container(
              foregroundDecoration: on ? BoxDecoration(border: Border.all(color: _label, width: 5)) : null,
              child: NetImg(item.logo, fallbackText: t, radius: 0, cacheWidth: px,
                  alt: tmdbPoster(item, title: t, radius: 0, cacheWidth: px)),
            ),
          ),
          Container(
            color: on ? _label : null,
            padding: EdgeInsets.fromLTRB(on ? 8 : 0, 6, on ? 8 : 0, 6),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(t, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14.5, height: 1.2, fontWeight: on ? FontWeight.w500 : FontWeight.w400, color: on ? _labelInk : kText)),
              Text(info, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, height: 1.25, color: on ? _labelSoft : kMuted)),
            ]),
          ),
        ]),
      ),
    );
  }
}
