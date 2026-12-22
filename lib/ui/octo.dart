// Cases et rangées façon OCTO+ (mêmes formats que la version Windows 2.6).
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../core/imgcache.dart';
import '../core/meta.dart';
import '../core/models.dart';
import '../core/text.dart';
import 'focus_scroll.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

enum CardStyle { resume, land, wide, tile, tileBig, big, provider, posterBig, posterSm, coeur, studio, actor }

/// Taille de l'image de chaque case (à l'échelle 1).
Size _base(CardStyle s) => switch (s) {
      CardStyle.resume => const Size(270, 152),
      CardStyle.land => const Size(270, 152),
      CardStyle.wide => const Size(222, 125),
      CardStyle.tile => const Size(143, 80),
      CardStyle.tileBig => const Size(262, 148),
      CardStyle.big => const Size(466, 316),
      CardStyle.provider => const Size(135, 135),
      CardStyle.posterBig => const Size(216, 324),
      CardStyle.posterSm => const Size(134, 201),
      CardStyle.coeur => const Size(400, 475),
      CardStyle.studio => const Size(185, 103),
      CardStyle.actor => const Size(136, 136),
    };

Size cardImageSize(CardStyle s, double k) {
  final b = _base(s);
  return Size(b.width * k, b.height * k);
}

/// Ajuste légèrement l'échelle (±30 % au plus) pour qu'un nombre entier de cases tienne pile dans la largeur.
double fitRowK(CardStyle s, double k, double avail, double gap, int count) {
  final cw = _base(s).width * k;
  if (!avail.isFinite || avail <= 0 || cw <= 0) return k;
  final x = (avail + gap) / (cw + gap);
  var best = k, score = double.infinity, bestN = 1;
  for (final n in {max(1, x.floor()), max(1, x.floor()) + 1}) {
    final ratio = ((avail - (n - 1) * gap) / n) / cw;
    final sc = (log(ratio)).abs();
    if (ratio > 0 && sc < score) {
      score = sc;
      best = k * ratio;
      bestN = n;
    }
  }
  if (count < bestN) return k; // rangée courte : taille normale, alignée à gauche
  return best.clamp(k * .7, k * 1.3);
}

/// Hauteur de la case avec le texte éventuel en dessous.
double cardHeight(CardStyle s, double k) {
  final h = cardImageSize(s, k).height;
  if (s == CardStyle.wide) return h + 8 + 40 * clampK(k, .8, 1.2);
  if (s == CardStyle.actor) return h + 8 + 38 * clampK(k, .8, 1.2);
  return h;
}

const _tileColors = [0xFF3B5BDB, 0xFF0B7285, 0xFF5F3DC4, 0xFFC2255C, 0xFFE67700, 0xFF2B8A3E, 0xFF862E9C, 0xFF1864AB,
  0xFFA61E4D, 0xFF5C940D, 0xFF364FC7, 0xFFD9480F];

Color tileColor(String name) => Color(_tileColors[name.codeUnits.fold<int>(0, (a, b) => a + b) % _tileColors.length]);

const _catEmoji = [('sport', '⚽'), ('foot', '⚽'), ('info', '📰'), ('news', '📰'), ('cin', '🎬'), ('film', '🎬'),
  ('movie', '🎬'), ('music', '🎵'), ('musique', '🎵'), ('enfant', '🧸'), ('jeunesse', '🧸'), ('kid', '🧸'),
  ('dessin', '🧸'), ('docu', '🌍'), ('decouverte', '🌍'), ('religi', '🕊'), ('seri', '📺'), ('divert', '🎭'),
  ('general', '📺'), ('regional', '🏘'), ('local', '🏘'), ('premium', '💎'), ('canal', '💎'), ('adult', '🔞'),
  ('cuisine', '🍳'), ('4k', '✨'), ('uhd', '✨'), ('radio', '📻'), ('anim', '🧸'), ('action', '💥'), ('comedie', '😄'),
  ('horreur', '👻'), ('drame', '🎭'), ('crime', '🕵'), ('aventure', '🧭'), ('science', '🚀'), ('romance', '💕')];

String catEmoji(String name) {
  final n = norm(name);
  for (final (k, e) in _catEmoji) {
    if (n.contains(k)) return e;
  }
  return '📺';
}

/// Données d'une case.
class CardData {
  final String title;
  final String image;
  final String sub;
  final String badge;
  final String remain;
  final String overlay;
  final String time;
  final double progress;
  final bool unavailable;
  final bool logoMode;
  final Item? lib;
  final bool fetchMeta;
  final int c1, c2;
  final VoidCallback onTap;
  const CardData({required this.title, this.image = '', this.sub = '', this.badge = '', this.remain = '',
      this.overlay = '', this.time = '', this.progress = 0, this.unavailable = false, this.logoMode = false,
      this.lib, this.fetchMeta = true, this.c1 = 0, this.c2 = 0, required this.onTap});
}

/// Recharge une case quand la fiche (fond, logo-titre, genre) arrive.
class MetaBuilder extends StatefulWidget {
  final Item? item;
  final Widget Function(Map<String, dynamic>? m) builder;
  const MetaBuilder({super.key, required this.item, required this.builder});
  @override
  State<MetaBuilder> createState() => _MetaBuilderState();
}

class _MetaBuilderState extends State<MetaBuilder> {
  Map<String, dynamic>? _m;
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(MetaBuilder old) {
    super.didUpdateWidget(old);
    if (old.item?.url != widget.item?.url) _load();
  }

  void _load() {
    final it = widget.item;
    if (it == null || (it.kind != 'movie' && it.kind != 'series')) {
      _m = null;
      return;
    }
    final s = AppScope.read(context);
    _m = s.metaNow(it);
    if (_m == null) {
      s.meta(it).then((m) {
        // la sélection a pu changer entre-temps : on ignore la fiche d'un autre titre
        if (mounted && m != null && widget.item?.url == it.url) setState(() => _m = m);
      });
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(_m);
}

/// Logo-titre TMDB si disponible, sinon le titre en texte.
Widget titleOrLogo(String logo, String title, {required double maxW, required double maxH, double font = 18,
    Alignment align = Alignment.bottomLeft, TextAlign textAlign = TextAlign.left}) {
  final text = Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: textAlign,
      style: TextStyle(fontSize: font, fontWeight: FontWeight.w900, color: Colors.white, height: 1.1,
          shadows: const [Shadow(blurRadius: 8, color: Colors.black54)]));
  if (logo.isEmpty) return text;
  return ConstrainedBox(
    constraints: BoxConstraints(maxWidth: maxW, maxHeight: maxH),
    child: Image(image: ResizeImage.resizeIfNeeded((maxW * 2).clamp(200, 900).toInt(), null, DiskImage(logo)),
        fit: BoxFit.contain, alignment: align, filterQuality: FilterQuality.medium,
        errorBuilder: (_, __, ___) => text,
        loadingBuilder: (c, child, p) => p == null ? child : const SizedBox()),
  );
}

Widget _redPill(String t) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: kRed, borderRadius: BorderRadius.circular(8)),
      child: Text(t, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 11.5)),
    );

Widget _outlinePill(String t, double k) => Container(
      padding: EdgeInsets.symmetric(horizontal: 12 * clampK(k, .8, 1.3), vertical: 4),
      decoration: BoxDecoration(
          color: Colors.black38, borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white.withValues(alpha: .8), width: 1.3)),
      child: Text(t, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 11 * clampK(k, .85, 1.3))),
    );

Widget _bottomShade([double from = .45, int alpha = 0xCC]) => DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
            stops: [from, 1], colors: [Colors.transparent, Color.fromARGB(alpha, 0, 0, 0)]),
      ),
    );

/// Une case.
class OctoCard extends StatelessWidget {
  final CardStyle style;
  final CardData d;
  final double k;
  final bool autofocus;
  const OctoCard({super.key, required this.style, required this.d, required this.k, this.autofocus = false});

  double get _radius => switch (style) {
        CardStyle.big => kRound(20),
        CardStyle.coeur => kRound(22),
        CardStyle.provider => kRound(14),
        _ => kRound(12),
      };

  @override
  Widget build(BuildContext context) {
    final sz = cardImageSize(style, k);
    final needsMeta = d.lib != null && d.fetchMeta &&
        const {CardStyle.resume, CardStyle.land, CardStyle.big, CardStyle.coeur, CardStyle.posterBig, CardStyle.posterSm}
            .contains(style);
    Widget body(Map<String, dynamic>? m) => _body(context, sz, m);
    return SizedBox(
      width: sz.width,
      height: cardHeight(style, k),
      child: FocusTile(
        autofocus: autofocus,
        radius: style == CardStyle.actor ? sz.width : _radius,
        onTap: d.onTap,
        builder: (on) => Stack(clipBehavior: Clip.none, children: [
          needsMeta ? MetaBuilder(item: d.lib, builder: body) : body(null),
          if (on)
            Positioned(
              left: 0, top: 0, width: sz.width, height: sz.height,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: style == CardStyle.actor ? BoxShape.circle : BoxShape.rectangle,
                    borderRadius: style == CardStyle.actor ? null : BorderRadius.circular(_radius),
                    border: Border.all(color: kFrame, width: 3),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }

  double get _dpr => 2.0;

  Widget _img(String url, Size sz, {BoxFit fit = BoxFit.cover, String fallback = '', Widget Function()? alt}) => SizedBox(
        width: sz.width,
        height: sz.height,
        child: NetImg(url, fallbackText: fallback, fit: fit, radius: _radius, alt: alt,
            cacheWidth: (sz.width * _dpr).clamp(120, 1000).toInt()),
      );

  /// Affiche TMDB quand l'image fournie par le fournisseur est absente ou ne se charge pas.
  Widget Function()? _posterAlt(Size sz, String title) {
    final lib = d.lib;
    if (lib == null) return null;
    return () => MetaBuilder(
          item: lib,
          builder: (m) {
            final p = '${m?['poster'] ?? ''}';
            final b = '${m?['backdrop'] ?? ''}';
            final wide = sz.width > sz.height;
            final u = wide ? (b.isNotEmpty ? hires(b, 'w780') : p) : (p.isNotEmpty ? hires(p, 'w500') : b);
            if (u.isEmpty) return _titlePh(title);
            return NetImg(u, fallbackText: title, radius: _radius, cacheWidth: (sz.width * _dpr).clamp(120, 1000).toInt());
          },
        );
  }

  Widget _titlePh(String title) => Container(
        decoration: BoxDecoration(color: kCard, borderRadius: BorderRadius.circular(_radius)),
        alignment: Alignment.center,
        padding: const EdgeInsets.all(10),
        child: Text(title, textAlign: TextAlign.center, maxLines: 4, overflow: TextOverflow.ellipsis,
            style: TextStyle(color: kMuted, fontWeight: FontWeight.w700, fontSize: 13)),
      );

  Widget _body(BuildContext context, Size sz, Map<String, dynamic>? m) {
    final logo = '${m?['title_logo'] ?? ''}';
    final backdrop = '${m?['backdrop'] ?? ''}';
    final poster = '${m?['poster'] ?? ''}';
    final genre = ((m?['genres'] as List?) ?? []).isNotEmpty ? '${(m!['genres'] as List).first}' : '';
    final title = '${m?['title'] ?? ''}'.isNotEmpty ? '${m!['title']}' : d.title;
    final f = clampK(k, .75, 1.4);
    switch (style) {
      case CardStyle.resume:
      case CardStyle.land:
        final img = backdrop.isNotEmpty ? hires(backdrop, 'w780') : d.image;
        return ClipRRect(
          borderRadius: BorderRadius.circular(_radius),
          child: SizedBox(
            width: sz.width, height: sz.height,
            child: Stack(fit: StackFit.expand, children: [
              _img(img, sz, fallback: title, alt: m == null ? _posterAlt(sz, title) : null),
              _bottomShade(.45),
              if (style == CardStyle.land)
                Positioned(
                  left: 14 * f, bottom: 12 * f,
                  child: titleOrLogo(logo, title, maxW: sz.width * .62, maxH: sz.height * .42, font: 15 * f),
                ),
              if (style == CardStyle.resume)
                Positioned(
                  left: 12 * f, right: 12 * f, bottom: 11 * f,
                  child: Row(children: [
                    Icon(Icons.play_arrow_rounded, color: Colors.white, size: 20 * f),
                    const SizedBox(width: 6),
                    SizedBox(
                      width: 64 * f,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(
                            value: clampK(d.progress, 0, 1), minHeight: 5, color: Colors.white, backgroundColor: Colors.white24),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(d.remain, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12 * f, color: Colors.white)),
                    ),
                  ]),
                ),
              if (d.unavailable) Positioned(top: 8, left: 0, right: 0, child: Center(child: _redPill('Indisponible'))),
            ]),
          ),
        );
      case CardStyle.big:
        final img = backdrop.isNotEmpty ? hires(backdrop, 'w1280') : d.image;
        final sub = genre.isNotEmpty ? '${d.lib?.kind == 'series' ? 'Séries' : 'Films'} · $genre' : d.sub;
        return ClipRRect(
          borderRadius: BorderRadius.circular(_radius),
          child: SizedBox(
            width: sz.width, height: sz.height,
            child: Stack(fit: StackFit.expand, children: [
              _img(img, sz, fallback: title, alt: m == null ? _posterAlt(sz, title) : null),
              _bottomShade(.35, 0xEB),
              Positioned(
                left: 24 * f, right: 24 * f, bottom: 20 * f,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  if (d.badge.isNotEmpty) ...[_outlinePill(d.badge, k), SizedBox(height: 10 * f)],
                  titleOrLogo(logo, title, maxW: sz.width * .55, maxH: 84 * f, font: 22 * f),
                  if (sub.isNotEmpty) ...[
                    SizedBox(height: 8 * f),
                    Text(sub, style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5 * f, color: const Color(0xFFD9DCE4))),
                  ],
                ]),
              ),
            ]),
          ),
        );
      case CardStyle.coeur:
        final img = d.image.isNotEmpty ? d.image : (poster.isNotEmpty ? hires(poster, 'w780') : (d.lib?.logo ?? ''));
        final sub = genre.isNotEmpty ? '${d.lib?.kind == 'series' ? 'Séries' : 'Films'} · $genre' : d.sub;
        return ClipRRect(
          borderRadius: BorderRadius.circular(_radius),
          child: SizedBox(
            width: sz.width, height: sz.height,
            child: Stack(fit: StackFit.expand, children: [
              _img(img, sz, fallback: title, alt: m == null ? _posterAlt(sz, title) : null),
              _bottomShade(.5, 0xE0),
              Positioned(
                left: 24 * f, right: 24 * f, bottom: 22 * f,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  titleOrLogo(logo, title, maxW: sz.width * .62, maxH: 96 * f, font: 22 * f),
                  if (sub.isNotEmpty) ...[
                    SizedBox(height: 10 * f),
                    Text(sub, style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5 * f, color: const Color(0xFFD9DCE4))),
                  ],
                ]),
              ),
            ]),
          ),
        );
      case CardStyle.posterBig:
      case CardStyle.posterSm:
        final img = d.image.isNotEmpty ? d.image : (poster.isNotEmpty ? hires(poster, 'w500') : (d.lib?.logo ?? ''));
        final alt = m == null ? _posterAlt(sz, title) : null;
        return SizedBox(
          width: sz.width, height: sz.height,
          child: Stack(fit: StackFit.expand, children: [
            _img(img, sz, fallback: title, alt: alt),
            if (img.isEmpty && alt == null)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Text(title, textAlign: TextAlign.center, maxLines: 4,
                      style: TextStyle(color: kMuted, fontWeight: FontWeight.w700, fontSize: 13 * f)),
                ),
              ),
            if (d.unavailable) Positioned(bottom: 10, left: 0, right: 0, child: Center(child: _redPill('Indisponible'))),
          ]),
        );
      case CardStyle.provider:
        return Container(
          width: sz.width, height: sz.height,
          decoration: BoxDecoration(
            color: kCard2,
            borderRadius: BorderRadius.circular(_radius),
            border: Border.all(color: Colors.white.withValues(alpha: .2)),
          ),
          clipBehavior: Clip.antiAlias,
          child: d.image.isNotEmpty
              ? NetImg(d.image, radius: 0, fallbackText: d.title)
              : Center(
                  child: Text(d.title, textAlign: TextAlign.center,
                      style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15 * f, color: Colors.white))),
        );
      case CardStyle.studio:
        final dark = Color(d.c1).computeLuminance() > .6;
        return Container(
          width: sz.width, height: sz.height,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(_radius),
            gradient: LinearGradient(colors: [Color(d.c1), Color(d.c2)], begin: Alignment.topLeft, end: Alignment.bottomRight),
            border: Border.all(color: Colors.white.withValues(alpha: .22)),
          ),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(d.title,
                style: TextStyle(fontWeight: FontWeight.w900, fontSize: 21 * f, letterSpacing: 1,
                    color: dark ? const Color(0xFF11151C) : Colors.white)),
          ),
        );
      case CardStyle.tile:
      case CardStyle.tileBig:
        final base = d.c1 != 0 ? Color(d.c1) : tileColor(d.title);
        final hsl = HSLColor.fromColor(base);
        final ends = kQuiet
            ? [kInk.withValues(alpha: .12), kInk.withValues(alpha: .07)] // pas de couleurs vives au mur
            : [hsl.withLightness(clampK(hsl.lightness + .1, 0, 1)).toColor(), hsl.withLightness(clampK(hsl.lightness - .25, 0, 1)).toColor()];
        return Container(
          width: sz.width, height: sz.height,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(_radius),
            gradient: LinearGradient(
              colors: ends,
              begin: Alignment.topLeft, end: Alignment.bottomRight,
            ),
            border: Border.all(color: Colors.white.withValues(alpha: kQuiet ? .1 : .24), width: 1.2),
          ),
          padding: EdgeInsets.fromLTRB(14 * f, 10 * f, 12 * f, 10 * f),
          child: Stack(children: [
            if (style == CardStyle.tileBig && !kQuiet)
              Positioned(right: 0, top: 0, child: Text(catEmoji(d.title), style: TextStyle(fontSize: 40 * f))),
            if (d.sub.isNotEmpty && style == CardStyle.tileBig)
              Positioned(left: 0, top: 0, right: 60 * f,
                  child: Text(d.sub, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11 * f, color: const Color(0xFFE6E8EE)))),
            Align(
              alignment: Alignment.bottomLeft,
              child: Text(d.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: titleWeight(), fontSize: (style == CardStyle.tileBig ? 17 : (kQuiet ? 14.5 : 13)) * f,
                      color: Colors.white, height: 1.15)),
            ),
          ]),
        );
      case CardStyle.actor:
        return Column(children: [
          SizedBox(width: sz.width, height: sz.height, child: NetImg(d.image, fallbackText: d.title, circle: true, cacheWidth: 300)),
          const SizedBox(height: 8),
          Text(d.title, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13 * f, color: kInk)),
        ]);
      case CardStyle.wide:
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(_radius),
            child: SizedBox(
              width: sz.width, height: sz.height,
              child: Stack(fit: StackFit.expand, children: [
                if (d.logoMode)
                  Container(
                    decoration: const BoxDecoration(
                        gradient: LinearGradient(colors: [Color(0xFF2A2F3A), Color(0xFF121418)],
                            begin: Alignment.topLeft, end: Alignment.bottomRight)),
                    padding: EdgeInsets.fromLTRB(sz.width * .24, sz.height * .12, sz.width * .24, sz.height * .34),
                    child: NetImg(d.image, fallbackText: d.overlay, fit: BoxFit.contain, radius: 0, cacheWidth: 320),
                  )
                else
                  _img(d.image, sz, fallback: d.title),
                _bottomShade(.5),
                if (d.overlay.isNotEmpty)
                  Positioned(
                    left: 10, right: 10, bottom: 16 * f,
                    child: Text(d.overlay.toUpperCase(), maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 10.5 * f, color: Colors.white)),
                  ),
                if (d.progress > 0)
                  Positioned(
                    left: 10, right: 10, bottom: 7 * f,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: LinearProgressIndicator(
                          value: clampK(d.progress, 0, 1), minHeight: 3.5, color: Colors.white, backgroundColor: Colors.white24),
                    ),
                  ),
                if (d.time.isNotEmpty)
                  Positioned(
                    left: 8, top: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(color: kAccent, borderRadius: BorderRadius.circular(8)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.schedule, size: 14, color: Colors.white),
                        const SizedBox(width: 4),
                        Text(d.time, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 11.5, color: Colors.white)),
                      ]),
                    ),
                  ),
              ]),
            ),
          ),
          const SizedBox(height: 7),
          Text(d.title, maxLines: 2, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13 * f, color: kInk, height: 1.2)),
        ]);
    }
  }
}

/// Rangée titrée « Titre › » avec défilement horizontal.
class OctoRow extends StatelessWidget {
  final String title;
  final CardStyle style;
  final List<CardData> items;
  final VoidCallback? onMore;
  const OctoRow({super.key, required this.title, required this.style, required this.items, this.onMore});
  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final u = UiK.of(context);
    final k = u.k;
    final pad = u.inset ?? (u.phone ? 14.0 : 26.0);
    final id = 'row-${style.name}-$title-${title.isEmpty ? items.first.title : ''}';
    final more = onMore;
    return FocusSection(
      id: id,
      child: Padding(
      padding: EdgeInsets.only(top: title.isEmpty ? 18 * clampK(k, .7, 1.2) : 26 * clampK(k, .7, 1.2)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (title.isNotEmpty)
          Padding(
            padding: EdgeInsets.fromLTRB(pad, 0, pad, 10),
            child: InkWell(
              onTap: onMore,
              canRequestFocus: false,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Flexible(
                  child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: (u.phone ? 19 : 23) * clampK(k, .85, 1.3), fontWeight: titleWeight(), color: kInk)),
                ),
                if (onMore != null) Padding(padding: EdgeInsets.only(left: 4, top: 2), child: Icon(Icons.chevron_right, color: kMuted)),
              ]),
            ),
          ),
        LayoutBuilder(builder: (context, cons) {
          // Rangée « au cordeau » : un nombre entier de cases remplit exactement la largeur,
          // quelle que soit la taille ou le format de l'écran (plus de case coupée au bord).
          final gap = 14 * clampK(k, .6, 1.3);
          final kk = fitRowK(style, k, cons.maxWidth - 2 * pad, gap, items.length);
          return SizedBox(
            height: cardHeight(style, kk) + 6,
            child: ListView.separated(
              // position propre à chaque rangée (sans clé, elles héritaient de celle de la page : affiches coupées)
              key: PageStorageKey(id),
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: pad),
              itemCount: items.length + (more == null ? 0 : 1),
              clipBehavior: Clip.none,
              separatorBuilder: (_, __) => SizedBox(width: gap),
              itemBuilder: (c, i) => i < items.length
                  ? OctoCard(style: style, d: items[i], k: kk)
                  : MoreCard(size: cardImageSize(style, kk), radius: kRound(12), round: style == CardStyle.actor, onTap: more!),
            ),
          );
        }),
      ]),
      ),
    );
  }
}

/// Dernière case d'une rangée : ouvre la rubrique entière (le titre de la rangée ne se choisit qu'au doigt).
class MoreCard extends StatelessWidget {
  final Size size;
  final bool round;
  final double radius;
  final VoidCallback onTap;
  const MoreCard({super.key, required this.size, required this.onTap, this.round = false, this.radius = 12});
  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: size.width,
          height: size.height,
          child: FocusTile(
            radius: round ? size.width : radius,
            onTap: onTap,
            builder: (on) => Container(
              decoration: BoxDecoration(
                color: kInk.withValues(alpha: on ? .14 : .06),
                shape: round ? BoxShape.circle : BoxShape.rectangle,
                borderRadius: round ? null : BorderRadius.circular(radius),
                border: Border.all(color: on ? kAccent : kInk.withValues(alpha: .16), width: on ? 3 : 1),
              ),
              alignment: Alignment.center,
              padding: const EdgeInsets.all(6),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.arrow_forward, color: kInk, size: 24),
                  const SizedBox(height: 4),
                  Text('Voir tout', style: TextStyle(color: kInk, fontWeight: FontWeight.w700, fontSize: 13)),
                ]),
              ),
            ),
          ),
        ),
      );
}

/// Titre de page (pages sans bannière).
class PageTitle extends StatelessWidget {
  final String text;
  final Widget? right;
  final double top;
  const PageTitle(this.text, {super.key, this.right, this.top = 38});
  @override
  Widget build(BuildContext context) {
    final u = UiK.of(context);
    final named = kQuiet && !u.phone; // « Galerie » : le menu du haut écrit déjà le nom de la page en grand
    if (named && right == null) return const SizedBox(height: 12);
    return Padding(
      padding: EdgeInsets.fromLTRB(u.inset ?? (u.phone ? 16 : 34), named ? 8 : top, u.phone ? 12 : u.inset ?? 30, 14),
      child: Row(children: [
        Expanded(
          child: named ? const SizedBox() : Text(text, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: u.phone ? 28 : 38, fontWeight: kQuiet ? FontWeight.w300 : FontWeight.w900, color: kInk)),
        ),
        if (right != null) right!,
      ]),
    );
  }
}
