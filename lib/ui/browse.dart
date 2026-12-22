// Parcourir : chaînes / films / séries par pays et catégories + Ma liste.
import 'package:material_ui/material_ui.dart';

import '../core/countries.dart';
import '../core/models.dart';
import '../core/store.dart';
import '../core/text.dart';
import 'focus_scroll.dart';
import 'nav.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';
import 'tv_field.dart';

class BrowseView extends StatefulWidget {
  final String kind;
  final String? initialGroup;
  final bool compact;
  final bool local; // bibliothèque Jellyfin (locale) au lieu de la liste IPTV
  const BrowseView({super.key, required this.kind, this.initialGroup, this.compact = false, this.local = false});
  @override
  State<BrowseView> createState() => _BrowseViewState();
}

class _BrowseViewState extends State<BrowseView> {
  String _country = '*';
  String _group = '*';
  String _q = '';
  final _filterC = TextEditingController();
  int _sort = 0; // indice dans _sortLabels
  static const _sortLabels = ['Ordre du fournisseur', 'A → Z', 'Récemment ajoutés', 'Mieux notés'];

  @override
  void initState() {
    super.initState();
    if (widget.initialGroup != null) _group = widget.initialGroup!;
  }

  @override
  void dispose() {
    _filterC.dispose();
    super.dispose();
  }

  // Recalculé seulement quand la liste, un filtre ou le tri change (et non à chaque reconstruction de la page).
  (int, String, String, String, int)? _key;
  List<Item> _res = const [];
  int _built = -1;
  final Map<String, int> _countryCounts = {};
  List<String> _countries = const [];
  String? _groupsOf;
  List<String> _groups = const [];

  List<Item> _filtered(AppState s) {
    final key = (s.libVersion, _country, _group, _q, _sort);
    if (_key != key) {
      _key = key;
      _res = _compute(s);
    }
    return _res;
  }

  /// Pays et catégories proposés.
  void _prepare(AppState s, List<Item> pool) {
    if (_built != s.libVersion) {
      _built = s.libVersion;
      _groupsOf = null;
      _countryCounts.clear();
      for (final i in pool) {
        _countryCounts[i.country] = (_countryCounts[i.country] ?? 0) + 1;
      }
      _countries = _countryCounts.keys.toList()
        ..sort((a, b) => a == 'ZZ' ? 1 : (b == 'ZZ' ? -1 : norm(countryName(a)).compareTo(norm(countryName(b)))));
    }
    if (_groupsOf == _country) return;
    _groupsOf = _country;
    final seen = <String>{for (final i in pool) if (_country == '*' || i.country == _country) ...(widget.local ? i.groups : s.shownGroups(i))};
    // la catégorie par laquelle on est entré vient en tête : elle est visible tout de suite
    final first = widget.initialGroup;
    _groups = [if (first != null && seen.remove(first)) first, ...seen];
  }

  List<Item> _compute(AppState s) {
    final kind = widget.kind;
    // déjà triées à la préparation de la liste : rien à retrier pour « Tout »
    final ready = !widget.local && kind != 'live' && _group == '*' && _sort >= 2;
    var res = _group != '*'
        ? s.inGroup(kind, _group, local: widget.local)
        : ready
            ? (_sort == 2 ? s.newestFirst(kind) : s.topRated(kind))
            : (widget.local ? s.localByKind : s.byKind)[kind] ?? const <Item>[];
    if (_country != '*') res = res.where((i) => i.country == _country).toList();
    if (_q.isNotEmpty) {
      final terms = norm(_q).split(whitespaceRe).where((e) => e.isNotEmpty).toList();
      res = res.where((i) => terms.every(i.q.contains)).toList();
    }
    if (_sort == 1) {
      res = sortedByTitle(res);
    } else if (ready) {
      return res;
    } else if (_sort == 2) {
      res = List.of(res)..sort((a, b) => b.addedInt.compareTo(a.addedInt));
    } else if (_sort == 3) {
      res = List.of(res)..sort((a, b) => (double.tryParse(b.ratingStr) ?? 0).compareTo(double.tryParse(a.ratingStr) ?? 0));
    }
    return res;
  }

  Widget _chips<T>(String id, List<(T, String)> values, T selected, void Function(T) onSel) {
    final pad = isWide(context) ? 32.0 : 16.0;
    return SizedBox(
      height: 44,
      child: ListView.separated(
        key: PageStorageKey('chips-$id'),
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: pad),
        itemCount: values.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (c, i) {
          final (v, label) = values[i];
          final sel = v == selected;
          return OptChip(
            label: Text(label),
            selected: sel,
            showCheckmark: false,
            onSelected: (_) => onSel(v),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final pool = (widget.local ? s.localByKind : s.byKind)[widget.kind] ?? [];
    _prepare(s, pool);
    final countryCounts = _countryCounts, countries = _countries, groups = _groups;
    if (_group != '*' && !groups.contains(_group)) _group = '*';
    final res = _filtered(s);
    final wide = isWide(context);
    final pad = wide ? 32.0 : 16.0;
    final live = widget.kind == 'live';
    final cardW = live ? ChannelCard.width(context) : PosterCard.width(context);
    final cardH = live ? cardW * .6 + 48 : cardW * 1.5 + 50;

    return Column(children: [
      Padding(
        padding: EdgeInsets.fromLTRB(pad, 14, pad, 8),
        child: Row(children: [
          if (!widget.compact)
            Text({'live': 'Chaînes TV', 'movie': 'Films', 'series': 'Séries'}[widget.kind]!,
                style: TextStyle(fontSize: 24 * uiScale(context), fontWeight: FontWeight.w800)),
          const SizedBox(width: 10),
          Text('${res.length} ${live ? 'chaînes' : 'titres'}', style: TextStyle(color: kMuted)),
          const Spacer(),
          SizedBox(
            width: wide ? 260 : 150,
            child: TvTextField(
              controller: _filterC,
              hint: 'Filtrer…',
              prefixIcon: const Icon(Icons.search),
              onChanged: (v) => setState(() => _q = v.trim()),
            ),
          ),
          if (!live)
            PopupMenuButton<int>(
              tooltip: 'Trier',
              icon: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.sort),
                if (wide) ...[const SizedBox(width: 8), Text(_sortLabels[_sort])],
              ]),
              initialValue: _sort,
              onSelected: (v) => setState(() => _sort = v),
              itemBuilder: (_) => [for (final (i, l) in _sortLabels.indexed) PopupMenuItem(value: i, child: Text(l))],
            ),
        ]),
      ),
      if (countries.length > 1)
        _chips<String>('pays', [
          ('*', '🌍 Tous les pays'),
          for (final c in countries) (c, '${countryName(c)}  ${countryCounts[c]}'),
        ], _country, (v) => setState(() {
              _country = v;
              _group = '*';
            })),
      const SizedBox(height: 6),
      _chips<String>('categories', [
        ('*', 'Toutes les catégories'),
        for (final g in groups) (g, prettyGroup(g)),
      ], _group, (v) => setState(() => _group = v)),
      const SizedBox(height: 8),
      Expanded(
        child: res.isEmpty
            ? Center(child: Text(pool.isEmpty ? 'Rien ici pour le moment.' : 'Aucun résultat.', style: TextStyle(color: kMuted)))
            : FocusFirst(child: GridView.builder(
                padding: EdgeInsets.fromLTRB(pad, 8, pad, 70),
                gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: cardW + 14,
                  mainAxisExtent: cardH,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 14,
                ),
                itemCount: res.length,
                itemBuilder: (c, i) {
                  final it = res[i];
                  return Center(
                    child: live
                        ? ChannelCard(item: it, fav: s.isFav(it.url), onTap: () => openItem(c, it, playlist: res))
                        : PosterCard(item: it, fav: s.isFav(it.url), onTap: () => openItem(c, it)),
                  );
                },
              )),
      ),
    ]);
  }
}

class FavoritesView extends StatelessWidget {
  const FavoritesView({super.key});
  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final favs = [for (final u in s.favorites) if (s.byUrl[u] case final it?) it]..sort((a, b) => a.title.compareTo(b.title));
    if (favs.isEmpty) {
      return Center(
        child: Padding(
          padding: EdgeInsets.all(30),
          child: Text('Votre liste est vide.\nAjoutez des chaînes, films ou séries avec « Ma liste ».',
              textAlign: TextAlign.center, style: TextStyle(color: kMuted, fontSize: 15)),
        ),
      );
    }
    final live = favs.where((i) => i.kind == 'live').toList();
    final movies = favs.where((i) => i.kind == 'movie').toList();
    final series = favs.where((i) => i.kind == 'series').toList();
    final pw = PosterCard.width(context), cw = ChannelCard.width(context);
    return ListView(padding: const EdgeInsets.only(bottom: 70), children: [
      if (live.isNotEmpty)
        Section(
          title: 'Chaînes TV', height: cw * .6 + 48, count: live.length,
          itemBuilder: (c, i) => ChannelCard(item: live[i], onTap: () => openItem(c, live[i], playlist: live)),
        ),
      if (movies.isNotEmpty)
        Section(
          title: 'Films', height: pw * 1.5 + 46, count: movies.length,
          itemBuilder: (c, i) => PosterCard(item: movies[i], onTap: () => openItem(c, movies[i])),
        ),
      if (series.isNotEmpty)
        Section(
          title: 'Séries', height: pw * 1.5 + 46, count: series.length,
          itemBuilder: (c, i) => PosterCard(item: series[i], onTap: () => openItem(c, series[i])),
        ),
    ]);
  }
}
