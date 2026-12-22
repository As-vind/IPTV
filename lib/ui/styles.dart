// Quatre interfaces au choix en plus de la classique (Paramètres → Affichage → Interface) :
// « Mosaïque », « Plein écran », « Magazine » et « Galerie » (gallery.dart). Elles montrent les mêmes contenus (affiches, fiches,
// acteurs, reprise) et s'adaptent au téléphone, à la tablette, à l'ordinateur et à la TV.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/meta.dart';
import '../core/models.dart';
import '../core/store.dart';
import '../core/text.dart';
import 'focus_scroll.dart';
import 'gallery.dart';
import 'nav.dart';
import 'octo.dart';
import 'pages.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

enum UiStyle { classic, mosaic, immersive, magazine, gallery }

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
List<Item> titlePool(AppState s, String? kind, {int n = 160}) {
  if (kind != null) return s.recent(kind, n);
  return [...s.recent('movie', n), ...s.recent('series', n ~/ 2)]..sort((a, b) => b.addedInt.compareTo(a.addedInt));
}

/// Titres mis en avant : ceux qui ont une affiche, sans doublon.
List<Item> featuredOf(AppState s, String? kind, int n) =>
    titlePool(s, kind, n: 40).where((i) => i.logo.isNotEmpty).take(n).toList();

String titleOf(Item it, Map<String, dynamic>? m) {
  final t = '${m?['title'] ?? ''}';
  if (t.isNotEmpty) return t;
  return it.title.isEmpty ? it.name : it.title;
}

String posterOf(Item it, Map<String, dynamic>? m) {
  final p = '${m?['poster'] ?? ''}';
  return p.isNotEmpty ? hires(p, 'w500') : it.logo;
}

String backdropOf(Map<String, dynamic>? m) {
  final b = '${m?['backdrop'] ?? ''}';
  return b.isEmpty ? '' : hires(b, 'w1280');
}

/// « 2026 · Drame · 1 h 52 · ★ 7,8 »
String infoLine(Item it, Map<String, dynamic>? m) {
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

List<Map<String, dynamic>> castOf(Map<String, dynamic>? m) =>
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
class HotTile extends StatefulWidget {
  final Widget Function(bool on) builder;
  final VoidCallback onTap;
  final VoidCallback? onHot;
  final double radius;
  final bool grow;
  const HotTile({super.key, required this.builder, required this.onTap, this.onHot, this.radius = 10, this.grow = true});
  @override
  State<HotTile> createState() => _HotTileState();
}

class _HotTileState extends State<HotTile> {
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
            scale: _focus && widget.grow ? 1.05 : 1.0,
            duration: const Duration(milliseconds: 140),
            child: widget.builder(_focus || _hover),
          ),
        ),
      );
}

/// Visage d'acteur rond (ou rectangulaire pour « Magazine ») avec son nom.
class CastFace extends StatelessWidget {
  final Map<String, dynamic> p;
  final double size;
  final bool rect;
  final Color? color;
  final bool showRole;
  const CastFace(this.p, {super.key, required this.size, this.rect = false, this.color, this.showRole = false});
  @override
  Widget build(BuildContext context) {
    final name = '${p['name']}';
    final role = '${p['role'] ?? ''}';
    return SizedBox(
      width: size,
      child: HotTile(
        radius: rect ? 4 : size,
        onTap: () => _openCast(context, p),
        builder: (on) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: rect ? CrossAxisAlignment.start : CrossAxisAlignment.center, children: [
          Container(
            width: size, height: rect ? size * 1.25 : size,
            decoration: BoxDecoration(
              shape: rect ? BoxShape.rectangle : BoxShape.circle,
              borderRadius: rect ? BorderRadius.circular(3) : null,
              border: Border.all(color: on ? (kQuiet ? kFrame : kAccent) : (color ?? kInk).withValues(alpha: .25), width: on ? 3 : 1.5),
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
  final bool grow;
  const _Poster({required this.item, required this.width, required this.onTap, this.onHot, this.selected = false,
      this.caption = true, this.radius = 10, this.grow = true});
  @override
  Widget build(BuildContext context) {
    final t = item.title.isEmpty ? item.name : item.title;
    return SizedBox(
      width: width,
      child: HotTile(
        radius: radius,
        onTap: onTap,
        onHot: onHot,
        grow: grow,
        builder: (on) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          AspectRatio(
            aspectRatio: 2 / 3,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(radius + 2),
                border: Border.all(color: on || selected ? kAccent : Colors.transparent, width: 3),
              ),
              child: Stack(fit: StackFit.expand, children: [
                NetImg(item.logo, fallbackText: t, radius: radius, cacheWidth: decodeWidth(context, width),
                    alt: tmdbPoster(item, title: t, radius: radius, cacheWidth: decodeWidth(context, width))),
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
        UiStyle.gallery => GalleryPage(kind: kind),
        UiStyle.classic => const SizedBox.shrink(),
      };
}

String pageTitleOf(String? kind) => kind == null ? 'Accueil' : (kind == 'movie' ? 'Films' : 'Séries');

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
  int _sort = 0; // indice dans _sorts
  static const _sorts = ['Récents', 'A → Z', 'Mieux notés'];

  // Titre survolé : seuls le panneau de droite et le cadre de sélection se redessinent, pas toute la grille.
  final ValueNotifier<Item?> _sel = ValueNotifier(null);
  Timer? _hot;

  // Titres affichés, recalculés seulement quand la liste, le filtre ou le tri change.
  (int, String, int)? _key;
  List<Item> _items = const [];

  @override
  void dispose() {
    _hot?.cancel();
    _sel.dispose();
    super.dispose();
  }

  /// La fiche suit la sélection après une courte pause : parcourir vite la grille ne charge pas chaque fiche.
  void _select(Item it) {
    _hot?.cancel();
    _hot = Timer(const Duration(milliseconds: 160), () {
      if (mounted) _sel.value = it;
    });
  }

  void _prepare(AppState s) {
    final key = (s.libVersion, _filter, _sort);
    if (_key == key) return;
    _key = key;
    final kind = widget.kind;
    var l = kind == null ? titlePool(s, null, n: 200) : (_sort == 2 ? s.topRated(kind) : s.newestFirst(kind));
    if (kind == null) {
      if (_filter.isNotEmpty) l = l.where((i) => i.kind == _filter).toList();
    } else if (_filter.isNotEmpty) {
      final only = {for (final i in s.inGroup(kind, _filter)) i.url};
      l = l.where((i) => only.contains(i.url)).toList();
    }
    if (_sort == 1) {
      l = sortedByTitle(l);
    } else if (_sort == 2 && kind == null) {
      l = List.of(l)..sort((a, b) => (double.tryParse(b.ratingStr) ?? 0).compareTo(double.tryParse(a.ratingStr) ?? 0));
    }
    _items = l;
    if (_sel.value == null || !l.contains(_sel.value)) {
      _hot?.cancel();
      final first = l.isEmpty ? null : l.first;
      // pas pendant la construction : le panneau écoute déjà cette valeur
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _sel.value = first;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final kind = widget.kind;
    final cats = kind == null ? const <CatTile>[] : s.categories(kind);
    // catégorie disparue après une actualisation : retour à « Tout »
    if (kind != null && _filter.isNotEmpty && !cats.any((c) => c.group == _filter)) _filter = '';
    _prepare(s);
    final items = _items;
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth;
      if (w < 120) return const SizedBox.shrink();
      final phone = UiK.of(context).phone || w < 600;
      final panel = w >= 1000;
      final pad = phone ? 14.0 : 24.0;
      final chips = <(String, String)>[
        ('', 'Tout'),
        if (kind == null) ...[('movie', 'Films'), ('series', 'Séries')],
        for (final t in cats) (t.group, t.name),
      ];
      final grid = CustomScrollView(
        key: PageStorageKey('mosaic-${kind ?? 'home'}-${s.currentSource?['id']}'),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(pad, phone ? 54 : 22, pad, 6),
              child: Row(children: [
                Expanded(
                  child: Text(pageTitleOf(kind), maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: phone ? 26 : 30, fontWeight: FontWeight.w900, color: kInk)),
                ),
                Text('${items.length} titres', style: TextStyle(color: kMuted, fontSize: 13)),
                const SizedBox(width: 10),
                OptChip(
                  label: Text(_sorts[_sort]),
                  avatar: const Icon(Icons.sort),
                  selected: false,
                  tooltip: 'Changer le tri',
                  onSelected: (_) => setState(() => _sort = (_sort + 1) % _sorts.length),
                ),
              ]),
            ),
          ),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 46,
              child: ListView.separated(
                key: const PageStorageKey('mosaic-chips'),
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
          if (kind == null) ...[
            SliverToBoxAdapter(child: genresRow(context, s, 'movie')),
            SliverToBoxAdapter(child: genresRow(context, s, 'series')),
          ],
          if (_filter.isEmpty)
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
                    builder: (c, cc) {
                      Widget poster(bool selected) => _Poster(
                            item: it, width: cc.maxWidth, selected: selected,
                            onHot: panel ? () => _select(it) : null,
                            onTap: () => openItem(c, it),
                          );
                      if (!panel) return poster(false);
                      return ValueListenableBuilder(valueListenable: _sel, builder: (_, sel, __) => poster(it == sel));
                    },
                  );
                },
              ),
            ),
          ),
          SliverToBoxAdapter(child: actorsRow(s)),
          const SliverToBoxAdapter(child: SizedBox(height: 90)),
        ],
      );
      if (!panel || items.isEmpty) return grid;
      return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(child: FocusZone(child: grid)),
        FocusZone(aside: true, child: Container(
          width: w > 1500 ? 400 : 350,
          decoration: BoxDecoration(color: kPanel, border: Border(left: BorderSide(color: kBorder))),
          child: ValueListenableBuilder(
            valueListenable: _sel,
            builder: (_, sel, __) {
              final it = sel ?? items.first;
              return _MosaicPanel(key: ValueKey(it.url), item: it);
            },
          ),
        )),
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
        final bd = backdropOf(m);
        final ov = '${m?['overview'] ?? ''}';
        final cast = castOf(m).take(8).toList();
        return ListView(padding: const EdgeInsets.fromLTRB(20, 22, 20, 90), children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: bd.isNotEmpty
                ? NetImg(bd, radius: 12, cacheWidth: 700)
                : Row(children: [
                    AspectRatio(aspectRatio: 2 / 3, child: NetImg(posterOf(item, m), radius: 10, fallbackText: item.title, cacheWidth: 300)),
                  ]),
          ),
          const SizedBox(height: 14),
          Text(titleOf(item, m), style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: kInk, height: 1.15)),
          const SizedBox(height: 6),
          Text(infoLine(item, m), style: TextStyle(fontSize: 13, color: kMuted)),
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
            Wrap(spacing: 12, runSpacing: 12, children: [for (final p in cast) CastFace(p, size: 68, showRole: true)]),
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

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    if (_built != s.showVersion) {
      _built = s.showVersion;
      _feat = featuredOf(s, widget.kind, 14);
    }
    final kind = widget.kind;
    final groups = kind == null ? const <CatTile>[] : s.categories(kind, limit: 3);
    return LayoutBuilder(builder: (context, c) {
      // hauteur réelle de la zone : l'image la remplit entièrement
      final view = c.maxHeight.isFinite ? c.maxHeight : MediaQuery.sizeOf(context).height;
      final w = c.maxWidth;
      final portrait = w < 700 || w < view * .9;
      final h = portrait ? (view * .92).clamp(560.0, 980.0) : view.clamp(420.0, 1600.0);
      return ListView(
        key: PageStorageKey('imm-${kind ?? 'home'}-${s.currentSource?['id']}'),
        padding: const EdgeInsets.only(bottom: 90),
        children: [
          if (_feat.isNotEmpty)
            FocusSection(
              id: 'scene',
              child: SizedBox(height: h.toDouble(), child: _ImmersiveStage(items: _feat, kind: kind, w: w, h: h.toDouble(), portrait: portrait)),
            )
          else
            PageTitle(pageTitleOf(kind)),
          OctoRow(title: 'Reprendre', style: CardStyle.resume, items: resumeCards(context, s, kind: kind)),
          if (kind != 'series') genresRow(context, s, 'movie'),
          if (kind != 'movie') genresRow(context, s, 'series'),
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
              for (final it in s.inGroup(kind!, g.group).take(40))
                CardData(title: it.title, image: it.logo, lib: it, fetchMeta: false, onTap: () => openItem(context, it)),
            ]),
          actorsRow(s),
        ],
      );
    });
  }
}

/// La grande image et sa bande d'affiches. Changer de titre ne redessine que cette partie : la bande garde
/// sa position et la télécommande garde sa sélection.
class _ImmersiveStage extends StatefulWidget {
  final List<Item> items;
  final String? kind;
  final double w, h;
  final bool portrait;
  const _ImmersiveStage({required this.items, required this.kind, required this.w, required this.h, required this.portrait});
  @override
  State<_ImmersiveStage> createState() => _ImmersiveStageState();
}

class _ImmersiveStageState extends State<_ImmersiveStage> {
  int _i = 0; // affiche choisie dans la bande
  int _shown = 0; // titre affiché en grand (suit après une courte pause)
  Timer? _t;

  @override
  void didUpdateWidget(_ImmersiveStage old) {
    super.didUpdateWidget(old);
    if (identical(old.items, widget.items)) return;
    // liste actualisée : on reste sur le même titre s'il est toujours là
    final url = old.items[_i].url;
    final at = widget.items.indexWhere((e) => e.url == url);
    _t?.cancel();
    _i = _shown = at < 0 ? 0 : at;
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  void _choose(int i, {bool now = false}) {
    if (i != _i) setState(() => _i = i);
    _t?.cancel();
    _t = Timer(Duration(milliseconds: now ? 0 : 220), () {
      if (!mounted) return;
      if (_shown != _i) setState(() => _shown = _i);
      _preload(_i + 1);
      _preload(_i - 1);
    });
  }

  int get _bgWidth => (widget.w * 1.4).clamp(600, 1800).toInt();

  /// Fiche et grande image des voisins chargées d'avance : passer au suivant est immédiat.
  Future<void> _preload(int i) async {
    if (i < 0 || i >= widget.items.length) return;
    final m = await AppScope.read(context).meta(widget.items[i]);
    final bd = backdropOf(m);
    if (!mounted || bd.isEmpty || (i - _i).abs() > 1) return;
    await precacheImage(netImage(bd, _bgWidth), context, onError: (_, __) {});
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final w = widget.w, portrait = widget.portrait;
    final small = !portrait && widget.h < 640; // TV 960 × 540, petite fenêtre : tout doit tenir au-dessus de la bande
    final it = widget.items[_shown];
    final left = portrait ? 18.0 : (w * .06).clamp(28.0, 90.0);
    final rowW = portrait ? 96.0 : (w / 13).clamp(100.0, 150.0);
    final stage = _Meta(
      item: it,
      builder: (m) {
        final bd = backdropOf(m);
        final poster = posterOf(it, m);
        final cast = castOf(m).take(portrait ? 5 : 7).toList();
        final ov = '${m?['overview'] ?? ''}';
        final logo = '${m?['title_logo'] ?? ''}';
        final title = titleOf(it, m);
        final ink = Colors.white;
        final bg = AnimatedSwitcher(
          duration: const Duration(milliseconds: 450),
          layoutBuilder: (cur, prev) => Stack(fit: StackFit.expand, children: [...prev, if (cur != null) cur]),
          child: KeyedSubtree(
            key: ValueKey('$bd|$poster'),
            child: bd.isNotEmpty
                ? NetImg(bd, radius: 0, alignment: const Alignment(.3, -.4), cacheWidth: _bgWidth)
                : BlurredArt(poster),
          ),
        );
        final info = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text('${it.kind == 'series' ? 'SÉRIE' : 'FILM'} · ${pageTitleOf(widget.kind).toUpperCase()}',
              style: const TextStyle(color: Color(0xFF5EE6D0), fontSize: 12.5, fontWeight: FontWeight.w800, letterSpacing: 1.6)),
          SizedBox(height: small ? 4 : 10),
          if (logo.isNotEmpty)
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: portrait ? w * .7 : 460, maxHeight: portrait ? 90 : (small ? 64 : 140)),
              child: NetImg(hires(logo, 'w780'), fit: BoxFit.contain, radius: 0, alignment: Alignment.centerLeft,
                  alt: () => Text(title, style: TextStyle(fontSize: portrait ? 36 : (small ? 34 : 56), fontWeight: FontWeight.w900, color: ink, height: 1))),
            )
          else
            Text(title, maxLines: small ? 1 : 2, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: portrait ? 36 : (small ? 34 : 58), fontWeight: FontWeight.w900, color: ink, height: 1.02, letterSpacing: -.5)),
          SizedBox(height: small ? 6 : 12),
          Text(infoLine(it, m), style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 14, fontWeight: FontWeight.w600)),
          if (ov.isNotEmpty) ...[
            SizedBox(height: small ? 4 : 10),
            Text(ov, maxLines: small ? 2 : (portrait ? 3 : 4), overflow: TextOverflow.ellipsis,
                style: TextStyle(color: const Color(0xFFDCE3EC), fontSize: 14.5, height: small ? 1.35 : 1.5)),
          ],
          SizedBox(height: small ? 8 : 16),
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
          if (cast.isNotEmpty && widget.h < 480) ...[
            // téléphone couché : pas la place pour les visages, les noms suffisent
            const SizedBox(height: 6),
            Text('Avec ${cast.map((p) => '${p['name']}').join(', ')}', maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 13)),
          ] else if (cast.isNotEmpty) ...[
            SizedBox(height: small ? 8 : 16),
            Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              const Text('Avec', style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13)),
              for (final p in cast) CastFace(p, size: portrait || small ? 48 : 56, color: Colors.white),
            ]),
          ],
        ]);
        return Stack(fit: StackFit.expand, children: [
          Positioned.fill(child: RepaintBoundary(child: bg)),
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
                colors: [kBg, kBg.withValues(alpha: kBg.a * .85), kBg.withValues(alpha: 0)],
                stops: [0, portrait ? .45 : .3, portrait ? .75 : .6],
              ),
            ),
          ),
          Positioned(
            left: left, right: portrait ? 18 : w * .4,
            bottom: rowW * 1.5 + (small ? 26 : 44),
            top: portrait ? null : (small ? 14 : 70),
            child: Align(alignment: portrait ? Alignment.bottomLeft : Alignment.centerLeft, child: SingleChildScrollView(child: info)),
          ),
        ]);
      },
    );
    // La bande est à côté de la fiche, pas dedans : elle n'est pas recréée quand le titre change.
    // Toutes les cases ont la même largeur ; la choisie grandit sans décaler ses voisines.
    final row = SizedBox(
      height: rowW * 1.5 + 14,
      child: ListView.builder(
        key: PageStorageKey('strip-${widget.kind ?? 'home'}'),
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.fromLTRB(left, 6, left, 6),
        itemExtent: rowW + 4,
        itemCount: widget.items.length,
        itemBuilder: (c, i) {
          final f = widget.items[i];
          final on = i == _i;
          return Align(
            alignment: Alignment.bottomLeft,
            child: AnimatedScale(
              scale: on ? 1 : .86,
              alignment: Alignment.bottomCenter,
              duration: const Duration(milliseconds: 160),
              child: _Poster(
                item: f, width: rowW, caption: false, selected: on, grow: false,
                onHot: portrait ? null : () => _choose(i),
                onTap: () => on ? openItem(c, f) : _choose(i, now: true),
              ),
            ),
          );
        },
      ),
    );
    return Stack(fit: StackFit.expand, children: [
      stage,
      Positioned(left: 0, right: 0, bottom: small ? 4 : 10, child: row),
    ]);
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
    if (_built == s.showVersion) return;
    _built = s.showVersion;
    _feat = featuredOf(s, widget.kind, 8);
    final pool = [
      for (final k in widget.kind == null ? const ['movie', 'series'] : [widget.kind!])
        ...s.topRated(k).where((i) => i.logo.isNotEmpty).take(5),
    ]..sort((a, b) => (double.tryParse(b.ratingStr) ?? 0).compareTo(double.tryParse(a.ratingStr) ?? 0));
    _top = pool.take(5).toList();
    _i = 0;
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    _prepare(s);
    final kind = widget.kind;
    final groups = kind == null ? const <CatTile>[] : s.categories(kind, limit: 3);
    final tonight = titlePool(s, kind, n: 40).skip(_feat.length).take(30).toList();
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth;
      final phone = UiK.of(context).phone || w < 600;
      final pad = phone ? 16.0 : (w * .03).clamp(24.0, 56.0);
      final it = _feat.isEmpty ? null : _feat[_i % _feat.length];
      final wide = w >= 1100;
      // les rangées vont d'un bord à l'autre et portent elles-mêmes la marge : la première affiche a la place
      // de grandir quand elle est choisie, et toutes les rubriques commencent au même endroit
      Widget inset(Widget child) => Padding(padding: EdgeInsets.symmetric(horizontal: pad), child: child);
      final u = UiK.of(context);
      return UiK(k: u.k, phone: u.phone, inset: pad, child: ListView(
        key: PageStorageKey('mag-${kind ?? 'home'}-${s.currentSource?['id']}'),
        padding: EdgeInsets.only(top: phone ? 56 : 22, bottom: 90),
        children: [
          inset(Text(pageTitleOf(kind).toUpperCase(),
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 2, color: kAccent))),
          const SizedBox(height: 4),
          inset(Container(height: 2, color: kInk)),
          const SizedBox(height: 18),
          if (it != null)
            FocusSection(id: 'une', child: inset(wide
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
                  ]))),
          if (it != null) _castOfFeature(it, phone, pad),
          Padding(
            padding: EdgeInsets.fromLTRB(pad, 8, pad, 0),
            child: Divider(color: kBorder, height: 1),
          ),
          _magRow(context, 'À voir ce soir', tonight, phone, pad),
          if (kind != 'series') genresRow(context, s, 'movie'),
          if (kind != 'movie') genresRow(context, s, 'series'),
          OctoRow(title: 'Reprendre', style: CardStyle.resume, items: resumeCards(context, s, kind: kind)),
          ...localRows(context, s, only: kind),
          for (final g in groups)
            _magRow(context, g.name, s.inGroup(kind!, g.group).take(30).toList(), phone, pad,
                onMore: () => openCategory(context, g)),
          actorsRow(s),
        ],
      ));
    });
  }

  Widget _feature(BuildContext context, AppState s, Item it, double w, bool phone) {
    // pas de clé par titre : les flèches « précédent / suivant » gardent la sélection de la télécommande
    return _Meta(
      item: it,
      builder: (m) {
        final ov = '${m?['overview'] ?? ''}';
        final cast = castOf(m).take(3).map((p) => '${p['name']}').join(', ');
        final g = (m?['genres'] as List?) ?? const [];
        final text = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text('À LA UNE · ${(g.isNotEmpty ? '${g.first}' : prettyGroup(it.group)).toUpperCase()}',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.6, color: kAccent)),
          const SizedBox(height: 8),
          Text(titleOf(it, m), maxLines: 3, overflow: TextOverflow.ellipsis, style: serif(phone ? 32 : 46, height: 1.05)),
          if (ov.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(ov, maxLines: phone ? 4 : 5, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 15, height: 1.6, color: kSoft)),
          ],
          const SizedBox(height: 10),
          Text([infoLine(it, m), if (cast.isNotEmpty) 'Avec $cast'].join(' · '),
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
        final poster = AspectRatio(aspectRatio: 2 / 3, child: NetImg(posterOf(it, m), radius: 3, fallbackText: it.title, cacheWidth: 500));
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

  Widget _castOfFeature(Item it, bool phone, double pad) => _Meta(
        key: ValueKey('cast-${it.url}'),
        item: it,
        builder: (m) {
          final cast = castOf(m).take(12).toList();
          if (cast.isEmpty) return const SizedBox(height: 18);
          final size = phone ? 76.0 : 92.0;
          return FocusSection(id: 'casting', child: Padding(
            padding: const EdgeInsets.only(top: 22, bottom: 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(padding: EdgeInsets.symmetric(horizontal: pad), child: Text('Le casting', style: serif(22))),
              const SizedBox(height: 10),
              SizedBox(
                height: size * 1.25 + 52,
                child: ListView.separated(
                  key: PageStorageKey('cast-${it.url}'),
                  scrollDirection: Axis.horizontal,
                  padding: EdgeInsets.symmetric(horizontal: pad),
                  clipBehavior: Clip.none,
                  itemCount: cast.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 14),
                  itemBuilder: (_, i) => CastFace(cast[i], size: size, rect: true, showRole: true),
                ),
              ),
            ]),
          ));
        },
      );

  Widget _magRow(BuildContext context, String title, List<Item> items, bool phone, double pad, {VoidCallback? onMore}) {
    if (items.isEmpty) return const SizedBox.shrink();
    final pw = phone ? 104.0 : 138.0;
    return FocusSection(id: 'mag-$title', child: Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: EdgeInsets.symmetric(horizontal: pad), child: InkWell(
          onTap: onMore,
          canRequestFocus: false,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Flexible(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: serif(22))),
            if (onMore != null) Icon(Icons.chevron_right, color: kAccent),
          ]),
        )),
        const SizedBox(height: 10),
        SizedBox(
          height: pw * 1.5 + 34,
          child: ListView.separated(
            key: PageStorageKey('mag-$title'),
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: pad),
            clipBehavior: Clip.none, // le cadre de la case choisie dépasse un peu en haut
            itemCount: items.length + (onMore == null ? 0 : 1),
            separatorBuilder: (_, __) => const SizedBox(width: 14),
            itemBuilder: (c, i) => i < items.length
                ? _Poster(item: items[i], width: pw, radius: 3, onTap: () => openItem(c, items[i]))
                : MoreCard(size: Size(pw, pw * 1.5), radius: 3, onTap: onMore!),
          ),
        ),
      ]),
    ));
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
