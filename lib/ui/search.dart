// Recherche : champ en haut, « Les plus recherchés » (TMDB) puis résultats (chaînes, films, séries, acteurs).
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/meta.dart';
import '../core/models.dart';
import 'nav.dart';
import 'octo.dart';
import 'pages.dart';
import 'scope.dart';
import 'theme.dart';
import 'tv_field.dart';

/// [scope] : 'all' (tout), 'movie', 'series', 'live' ou 'local' (Jellyfin).
class SearchView extends StatefulWidget {
  final bool collapsed;
  final String scope;
  final bool autofocus;
  const SearchView({super.key, this.collapsed = false, this.scope = 'all', this.autofocus = false});
  @override
  State<SearchView> createState() => _SearchViewState();
}

class _SearchViewState extends State<SearchView> {
  String _q = '';
  Timer? _deb;
  List<Map<String, dynamic>> _people = [];
  int _token = 0;

  void _changed(String v) {
    _deb?.cancel();
    _deb = Timer(const Duration(milliseconds: 350), () async {
      if (!mounted) return;
      setState(() => _q = v.trim());
      final s = AppScope.read(context);
      final t = ++_token;
      if (s.tmdbKey.isNotEmpty && _q.length >= 3) {
        try {
          final res = await Tmdb(s.tmdbKey, s.lang).searchPerson(_q);
          if (!mounted || t != _token) return;
          setState(() => _people = res
              .where((p) => p['known_for_department'] == 'Acting' && p['profile_path'] != null)
              .take(30)
              .toList());
        } catch (_) {}
      } else {
        setState(() => _people = []);
      }
    });
  }

  final _searchC = TextEditingController();

  @override
  void dispose() {
    _deb?.cancel();
    _searchC.dispose();
    super.dispose();
  }

  String get _title => const {
        'movie': 'Rechercher un film',
        'series': 'Rechercher une série',
        'local': 'Rechercher dans Jellyfin',
        'live': 'Rechercher une chaîne',
      }[widget.scope] ??
      'Recherche';

  List<CardData> _items(BuildContext c, List<Item> l) =>
      [for (final it in l) CardData(title: it.title, image: it.logo, lib: it, fetchMeta: false, onTap: () => openItem(c, it))];

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final u = UiK.of(context);
    final field = SizedBox(
      width: u.phone ? double.infinity : 440,
      child: TvTextField(
        controller: _searchC,
        hint: const {
              'movie': 'Titre, acteur ou année (ex. 2024)…',
              'series': 'Titre, acteur ou année (ex. 2024)…',
              'local': 'Dans Jellyfin : titre, acteur ou année…',
              'live': 'Nom de la chaîne…',
            }[widget.scope] ??
            'Film, série, chaîne, acteur ou année…',
        label: 'Recherche',
        autofocus: widget.autofocus,
        prefixIcon: const Icon(Icons.search),
        action: TextInputAction.search,
        onChanged: _changed,
      ),
    );
    final header = u.phone
        ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            PageTitle(_title, top: 16),
            Padding(padding: const EdgeInsets.symmetric(horizontal: 14), child: field),
          ])
        : PageTitle(_title, top: widget.collapsed ? 96 : 38, right: field);

    final children = <Widget>[SafeArea(bottom: false, child: header)];
    if (_q.length < 2) {
      children.addAll([
        AsyncRow(
          title: 'Films', style: CardStyle.posterBig, listName: 'trend3-movie',
          compute: (k, l) => tmdbTrending(k, l, 'movie'),
          toCards: (c, res) => matchCards(c, s, res, CardStyle.posterBig, onlyAvailable: false),
        ),
        AsyncRow(
          title: 'Séries', style: CardStyle.posterBig, listName: 'trend3-tv',
          compute: (k, l) => tmdbTrending(k, l, 'tv'),
          toCards: (c, res) => matchCards(c, s, res, CardStyle.posterBig, onlyAvailable: false),
        ),
        actorsRow(s),
      ]);
    } else {
      final sc = widget.scope;
      bool want(String k) => sc == 'all' || sc == k;
      final live = want('live') ? s.search(_q, 'live') : const <Item>[];
      final movies = want('movie') ? s.search(_q, 'movie') : const <Item>[];
      final series = want('series') ? s.search(_q, 'series') : const <Item>[];
      // Jellyfin (local) : toujours proposé avec les films et séries, bien séparé de l'IPTV
      final lm = sc == 'live' ? const <Item>[] : (sc == 'series' ? const <Item>[] : s.search(_q, 'movie', local: true));
      final ls = sc == 'live' ? const <Item>[] : (sc == 'movie' ? const <Item>[] : s.search(_q, 'series', local: true));
      final people = sc == 'live' ? const <Map<String, dynamic>>[] : _people;
      children.addAll([
        if (lm.isNotEmpty) OctoRow(title: '🏠 Local · Films (Jellyfin)  (${lm.length})', style: CardStyle.posterSm, items: _items(context, lm)),
        if (ls.isNotEmpty) OctoRow(title: '🏠 Local · Séries (Jellyfin)  (${ls.length})', style: CardStyle.posterSm, items: _items(context, ls)),
        OctoRow(title: 'Chaînes TV  (${live.length})', style: CardStyle.wide, items: [
          for (final ch in live)
            CardData(title: ch.title, overlay: ch.title, image: ch.logo, logoMode: true,
                onTap: () => openItem(context, ch, playlist: live)),
        ]),
        OctoRow(title: 'Films en streaming  (${movies.length})', style: CardStyle.posterSm, items: _items(context, movies)),
        OctoRow(title: 'Séries en streaming  (${series.length})', style: CardStyle.posterSm, items: _items(context, series)),
        // un acteur ouvre sa fiche : tous ses films et séries disponibles (streaming et Jellyfin) y sont marqués
        OctoRow(title: 'Acteurs', style: CardStyle.actor, items: [
          for (final p in people)
            CardData(
              title: '${p['name']}', image: tmdbImg(p['profile_path'], 'w185'),
              onTap: () => openPerson(context, name: '${p['name']}', id: (p['id'] as num?)?.toInt(),
                  photo: tmdbImg(p['profile_path'], 'w185')),
            ),
        ]),
        if (live.isEmpty && movies.isEmpty && series.isEmpty && lm.isEmpty && ls.isEmpty && people.isEmpty)
          Padding(
            padding: EdgeInsets.all(40),
            child: Center(child: Text('Aucun résultat dans votre liste.', style: TextStyle(color: kMuted))),
          ),
      ]);
    }
    return ListView(padding: const EdgeInsets.only(bottom: 90), children: children);
  }
}


/// Loupe en haut d'une rubrique : ouvre la recherche limitée à cette rubrique.
class SearchEntry extends StatelessWidget {
  final String scope;
  const SearchEntry({super.key, this.scope = 'all'});

  @override
  Widget build(BuildContext context) {
    final u = UiK.of(context);
    final label = const {
          'movie': 'Rechercher un film : titre, acteur, année…',
          'series': 'Rechercher une série : titre, acteur, année…',
          'local': 'Rechercher dans Jellyfin : titre, acteur, année…',
          'live': 'Rechercher une chaîne…',
        }[scope] ??
        'Rechercher un film, une série, un acteur, une année…';
    return Padding(
      padding: EdgeInsets.fromLTRB(u.phone ? 16 : 34, 6, u.phone ? 16 : 30, 10),
      child: Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => Scaffold(
                    appBar: AppBar(),
                    body: SearchView(scope: scope, autofocus: true),
                  ))),
          icon: const Icon(Icons.search, size: 24),
          label: Text(label),
        ),
      ),
    );
  }
}
