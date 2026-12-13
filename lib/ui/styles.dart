// Trois interfaces au choix en plus de la classique (Paramètres → Affichage → Interface) :
// « Mosaïque », « Plein écran » et « Magazine ». Elles montrent les mêmes contenus (affiches, fiches,
// acteurs, reprise) et s'adaptent au téléphone, à la tablette, à l'ordinateur et à la TV.
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../core/meta.dart';
import '../core/models.dart';
import '../core/store.dart';
import '../core/text.dart';
import 'nav.dart';
import 'octo.dart';
import 'pages.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

enum UiStyle { classic, mosaic, immersive, magazine }

UiStyle uiStyleOf(AppState s) {
  final v = '${s.pset['ui_style'] ?? 'classic'}';
  for (final st in UiStyle.values) {
    if (st.name == v) return st;
  }
  return UiStyle.classic;
}

/// Police à empattements de l'interface « Magazine » (celle du système : pas de téléchargement).
const kSerif = 'serif';
const kSerifFallback = ['Georgia', 'Noto Serif', 'Times New Roman', 'DejaVu Serif'];

TextStyle serif(double size, {Color? color, FontWeight weight = FontWeight.w800, double? height}) => TextStyle(
    fontFamily: kSerif, fontFamilyFallback: kSerifFallback, fontSize: size, fontWeight: weight,
    color: color ?? kInk, height: height);

// ---------------------------------------------------------------- données communes
/// Titres d'une page : tout (accueil) ou un seul type (films / séries), les plus récents d'abord.
List<Item> _pool(AppState s, String? kind, {int n = 160}) {
  if (kind != null) return s.recent(kind, n);
  return [...s.recent('movie', n), ...s.recent('series', n ~/ 2)]..sort((a, b) => b.addedInt.compareTo(a.addedInt));
}

/// Titres mis en avant : ceux qui ont une affiche, sans doublon.
List<Item> _featured(AppState s, String? kind, int n) =>
    _pool(s, kind, n: 40).where((i) => i.logo.isNotEmpty).take(n).toList();

String _titleOf(Item it, Map<String, dynamic>? m) {
  final t = '${m?['title'] ?? ''}';
  if (t.isNotEmpty) return t;
  return it.title.isEmpty ? it.name : it.title;
}

String _posterOf(Item it, Map<String, dynamic>? m) {
  final p = '${m?['poster'] ?? ''}';
  return p.isNotEmpty ? hires(p, 'w500') : it.logo;
}

String _backdropOf(Map<String, dynamic>? m) {
  final b = '${m?['backdrop'] ?? ''}';
  return b.isEmpty ? '' : hires(b, 'w1280');
}

/// « 2026 · Drame · 1 h 52 · ★ 7,8 »
String _infoLine(Item it, Map<String, dynamic>? m) {
  final parts = <String>[];
  final y = '${m?['year'] ?? it.year}';
  if (y.isNotEmpty && y != 'null') parts.add(y);
  final g = (m?['genres'] as List?) ?? const [];
  parts.add(g.isNotEmpty ? '${g.first}' : prettyGroup(it.group));
  final rt = (m?['runtime'] as num?)?.toInt() ?? 0;
  if (rt > 0) parts.add(rt >= 60 ? '${rt ~/ 60} h ${(rt % 60).toString().padLeft(2, '0')}' : '$rt min');
  final r = '${m?['rating'] ?? it.ratingStr}';
  if (r.isNotEmpty && r != 'null' && r != '0') parts.add('★ ${r.replaceAll('.', ',')}');
  return parts.where((e) => e.isNotEmpty).join(' · ');
}

List<Map<String, dynamic>> _castOf(Map<String, dynamic>? m) =>
    ((m?['cast'] as List?) ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();

void _openCast(BuildContext c, Map<String, dynamic> p) => openPerson(c,
    name: '${p['name']}', id: (p['tmdb_id'] as num?)?.toInt(), photo: '${p['photo'] ?? ''}', role: '${p['role'] ?? ''}');

/// Film : lecture directe ; série : la fiche (choix de l'épisode).
void _play(BuildContext c, Item it) {
  if (it.kind == 'movie') {
    playItems(c, [PlayItem.of(it)], 0);
  } else {
    openItem(c, it);
  }
}

/// Fiche TMDB d'un titre, rechargée quand elle arrive.
class _Meta extends StatelessWidget {
  final Item item;
  final Widget Function(Map<String, dynamic>? m) builder;
  const _Meta({super.key, required this.item, required this.builder});
  @override
  Widget build(BuildContext context) => MetaBuilder(item: item, builder: builder);
}

/// Case cliquable qui signale aussi le survol / le focus (télécommande) : sert à changer la fiche affichée.
class _Hot extends StatefulWidget {
  final Widget Function(bool on) builder;
  final VoidCallback onTap;
  final VoidCallback? onHot;
  final double radius;
  const _Hot({required this.builder, required this.onTap, this.onHot, this.radius = 10});
  @override
  State<_Hot> createState() => _HotState();
}

class _HotState extends State<_Hot> {
  bool _focus = false, _hover = false;
  void _set(bool f, bool h) {
    final was = _focus || _hover;
    setState(() {
      _focus = f;
      _hover = h;
    });
    if (!was && (f || h)) widget.onHot?.call();
  }

  @override
  Widget build(BuildContext context) => InkWell(
        borderRadius: BorderRadius.circular(widget.radius),
        focusColor: Colors.transparent,
        hoverColor: Colors.transparent,
        onTap: widget.onTap,
        onFocusChange: (f) => _set(f, _hover),
        onHover: (h) => _set(_focus, h),
        child: RepaintBoundary(
          child: AnimatedScale(
            scale: _focus ? 1.05 : 1.0,
            duration: const Duration(milliseconds: 140),
            child: widget.builder(_focus || _hover),
          ),
        ),
      );
}

/// Visage d'acteur rond (ou rectangulaire pour « Magazine ») avec son nom.
class _Face extends StatelessWidget {
  final Map<String, dynamic> p;
  final double size;
  final bool rect;
  final Color? color;
  final bool showRole;
  const _Face(this.p, {required this.size, this.rect = false, this.color, this.showRole = false});
  @override
  Widget build(BuildContext context) {
    final name = '${p['name']}';
    final role = '${p['role'] ?? ''}';
    return SizedBox(
      width: size,
      child: _Hot(
        radius: rect ? 4 : size,
        onTap: () => _openCast(context, p),
        builder: (on) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: rect ? CrossAxisAlignment.start : CrossAxisAlignment.center, children: [
          Container(
            width: size, height: rect ? size * 1.25 : size,
            decoration: BoxDecoration(
              shape: rect ? BoxShape.rectangle : BoxShape.circle,
              borderRadius: rect ? BorderRadius.circular(3) : null,
              border: Border.all(color: on ? kAccent : (color ?? kInk).withValues(alpha: .25), width: on ? 3 : 1.5),
            ),
            child: NetImg('${p['photo'] ?? ''}', fallbackText: name, circle: !rect, radius: 3, cacheWidth: 240),
          ),
          const SizedBox(height: 5),
          Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: rect ? TextAlign.start : TextAlign.center,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, height: 1.2, color: color ?? kInk)),
          if (showRole && role.isNotEmpty)
            Text(role, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: rect ? TextAlign.start : TextAlign.center,
                style: TextStyle(fontSize: 11, color: (color ?? kInk).withValues(alpha: .7))),
        ]),
      ),
    );
  }
}

/// Affiche d'un titre (image + note), pour les grilles et les rangées des nouvelles interfaces.
class _Poster extends StatelessWidget {
  final Item item;
  final double width;
  final bool selected;
  final bool caption;
  final double radius;
  final VoidCallback onTap;
  final VoidCallback? onHot;
  const _Poster({required this.item, required this.width, required this.onTap, this.onHot, this.selected = false,
      this.caption = true, this.radius = 10});
  @override
  Widget build(BuildContext context) {
    final t = item.title.isEmpty ? item.name : item.title;
    return SizedBox(
      width: width,
      child: _Hot(
        radius: radius,
        onTap: onTap,
        onHot: onHot,
        builder: (on) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          AspectRatio(
            aspectRatio: 2 / 3,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(radius + 2),
                border: Border.all(color: on || selected ? kAccent : Colors.transparent, width: 3),
              ),
              child: Stack(fit: StackFit.expand, children: [
                NetImg(item.logo, fallbackText: t, radius: radius, cacheWidth: decodeWidth(context, width)),
                if (item.ratingStr.isNotEmpty)
                  Positioned(left: 6, top: 6, child: Pill('★ ${item.ratingStr}', color: Colors.black.withValues(alpha: .7))),
              ]),
            ),
          ),
          if (caption) ...[
            const SizedBox(height: 5),
            Text(t, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: on ? kInk : kText)),
          ],
        ]),
      ),
    );
  }
}

/// Page Accueil (kind = null), Films ou Séries dans l'interface choisie.
class StyledPage extends StatelessWidget {
  final String? kind;
  final UiStyle style;
  const StyledPage({super.key, required this.kind, required this.style});
  @override
  Widget build(BuildContext context) => switch (style) {
        UiStyle.mosaic => MosaicPage(kind: kind),
        UiStyle.immersive => ImmersivePage(kind: kind),
        UiStyle.magazine => MagazinePage(kind: kind),
        UiStyle.classic => const SizedBox.shrink(),
      };
}

String _pageTitle(String? kind) => kind == null ? 'Accueil' : (kind == 'movie' ? 'Films' : 'Séries');

// ================================================================ 1. Mosaïque
/// Grille d'affiches filtrable ; sur grand écran, la fiche du titre survolé est affichée à droite.
class MosaicPage extends StatefulWidget {
  final String? kind;
  const MosaicPage({super.key, this.kind});
  @override
  State<MosaicPage> createState() => _MosaicPageState();
}

class _MosaicPageState extends State<MosaicPage> {
  String _filter = ''; // '' = tout ; 'movie' / 'series' (accueil) ; sinon un groupe
  Item? _sel;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final kind = widget.kind;
    var items = kind == null ? _pool(s, null, n: 200) : List<Item>.of(s.byKind[kind] ?? const []);
    if (kind != null) items.sort((a, b) => b.addedInt.compareTo(a.addedInt));
    if (_filter == 'movie' || _filter == 'series') {
      items = items.where((i) => i.kind == _filter).toList();
    } else if (_filter.isNotEmpty) {
      items = items.where((i) => i.group == _filter).toList();
    }
    final cats = kind == null ? const <CatTile>[] : s.categories(kind, limit: 14);
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth;
      if (w < 120) return const SizedBox.shrink();
      final phone = UiK.of(context).phone || w < 600;
      final panel = w >= 1000;
      final pad = phone ? 14.0 : 24.0;
      final sel = _sel != null && items.contains(_sel) ? _sel! : (items.isEmpty ? null : items.first);
      final chips = <(String, String)>[
        ('', 'Tout'),
        if (kind == null) ...[('movie', 'Films'), ('series', 'Séries')],
        for (final t in cats) (t.group, t.name),
      ];
      final grid = CustomScrollView(
        key: PageStorageKey('mosaic-${kind ?? 'home'}-${s.libVersion}'),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(pad, phone ? 54 : 22, pad, 6),
              child: Row(children: [
                Expanded(
                  child: Text(_pageTitle(kind), maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: phone ? 26 : 30, fontWeight: FontWeight.w900, color: kInk)),
                ),
                Text('${items.length} titres', style: TextStyle(color: kMuted, fontSize: 13)),
              ]),
            ),
          ),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 46,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: EdgeInsets.symmetric(horizontal: pad, vertical: 4),
                itemCount: chips.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (_, i) => OptChip(
                  label: Text(chips[i].$2),
                  selected: _filter == chips[i].$1,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _filter = chips[i].$1),
                ),
              ),
            ),
          ),
          SliverToBoxAdapter(child: OctoRow(title: 'Reprendre', style: CardStyle.resume, items: resumeCards(context, s, kind: kind))),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(pad, 16, pad, 8),
            sliver: SliverGrid(
              gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: phone ? 124 : (w > 1600 ? 190 : 165),
                mainAxisSpacing: 16,
                crossAxisSpacing: 12,
                childAspectRatio: .56,
              ),
              delegate: SliverChildBuilderDelegate(
                childCount: items.length,
                (c, i) {
                  final it = items[i];
                  return LayoutBuilder(
                    builder: (c, cc) => _Poster(
                      item: it, width: cc.maxWidth, selected: panel && it == sel,
                      onHot: panel ? () => setState(() => _sel = it) : null,
                      onTap: () => openItem(c, it),
                    ),
                  );
                },
              ),
            ),
          ),
          SliverToBoxAdapter(child: actorsRow(s)),
          const SliverToBoxAdapter(child: SizedBox(height: 90)),
        ],
      );
      if (!panel || sel == null) return grid;
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(child: grid),
        Container(
          width: w > 1500 ? 400 : 350,
          decoration: BoxDecoration(color: kPanel, border: Border(left: BorderSide(color: kBorder))),
          child: _MosaicPanel(key: ValueKey(sel.url), item: sel),
        ),
      ]);
    });
  }
}

class _MosaicPanel extends StatelessWidget {
  final Item item;
  const _MosaicPanel({super.key, required this.item});
  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return _Meta(
      item: item,
      builder: (m) {
        final bd = _backdropOf(m);
        final ov = '${m?['overview'] ?? ''}';
        final cast = _castOf(m).take(8).toList();
        return ListView(padding: const EdgeInsets.fromLTRB(20, 22, 20, 90), children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: bd.isNotEmpty
                ? NetImg(bd, radius: 12, cacheWidth: 700)
                : Row(children: [
                    AspectRatio(aspectRatio: 2 / 3, child: NetImg(_posterOf(item, m), radius: 10, fallbackText: item.title, cacheWidth: 300)),
                  ]),
          ),
          const SizedBox(height: 14),
          Text(_titleOf(item, m), style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: kInk, height: 1.15)),
          const SizedBox(height: 6),
          Text(_infoLine(item, m), style: TextStyle(fontSize: 13, color: kMuted)),
          if (ov.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(ov, maxLines: 6, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, height: 1.5, color: kSoft)),
          ],
          const SizedBox(height: 14),
          Row(children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: () => _play(context, item),
                icon: const Icon(Icons.play_arrow_rounded),
                label: Text(item.kind == 'movie' ? 'Lecture' : 'Épisodes'),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.outlined(
              tooltip: s.isFav(item.url) ? 'Retirer de ma liste' : 'Ajouter à ma liste',
              onPressed: () => s.toggleFavorite(item.url),
              icon: Icon(s.isFav(item.url) ? Icons.favorite : Icons.favorite_border, color: kAccent),
            ),
            IconButton.outlined(tooltip: 'Fiche complète', onPressed: () => openItem(context, item), icon: Icon(Icons.info_outline, color: kInk)),
          ]),
          if (cast.isNotEmpty) ...[
            const SizedBox(height: 18),
            Text('Distribution', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: kInk)),
            const SizedBox(height: 10),
            Wrap(spacing: 12, runSpacing: 12, children: [for (final p in cast) _Face(p, size: 68, showRole: true)]),
          ],
        ]);
      },
    );
  }
}

// ================================================================ 2. Plein écran
/// Grande image du titre choisi en fond, fiche à gauche, affiches en bas ; les rangées habituelles suivent.
class ImmersivePage extends StatefulWidget {
  final String? kind;
  const ImmersivePage({super.key, this.kind});
  @override
  State<ImmersivePage> createState() => _ImmersivePageState();
}

class _ImmersivePageState extends State<ImmersivePage> {
  int _built = -1;
  List<Item> _feat = [];
  int _i = 0;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    if (_built != s.libVersion) {
      _built = s.libVersion;
      _feat = _featured(s, widget.kind, 14);
      _i = 0;
    }
    final kind = widget.kind;
    final screen = MediaQuery.sizeOf(context);
    final groups = kind == null ? const <CatTile>[] : s.categories(kind, limit: 3);
    return ListView(
      key: PageStorageKey('imm-${kind ?? 'home'}-${s.libVersion}'),
      padding: const EdgeInsets.only(bottom: 90),
      children: [
        if (_feat.isNotEmpty)
          LayoutBuilder(builder: (context, c) {
            final w = c.maxWidth;
            final portrait = w < 700 || w < screen.height * .9;
            final h = portrait ? (screen.height * .86).clamp(560.0, 980.0) : (screen.height - 8).clamp(460.0, 1400.0);
            return SizedBox(height: h.toDouble(), child: _stage(context, s, w, h.toDouble(), portrait));
          })
        else
          PageTitle(_pageTitle(kind)),
        OctoRow(title: 'Reprendre', style: CardStyle.resume, items: resumeCards(context, s, kind: kind)),
        ...localRows(context, s, only: kind),
        trendingRow(s, kind ?? 'movie'),
        if (kind == null) ...[
          OctoRow(title: 'Films en ce moment', style: CardStyle.posterSm, onMore: () => openBrowse(context, 'movie'), items: [
            for (final it in s.recent('movie', 40)) CardData(title: it.title, image: it.logo, lib: it, fetchMeta: false, onTap: () => openItem(context, it)),
          ]),
          OctoRow(title: 'Séries en ce moment', style: CardStyle.posterSm, onMore: () => openBrowse(context, 'series'), items: [
            for (final it in s.recent('series', 40)) CardData(title: it.title, image: it.logo, lib: it, fetchMeta: false, onTap: () => openItem(context, it)),
          ]),
        ],
        for (final g in groups)
          OctoRow(title: g.name, style: CardStyle.posterSm, onMore: () => openCategory(context, g), items: [
            for (final it in (s.byKind[kind] ?? const <Item>[]).where((i) => i.group == g.group).take(40))
              CardData(title: it.title, image: it.logo, lib: it, fetchMeta: false, onTap: () => openItem(context, it)),
          ]),
        actorsRow(s),
      ],
    );
  }

  Widget _stage(BuildContext context, AppState s, double w, double h, bool portrait) {
    final it = _feat[_i % _feat.length];
    final left = portrait ? 18.0 : (w * .06).clamp(28.0, 90.0);
    final rowW = portrait ? 96.0 : (w / 13).clamp(100.0, 150.0);
    return _Meta(
      key: ValueKey(it.url),
      item: it,
      builder: (m) {
        final bd = _backdropOf(m);
        final poster = _posterOf(it, m);
        final cast = _castOf(m).take(portrait ? 5 : 7).toList();
        final ov = '${m?['overview'] ?? ''}';
        final logo = '${m?['title_logo'] ?? ''}';
        final title = _titleOf(it, m);
        final ink = Colors.white;
        final bg = AnimatedSwitcher(
          duration: const Duration(milliseconds: 450),
          layoutBuilder: (cur, prev) => Stack(fit: StackFit.expand, children: [...prev, if (cur != null) cur]),
          child: KeyedSubtree(
            key: ValueKey('$bd|$poster'),
            child: bd.isNotEmpty
                ? NetImg(bd, radius: 0, alignment: const Alignment(.3, -.4), cacheWidth: (w * 1.4).clamp(600, 1800).toInt())
                : ImageFiltered(
                    imageFilter: ui.ImageFilter.blur(sigmaX: 26, sigmaY: 26),
                    child: NetImg(poster, radius: 0, cacheWidth: 400),
                  ),
          ),
        );
        final info = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text('${it.kind == 'series' ? 'SÉRIE' : 'FILM'} · ${_pageTitle(widget.kind).toUpperCase()}',
              style: const TextStyle(color: Color(0xFF5EE6D0), fontSize: 12.5, fontWeight: FontWeight.w800, letterSpacing: 1.6)),
          const SizedBox(height: 10),
          if (logo.isNotEmpty)
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: portrait ? w * .7 : 460, maxHeight: portrait ? 90 : 140),
              child: NetImg(hires(logo, 'w780'), fit: BoxFit.contain, radius: 0, alignment: Alignment.centerLeft,
                  alt: () => Text(title, style: TextStyle(fontSize: portrait ? 36 : 56, fontWeight: FontWeight.w900, color: ink, height: 1))),
            )
          else
            Text(title, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: portrait ? 36 : 58, fontWeight: FontWeight.w900, color: ink, height: 1.02, letterSpacing: -.5)),
          const SizedBox(height: 12),
          Text(_infoLine(it, m), style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 14, fontWeight: FontWeight.w600)),
          if (ov.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(ov, maxLines: portrait ? 3 : 4, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Color(0xFFDCE3EC), fontSize: 14.5, height: 1.5)),
          ],
          const SizedBox(height: 16),
          Wrap(spacing: 10, runSpacing: 10, children: [
            FilledButton.icon(
              onPressed: () => _play(context, it),
              icon: const Icon(Icons.play_arrow_rounded),
              label: Text(it.kind == 'movie' ? 'Lecture' : 'Épisodes'),
              style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black),
            ),
            OutlinedButton.icon(
              onPressed: () => openItem(context, it),
              icon: const Icon(Icons.info_outline, color: Colors.white),
              label: const Text("Plus d'infos", style: TextStyle(color: Colors.white)),
              style: OutlinedButton.styleFrom(side: const BorderSide(color: Colors.white54)),
            ),
            IconButton.outlined(
              tooltip: s.isFav(it.url) ? 'Retirer de ma liste' : 'Ajouter à ma liste',
              onPressed: () => s.toggleFavorite(it.url),
              style: IconButton.styleFrom(side: const BorderSide(color: Colors.white54)),
              icon: Icon(s.isFav(it.url) ? Icons.favorite : Icons.favorite_border, color: Colors.white),
            ),
          ]),
          if (cast.isNotEmpty) ...[
            const SizedBox(height: 16),
            Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              const Text('Avec', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13)),
              for (final p in cast) _Face(p, size: portrait ? 48 : 56, color: Colors.white),
            ]),
          ],
        ]);
        final row = SizedBox(
          height: rowW * 1.5 + 14,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.fromLTRB(left, 6, left, 6),
            itemCount: _feat.length,
            separatorBuilder: (_, __) => const SizedBox(width: 12),
            itemBuilder: (c, i) {
              final f = _feat[i];
              final on = i == _i % _feat.length;
              return Align(
                alignment: Alignment.bottomCenter,
                child: _Poster(
                  item: f, width: on ? rowW : rowW * .82, caption: false, selected: on,
                  onHot: portrait ? null : () => setState(() => _i = i),
                  onTap: () => on ? openItem(c, f) : setState(() => _i = i),
                ),
              );
            },
          ),
        );
        return Stack(fit: StackFit.expand, children: [
          Positioned.fill(child: bg),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [Color(0xF205070A), Color(0x8C05070A), Color(0x0005070A)],
                stops: [0, .45, .8],
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter, end: Alignment.topCenter,
                colors: [kBg, kBg.withValues(alpha: .85), kBg.withValues(alpha: 0)],
                stops: [0, portrait ? .45 : .3, portrait ? .75 : .6],
              ),
            ),
          ),
          Positioned(
            left: left, right: portrait ? 18 : w * .4,
            bottom: rowW * 1.5 + 44,
            top: portrait ? null : 70,
            child: Align(alignment: portrait ? Alignment.bottomLeft : Alignment.centerLeft, child: SingleChildScrollView(child: info)),
          ),
          Positioned(left: 0, right: 0, bottom: 10, child: row),
        ]);
      },
    );
  }
}

// ================================================================ 3. Magazine
/// Mise en page claire façon journal : la une, le top, le casting, la sélection du soir.
class MagazinePage extends StatefulWidget {
  final String? kind;
  const MagazinePage({super.key, this.kind});
  @override
  State<MagazinePage> createState() => _MagazinePageState();
}

class _MagazinePageState extends State<MagazinePage> {
  int _built = -1;
  List<Item> _feat = [];
  List<Item> _top = [];
  int _i = 0;

  void _prepare(AppState s) {
    if (_built == s.libVersion) return;
    _built = s.libVersion;
    _feat = _featured(s, widget.kind, 8);
    final pool = widget.kind == null
        ? [...(s.byKind['movie'] ?? const <Item>[]), ...(s.byKind['series'] ?? const <Item>[])]
        : List<Item>.of(s.byKind[widget.kind] ?? const <Item>[]);
    pool.sort((a, b) => (double.tryParse(b.ratingStr) ?? 0).compareTo(double.tryParse(a.ratingStr) ?? 0));
    _top = pool.where((i) => i.logo.isNotEmpty).take(5).toList();
    _i = 0;
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    _prepare(s);
    final kind = widget.kind;
    final groups = kind == null ? const <CatTile>[] : s.categories(kind, limit: 3);
    final tonight = _pool(s, kind, n: 40).skip(_feat.length).take(30).toList();
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth;
      final phone = UiK.of(context).phone || w < 600;
      final pad = phone ? 16.0 : (w * .03).clamp(24.0, 56.0);
      final it = _feat.isEmpty ? null : _feat[_i % _feat.length];
      final wide = w >= 1100;
      return ListView(
        key: PageStorageKey('mag-${kind ?? 'home'}-${s.libVersion}'),
        padding: EdgeInsets.fromLTRB(pad, phone ? 56 : 22, pad, 90),
        children: [
          Text(_pageTitle(kind).toUpperCase(),
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 2, color: kAccent)),
          const SizedBox(height: 4),
          Container(height: 2, color: kInk),
          const SizedBox(height: 18),
          if (it != null)
            wide
                ? IntrinsicHeight(
                    child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Expanded(flex: 165, child: _feature(context, s, it, w * .6, phone)),
                      const SizedBox(width: 26),
                      VerticalDivider(width: 1, color: kBorder),
                      const SizedBox(width: 26),
                      Expanded(flex: 100, child: _topList(context)),
                    ]),
                  )
                : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    _feature(context, s, it, w, phone),
                    const SizedBox(height: 22),
                    _topList(context),
                  ]),
          if (it != null) _castOfFeature(it, phone),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Divider(color: kBorder, height: 1),
          ),
          _magRow(context, 'À voir ce soir', tonight, phone),
          OctoRow(title: 'Reprendre', style: CardStyle.resume, items: resumeCards(context, s, kind: kind)),
          ...localRows(context, s, only: kind),
          for (final g in groups)
            _magRow(context, g.name, (s.byKind[kind] ?? const <Item>[]).where((i) => i.group == g.group).take(30).toList(), phone,
                onMore: () => openCategory(context, g)),
          actorsRow(s),
        ],
      );
    });
  }

  Widget _feature(BuildContext context, AppState s, Item it, double w, bool phone) {
    return _Meta(
      key: ValueKey(it.url),
      item: it,
      builder: (m) {
        final ov = '${m?['overview'] ?? ''}';
        final cast = _castOf(m).take(3).map((p) => '${p['name']}').join(', ');
        final g = (m?['genres'] as List?) ?? const [];
        final text = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text('À LA UNE · ${(g.isNotEmpty ? '${g.first}' : prettyGroup(it.group)).toUpperCase()}',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.6, color: kAccent)),
          const SizedBox(height: 8),
          Text(_titleOf(it, m), maxLines: 3, overflow: TextOverflow.ellipsis, style: serif(phone ? 32 : 46, height: 1.05)),
          if (ov.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(ov, maxLines: phone ? 4 : 5, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 15, height: 1.6, color: kSoft)),
          ],
          const SizedBox(height: 10),
          Text([_infoLine(it, m), if (cast.isNotEmpty) 'Avec $cast'].join(' · '),
              style: TextStyle(fontSize: 13, color: kMuted)),
          const SizedBox(height: 14),
          Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
            FilledButton(
              onPressed: () => _play(context, it),
              style: FilledButton.styleFrom(backgroundColor: kInk, foregroundColor: kBg,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4))),
              child: Text(it.kind == 'movie' ? 'Regarder' : 'Épisodes'),
            ),
            OutlinedButton(
              onPressed: () => openItem(context, it),
              style: OutlinedButton.styleFrom(foregroundColor: kInk, side: BorderSide(color: kInk, width: 1.5),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4))),
              child: const Text('Fiche complète'),
            ),
            if (_feat.length > 1)
              Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(tooltip: 'Titre précédent', onPressed: () => setState(() => _i = (_i - 1 + _feat.length) % _feat.length),
                    icon: Icon(Icons.chevron_left, color: kInk)),
                Text('${_i % _feat.length + 1} / ${_feat.length}', style: TextStyle(color: kMuted, fontSize: 13)),
                IconButton(tooltip: 'Titre suivant', onPressed: () => setState(() => _i = (_i + 1) % _feat.length),
                    icon: Icon(Icons.chevron_right, color: kInk)),
              ]),
          ]),
        ]);
        final poster = AspectRatio(aspectRatio: 2 / 3, child: NetImg(_posterOf(it, m), radius: 3, fallbackText: it.title, cacheWidth: 500));
        if (phone) {
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Center(child: SizedBox(width: (w * .62).clamp(150.0, 260.0), child: poster)),
            const SizedBox(height: 18),
            text,
          ]);
        }
        return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          SizedBox(width: (w * .36).clamp(170.0, 320.0), child: poster),
          const SizedBox(width: 24),
          Expanded(child: text),
        ]);
      },
    );
  }

  Widget _topList(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      Text('Les mieux notés', style: serif(22)),
      const SizedBox(height: 8),
      for (var i = 0; i < _top.length; i++)
        InkWell(
          onTap: () => openItem(context, _top[i]),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: kBorder))),
            child: Row(children: [
              SizedBox(width: 30, child: Text('${i + 1}', style: serif(26, color: kAccent))),
              SizedBox(width: 36, height: 54, child: NetImg(_top[i].logo, radius: 2, fallbackText: _top[i].title, cacheWidth: 120)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_top[i].title.isEmpty ? _top[i].name : _top[i].title, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5, color: kInk)),
                  Text([_top[i].kind == 'series' ? 'Série' : 'Film', prettyGroup(_top[i].group), if (_top[i].ratingStr.isNotEmpty) '★ ${_top[i].ratingStr}']
                          .where((e) => e.isNotEmpty).join(' · '),
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: kMuted)),
                ]),
              ),
            ]),
          ),
        ),
    ]);
  }

  Widget _castOfFeature(Item it, bool phone) => _Meta(
        key: ValueKey('cast-${it.url}'),
        item: it,
        builder: (m) {
          final cast = _castOf(m).take(12).toList();
          if (cast.isEmpty) return const SizedBox(height: 18);
          final size = phone ? 76.0 : 92.0;
          return Padding(
            padding: const EdgeInsets.only(top: 22, bottom: 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Le casting', style: serif(22)),
              const SizedBox(height: 10),
              SizedBox(
                height: size * 1.25 + 52,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: cast.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 14),
                  itemBuilder: (_, i) => _Face(cast[i], size: size, rect: true, showRole: true),
                ),
              ),
            ]),
          );
        },
      );

  Widget _magRow(BuildContext context, String title, List<Item> items, bool phone, {VoidCallback? onMore}) {
    if (items.isEmpty) return const SizedBox.shrink();
    final pw = phone ? 104.0 : 138.0;
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        InkWell(
          onTap: onMore,
          canRequestFocus: false,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Flexible(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: serif(22))),
            if (onMore != null) Icon(Icons.chevron_right, color: kAccent),
          ]),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: pw * 1.5 + 34,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: items.length,
            separatorBuilder: (_, __) => const SizedBox(width: 14),
            itemBuilder: (c, i) => _Poster(item: items[i], width: pw, radius: 3, onTap: () => openItem(c, items[i])),
          ),
        ),
      ]),
    );
  }
}

// ================================================================ barres de navigation (tablette, ordinateur, TV)
class StyleNavEntry {
  final String key;
  final IconData icon;
  final String label;
  const StyleNavEntry(this.key, this.icon, this.label);
}

/// Barre du haut de « Mosaïque » : onglets, recherche, profil.
class MosaicTopBar extends StatelessWidget {
  final List<StyleNavEntry> entries;
  final String current;
  final ValueChanged<String> onGo;
  final Widget profile;
  const MosaicTopBar({super.key, required this.entries, required this.current, required this.onGo, required this.profile});
  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    final iconsOnly = w < 820;
    return Container(
      height: 64,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      decoration: BoxDecoration(color: kBar, border: Border(bottom: BorderSide(color: kBorder))),
      child: SafeArea(
        bottom: false,
        child: Row(children: [
          if (w >= 700) ...[const Logo(height: 30), const SizedBox(width: 18)],
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final e in entries)
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: NavButton(
                      selected: current == e.key,
                      tooltip: e.label,
                      onTap: () => onGo(e.key),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                        child: iconsOnly
                            ? Icon(e.icon, size: 22, color: current == e.key ? kAccent : kSoft)
                            : Text(e.label,
                                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: current == e.key ? kInk : kMuted)),
                      ),
                    ),
                  ),
              ]),
            ),
          ),
          profile,
        ]),
      ),
    );
  }
}

/// Rail d'icônes de « Plein écran » (le contenu garde toute la largeur pour l'image).
class ImmersiveRail extends StatelessWidget {
  final List<StyleNavEntry> entries;
  final String current;
  final ValueChanged<String> onGo;
  final Widget profile;
  const ImmersiveRail({super.key, required this.entries, required this.current, required this.onGo, required this.profile});
  @override
  Widget build(BuildContext context) {
    return Container(
      width: 76,
      decoration: const BoxDecoration(
        gradient: LinearGradient(colors: [Color(0xFF05070A), Color(0xFF0B1118)], begin: Alignment.topCenter, end: Alignment.bottomCenter),
      ),
      child: SafeArea(
        right: false,
        child: Column(children: [
          const SizedBox(height: 14),
          Expanded(
            child: SingleChildScrollView(
              child: Column(children: [
                for (final e in entries)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: NavButton(
                      circle: true,
                      selected: current == e.key,
                      tooltip: e.label,
                      onTap: () => onGo(e.key),
                      child: SizedBox(
                        width: 50, height: 50,
                        child: Icon(e.icon, size: 24, color: current == e.key ? const Color(0xFF5EE6D0) : const Color(0xFFCBD5E1)),
                      ),
                    ),
                  ),
              ]),
            ),
          ),
          profile,
          const SizedBox(height: 12),
        ]),
      ),
    );
  }
}

/// En-tête de « Magazine » : rubriques à gauche et à droite, titre au centre.
class MagazineHeader extends StatelessWidget {
  final List<StyleNavEntry> entries;
  final String current;
  final ValueChanged<String> onGo;
  final Widget profile;
  const MagazineHeader({super.key, required this.entries, required this.current, required this.onGo, required this.profile});
  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    Widget tab(StyleNavEntry e) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: NavButton(
            selected: current == e.key,
            selectedColor: Colors.transparent,
            tooltip: e.label,
            onTap: () => onGo(e.key),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Container(
                padding: const EdgeInsets.only(bottom: 3),
                decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: current == e.key ? kAccent : Colors.transparent, width: 2))),
                child: Text(e.label, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: kInk)),
              ),
            ),
          ),
        );
    final half = (entries.length / 2).ceil();
    final title = Text('IPTV', style: serif(30));
    if (w < 1000) {
      // tablette : le titre au-dessus, les rubriques dessous, défilantes
      return Container(
        decoration: BoxDecoration(color: kBar, border: Border(bottom: BorderSide(color: kInk, width: 2))),
        child: SafeArea(
          bottom: false,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 12, 0),
              child: Row(children: [const Spacer(), title, Expanded(child: Align(alignment: Alignment.centerRight, child: profile))]),
            ),
            SizedBox(
              height: 46,
              child: Center(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(children: [for (final e in entries) tab(e)]),
                ),
              ),
            ),
          ]),
        ),
      );
    }
    return Container(
      height: 70,
      padding: const EdgeInsets.symmetric(horizontal: 28),
      decoration: BoxDecoration(color: kBar, border: Border(bottom: BorderSide(color: kInk, width: 2))),
      child: SafeArea(
        bottom: false,
        child: Row(children: [
          Expanded(child: Row(children: [for (final e in entries.take(half)) tab(e)])),
          title,
          Expanded(
            child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              for (final e in entries.skip(half)) tab(e),
              const SizedBox(width: 8),
              profile,
            ]),
          ),
        ]),
      ),
    );
  }
}
