import 'dart:async';
import 'dart:math' show min;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../core/imgcache.dart';
import '../core/meta.dart' show hires;
import '../core/models.dart';
import '../core/net.dart' show kUserAgent;
import '../core/store.dart';
import '../core/text.dart';
import 'focus_scroll.dart';
import 'octo.dart' show MetaBuilder;
import 'theme.dart';

/// Image du réseau (ou du cache disque) décodée à la largeur voulue.
ImageProvider netImage(String url, int width) => ResizeImage.resizeIfNeeded(width, null, DiskImage(fitTmdb(url, width)));

/// Image réseau avec emplacement de secours (initiales).
class NetImg extends StatefulWidget {
  final String url;
  final String fallbackText;
  final BoxFit fit;
  final double radius;
  final bool circle;
  final int? cacheWidth;
  final Alignment alignment;
  final FilterQuality filterQuality;
  /// Image de secours (ex. affiche TMDB) quand l'image du fournisseur est absente ou cassée.
  final Widget Function()? alt;
  const NetImg(this.url,
      {super.key, this.fallbackText = '', this.fit = BoxFit.cover, this.radius = 10, this.circle = false,
      this.cacheWidth, this.alignment = Alignment.center, this.filterQuality = FilterQuality.medium, this.alt});

  @override
  State<NetImg> createState() => _NetImgState();
}

class _NetImgState extends State<NetImg> {
  // Une image qui n'a pas pu être chargée (réseau saturé, serveur en panne…) est redemandée toute seule tant
  // qu'elle est à l'écran, de moins en moins souvent.
  static const _retryAfter = [3, 10, 30, 60, 120];
  int _try = 0;
  Timer? _timer;

  @override
  void didUpdateWidget(NetImg old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) {
      _try = 0;
      _timer?.cancel();
      _timer = null;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _failed(Object err) {
    if (err is NoImage || _timer != null || _try > 40) return;
    _timer = Timer(Duration(seconds: _retryAfter[min(_try, _retryAfter.length - 1)]), () {
      _timer = null;
      if (mounted) setState(() => _try++);
    });
  }

  /// Emplacement en attendant l'image : le titre s'il y a la place, sinon ses initiales.
  Widget _ph() => Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: [kPhA, kPhB], begin: Alignment.topLeft, end: Alignment.bottomRight),
        ),
        alignment: Alignment.center,
        child: widget.fallbackText.isEmpty
            ? null
            : LayoutBuilder(builder: (_, c) {
                final long = !widget.circle && c.maxWidth >= 80 && c.maxHeight >= 90;
                return Padding(
                  padding: EdgeInsets.all(long ? 10 : 0),
                  child: Text(long ? widget.fallbackText : initials(widget.fallbackText),
                      textAlign: TextAlign.center, maxLines: long ? 4 : 1, overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: kPhText, fontWeight: FontWeight.w800, fontSize: long ? 13 : 20, height: long ? 1.25 : null)),
                );
              }),
      );

  /// Image de secours si le fournisseur n'en a pas.
  Widget _instead() => widget.alt?.call() ?? _ph();

  @override
  Widget build(BuildContext context) {
    final url = widget.url;
    Widget img = url.isEmpty || !url.startsWith('http') || DiskImage.isMissing(fitTmdb(url, widget.cacheWidth ?? 500))
        ? _instead()
        : Image(
            key: ValueKey('$url#$_try'),
            image: netImage(url, widget.cacheWidth ?? 500),
            fit: widget.fit,
            alignment: widget.alignment,
            filterQuality: widget.filterQuality,
            gaplessPlayback: true,
            errorBuilder: (_, err, __) {
              _failed(err);
              return _instead();
            },
            // déjà en mémoire : affichée tout de suite ; sinon fondu court depuis l'emplacement (pas de « saut »)
            frameBuilder: (c, child, frame, sync) {
              if (sync) return child;
              if (frame == null) return _try > 0 ? _instead() : _ph();
              return TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOut,
                child: child,
                builder: (_, o, ch) => Opacity(opacity: o, child: ch),
              );
            });
    if (widget.circle) return ClipOval(child: img);
    return ClipRRect(borderRadius: BorderRadius.circular(widget.radius), child: img);
  }
}

/// Affiche TMDB d'un titre, quand celle du fournisseur est absente ou cassée.
Widget Function() tmdbPoster(Item item, {String title = '', double radius = 10, int? cacheWidth}) => () => MetaBuilder(
      item: item,
      builder: (m) {
        final p = '${m?['poster'] ?? ''}';
        return NetImg(p.isEmpty ? '' : hires(p, 'w500'), fallbackText: title, radius: radius, cacheWidth: cacheWidth);
      },
    );

/// Affiche floutée en fond : décodée minuscule puis agrandie. Même rendu qu'un filtre de flou, mais sans le recalcul
/// plein écran à chaque image qui faisait saccader les TV.
class BlurredArt extends StatelessWidget {
  final String url;
  const BlurredArt(this.url, {super.key});
  @override
  Widget build(BuildContext context) => NetImg(url, radius: 0, cacheWidth: 24, filterQuality: FilterQuality.high);
}

/// Largeur de décodage d'une image = sa taille réelle à l'écran (arrondie par paliers de 40 px).
/// Une jaquette décodée trop grande prend 3 à 4 fois plus de mémoire : sur TV, le cache d'images
/// se vidait sans cesse et les jaquettes étaient redécodées à chaque passage (saccades).
int decodeWidth(BuildContext c, double logical) {
  final px = logical * MediaQuery.devicePixelRatioOf(c);
  return ((px / 40).ceil() * 40).clamp(120, 720);
}

/// Carte cliquable, compatible télécommande (bordure rouge au focus).
class FocusTile extends StatefulWidget {
  final Widget Function(bool focused) builder;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool autofocus;
  final double radius;
  final bool grow; // faux pour une ligne sur toute la largeur : agrandie, elle sortirait de l'écran
  const FocusTile({super.key, required this.builder, this.onTap, this.onLongPress, this.autofocus = false, this.radius = 12, this.grow = true});
  @override
  State<FocusTile> createState() => _FocusTileState();
}

class _FocusTileState extends State<FocusTile> {
  bool _focus = false;
  bool _hover = false;
  @override
  Widget build(BuildContext context) {
    final on = _focus || _hover;
    return InkWell(
      autofocus: widget.autofocus,
      borderRadius: BorderRadius.circular(widget.radius),
      focusColor: Colors.transparent,
      hoverColor: Colors.transparent,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      onFocusChange: (f) => setState(() => _focus = f),
      onHover: (h) => setState(() => _hover = h),
      // chaque carte se redessine seule (grossissement au focus) sans redessiner toute la rangée
      child: RepaintBoundary(
        child: AnimatedScale(
          scale: _focus && widget.grow ? 1.05 : 1.0,
          duration: const Duration(milliseconds: 140),
          child: widget.builder(on),
        ),
      ),
    );
  }
}

/// Bouton « pilule » ou rond du menu : contour blanc bien visible quand il a le focus (télécommande, clavier).
/// Carte cliquable : contour blanc épais quand la télécommande est dessus.
class FocusCard extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final bool autofocus;
  const FocusCard({super.key, required this.child, this.onTap, this.autofocus = false});
  @override
  State<FocusCard> createState() => _FocusCardState();
}

class _FocusCardState extends State<FocusCard> {
  bool _focus = false;
  @override
  Widget build(BuildContext context) {
    return Material(
      color: _focus ? kHi : kInk.withValues(alpha: .06),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: _focus ? BorderSide(color: kFocus, width: 3) : BorderSide(color: kInk.withValues(alpha: .12)),
      ),
      child: InkWell(
        autofocus: widget.autofocus,
        borderRadius: BorderRadius.circular(16),
        focusColor: Colors.transparent,
        onFocusChange: (f) => setState(() => _focus = f),
        onTap: widget.onTap,
        child: widget.child,
      ),
    );
  }
}

class NavButton extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final bool selected;
  final bool circle;
  final Color color;
  final Color? selectedColor;
  final BorderSide side;
  final String? tooltip;
  final bool autofocus;
  const NavButton({
    super.key,
    required this.child,
    this.onTap,
    this.selected = false,
    this.circle = false,
    this.color = Colors.transparent,
    this.selectedColor,
    this.side = BorderSide.none,
    this.tooltip,
    this.autofocus = false,
  });
  @override
  State<NavButton> createState() => _NavButtonState();
}

class _NavButtonState extends State<NavButton> {
  bool _focus = false;
  @override
  Widget build(BuildContext context) {
    final side = _focus ? BorderSide(color: kFocus, width: 2.5) : widget.side;
    final ShapeBorder shape = widget.circle ? CircleBorder(side: side)
        : kQuiet ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(3), side: side) : StadiumBorder(side: side);
    final btn = AnimatedScale(
      scale: _focus ? 1.06 : 1,
      duration: const Duration(milliseconds: 120),
      child: Material(
        color: _focus ? kInk.withValues(alpha: .2) : (widget.selected ? (widget.selectedColor ?? kInk.withValues(alpha: .14)) : widget.color),
        shape: shape,
        child: InkWell(
          autofocus: widget.autofocus,
          customBorder: shape,
          focusColor: Colors.transparent,
          onFocusChange: (f) => setState(() => _focus = f),
          onTap: widget.onTap,
          child: widget.child,
        ),
      ),
    );
    return FocusEntry(
      selected: widget.selected,
      child: widget.tooltip == null ? btn : Tooltip(message: widget.tooltip!, child: btn),
    );
  }
}

class Pill extends StatelessWidget {
  final String text;
  final Color? color; // couleur d'accent du thème par défaut
  final double size;
  const Pill(this.text, {super.key, this.color, this.size = 10});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(color: color ?? kAccent, borderRadius: BorderRadius.circular(6)),
        child: Text(text, style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: size, letterSpacing: .3)),
      );
}

class ProgressLine extends StatelessWidget {
  final double value;
  const ProgressLine(this.value, {super.key});
  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(2),
        child: LinearProgressIndicator(
            value: clampD(value, 0, 1), minHeight: 4, color: kAccent, backgroundColor: Colors.white24),
      );
}

// ----------------------------------------------------------------- cartes
class PosterCard extends StatelessWidget {
  final Item item;
  final VoidCallback onTap;
  final bool fav;
  const PosterCard({super.key, required this.item, required this.onTap, this.fav = false});
  static double width(BuildContext c) => 132 * uiScale(c);
  @override
  Widget build(BuildContext context) {
    final w = width(context);
    return SizedBox(
      width: w,
      child: FocusTile(
        onTap: onTap,
        builder: (on) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: w,
            height: w * 1.5,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: on ? kAccent : Colors.transparent, width: 2.5),
            ),
            child: Stack(fit: StackFit.expand, children: [
              NetImg(item.logo, fallbackText: item.title.isEmpty ? item.name : item.title, radius: 8, cacheWidth: decodeWidth(context, w),
                  alt: tmdbPoster(item, title: item.title.isEmpty ? item.name : item.title, radius: 8, cacheWidth: decodeWidth(context, w))),
              if (item.logo.isEmpty)
                Positioned(
                  left: 8, right: 8, bottom: 10,
                  child: Text(item.title.isEmpty ? item.name : item.title,
                      textAlign: TextAlign.center, maxLines: 3, overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: kMuted, fontSize: 12)),
                ),
              if (item.ratingStr.isNotEmpty)
                Positioned(left: 6, top: 6, child: Pill('★ ${item.ratingStr}', color: Colors.black.withValues(alpha: .7))),
              if (fav) const Positioned(right: 6, top: 4, child: Text('★', style: TextStyle(color: Color(0xFFFFC940), fontSize: 18))),
            ]),
          ),
          const SizedBox(height: 6),
          Text(item.title.isEmpty ? item.name : item.title,
              maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: on ? kInk : kText)),
          if (item.sub.isNotEmpty)
            Text(item.sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: kMuted, fontSize: 11)),
        ]),
      ),
    );
  }
}

/// Carte large 16:9 (chaînes du moment, nouveautés, reprise).
class WideCard extends StatelessWidget {
  final String image;
  final String title;
  final String sub;
  final String overlay;
  final String badge; // LIVE / NOUVEAU
  final String time;
  final double progress;
  final bool logoMode; // logo de chaîne centré
  final VoidCallback onTap;
  const WideCard({super.key, required this.image, required this.title, this.sub = '', this.overlay = '', this.badge = '',
      this.time = '', this.progress = 0, this.logoMode = false, required this.onTap});
  static double width(BuildContext c) => 270 * uiScale(c);
  @override
  Widget build(BuildContext context) {
    final w = width(context);
    final h = w * 9 / 16;
    return SizedBox(
      width: w,
      child: FocusTile(
        onTap: onTap,
        builder: (on) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: w,
            height: h,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: on ? kAccent : Colors.transparent, width: 2.5),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Stack(fit: StackFit.expand, children: [
                if (logoMode)
                  Container(
                    decoration: const BoxDecoration(
                        gradient: LinearGradient(colors: [Color(0xFF232A3D), Color(0xFF10131B)],
                            begin: Alignment.topLeft, end: Alignment.bottomRight)),
                    padding: EdgeInsets.fromLTRB(w * .2, h * .14, w * .2, h * .3),
                    child: NetImg(image, fallbackText: overlay.isEmpty ? title : overlay, fit: BoxFit.contain, radius: 0, cacheWidth: decodeWidth(context, w * .6)),
                  )
                else
                  NetImg(image, fallbackText: title, radius: 0, cacheWidth: decodeWidth(context, w)),
                if (overlay.isNotEmpty)
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                          begin: Alignment.topCenter, end: Alignment.bottomCenter,
                          stops: [0.5, 1], colors: [Colors.transparent, Color(0xC0000000)]),
                    ),
                  ),
                if (overlay.isNotEmpty)
                  Positioned(
                    left: 10, right: 10, bottom: 8,
                    child: Text(overlay, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: Colors.white)),
                  ),
                if (badge == 'LIVE') const Positioned(right: 8, top: 8, child: Pill('LIVE')),
                if (badge.isNotEmpty && badge != 'LIVE') Positioned(left: 8, top: 8, child: Pill(badge, size: 9)),
                if (time.isNotEmpty) Positioned(left: 8, top: 8, child: Pill(time, color: kBlue, size: 11)),
                if (progress > 0) Positioned(left: 0, right: 0, bottom: 0, child: ProgressLine(progress)),
              ]),
            ),
          ),
          const SizedBox(height: 6),
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14, color: on ? kInk : kText)),
          if (sub.isNotEmpty) Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: kMuted, fontSize: 11.5)),
        ]),
      ),
    );
  }
}

class ChannelCard extends StatelessWidget {
  final Item item;
  final VoidCallback onTap;
  final bool fav;
  const ChannelCard({super.key, required this.item, required this.onTap, this.fav = false});
  static double width(BuildContext c) => 150 * uiScale(c);
  @override
  Widget build(BuildContext context) {
    final w = width(context);
    return SizedBox(
      width: w,
      child: FocusTile(
        onTap: onTap,
        builder: (on) => Column(children: [
          Container(
            width: w,
            height: w * .6,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: on ? kCard : kCard2,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: on ? kAccent : Colors.transparent, width: 2.5),
            ),
            child: Stack(fit: StackFit.expand, children: [
              NetImg(item.logo, fallbackText: item.title, fit: BoxFit.contain, radius: 4, cacheWidth: 300),
              if (fav) const Positioned(right: -4, top: -8, child: Text('★', style: TextStyle(color: Color(0xFFFFC940), fontSize: 16))),
            ]),
          ),
          const SizedBox(height: 6),
          Text(item.title.isEmpty ? item.name : item.title,
              textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: on ? kInk : kText)),
        ]),
      ),
    );
  }
}

class ActorCard extends StatelessWidget {
  final String name;
  final String role;
  final String photo;
  final VoidCallback onTap;
  const ActorCard({super.key, required this.name, this.role = '', this.photo = '', required this.onTap});
  static double width(BuildContext c) => 110 * uiScale(c);
  @override
  Widget build(BuildContext context) {
    final w = width(context);
    return SizedBox(
      width: w,
      child: FocusTile(
        onTap: onTap,
        radius: w,
        builder: (on) => Column(children: [
          Container(
            width: w * .9,
            height: w * .9,
            decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: on ? kAccent : Colors.transparent, width: 3)),
            child: NetImg(photo, fallbackText: name, circle: true, cacheWidth: 240),
          ),
          const SizedBox(height: 6),
          Text(name, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
          if (role.isNotEmpty)
            Text(role, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(color: kMuted, fontSize: 11)),
        ]),
      ),
    );
  }
}

class CatTileCard extends StatelessWidget {
  final CatTile tile;
  final VoidCallback onTap;
  const CatTileCard({super.key, required this.tile, required this.onTap});
  static Size size(BuildContext c) => Size(200 * uiScale(c), 84 * uiScale(c));
  @override
  Widget build(BuildContext context) {
    final s = size(context);
    final live = tile.kind == 'live';
    return SizedBox(
      width: s.width,
      height: s.height,
      child: FocusTile(
        onTap: onTap,
        builder: (on) => Container(
          decoration: BoxDecoration(
            color: kCard,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: on ? kAccent : kBorder2, width: on ? 2 : 1),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(11),
            child: Stack(fit: StackFit.expand, children: [
              if (!tile.special && tile.logo.isNotEmpty && !live) ...[
                NetImg(tile.logo, radius: 0, cacheWidth: 400),
                const DecoratedBox(
                  decoration: BoxDecoration(
                      gradient: LinearGradient(colors: [Color(0xEB0A0C12), Color(0x960A0C12), Color(0x3C0A0C12)], stops: [0, .6, 1])),
                ),
              ],
              if (live && tile.logo.isNotEmpty)
                Positioned(right: 10, top: 0, bottom: 0, width: 56,
                    child: Center(child: SizedBox(height: 40, child: NetImg(tile.logo, fit: BoxFit.contain, radius: 0, cacheWidth: 160)))),
              Padding(
                padding: EdgeInsets.fromLTRB(14, 8, live ? 74 : 12, 8),
                child: Row(children: [
                  if (tile.special)
                    Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: Icon(
                          tile.kind == 'live' ? Icons.live_tv : (tile.kind == 'series' ? Icons.video_library : Icons.movie_outlined),
                          color: kText, size: 26),
                    ),
                  Expanded(
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(tile.name, maxLines: 2, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: Colors.white)),
                      if (tile.sub.isNotEmpty)
                        Text(tile.sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: kMuted, fontSize: 11)),
                    ]),
                  ),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Rangée horizontale titrée : « Titre › » + sous-titre + badge.
class Section extends StatelessWidget {
  final String title;
  final String subtitle;
  final String badge;
  final VoidCallback? onMore;
  final double height;
  final int count;
  final IndexedWidgetBuilder itemBuilder;
  final double spacing;
  const Section({super.key, required this.title, this.subtitle = '', this.badge = '', this.onMore, required this.height,
      required this.count, required this.itemBuilder, this.spacing = 12});
  @override
  Widget build(BuildContext context) {
    final pad = isWide(context) ? 32.0 : 16.0;
    return FocusSection(id: 'section-$title', child: Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (title.isNotEmpty)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: pad),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  InkWell(
                    onTap: onMore,
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Flexible(
                        child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: (kQuiet ? 21 : 19) * uiScale(context), fontWeight: titleWeight(FontWeight.w700), color: kInk)),
                      ),
                      if (onMore != null) Padding(padding: EdgeInsets.only(left: 4), child: Icon(Icons.chevron_right, color: kAccent)),
                    ]),
                  ),
                  if (subtitle.isNotEmpty) Text(subtitle, style: TextStyle(color: kMuted, fontSize: 12.5)),
                ]),
              ),
              if (badge.isNotEmpty) Pill(badge, size: 11),
            ]),
          ),
        const SizedBox(height: 10),
        SizedBox(
          height: height,
          child: ListView.separated(
            key: PageStorageKey('section-$title'),
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: pad),
            itemCount: count,
            separatorBuilder: (_, __) => SizedBox(width: spacing),
            itemBuilder: itemBuilder,
          ),
        ),
      ]),
    ));
  }
}

// ----------------------------------------------------------------- profils / logo
class AvatarView extends StatelessWidget {
  final Map<String, dynamic> profile;
  final double size;
  final bool circle;
  const AvatarView(this.profile, {super.key, this.size = 120, this.circle = false});
  @override
  Widget build(BuildContext context) {
    final c = Color((profile['color'] as num?)?.toInt() ?? kAvatarColors.first);
    final emoji = '${profile['emoji'] ?? ''}';
    final name = '${profile['name'] ?? '?'}';
    final hsl = HSLColor.fromColor(c);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: circle ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: circle ? null : BorderRadius.circular(size * .16),
        gradient: LinearGradient(
          colors: [hsl.withLightness(clampD(hsl.lightness + .12, 0, 1)).toColor(),
            hsl.withLightness(clampD(hsl.lightness - .15, 0, 1)).toColor()],
          begin: Alignment.topLeft, end: Alignment.bottomRight,
        ),
      ),
      alignment: Alignment.center,
      child: Text(emoji.isNotEmpty ? emoji : (name.isEmpty ? '?' : name[0].toUpperCase()),
          style: TextStyle(fontSize: size * (emoji.isNotEmpty ? .5 : .46), fontWeight: FontWeight.w800, color: Colors.white)),
    );
  }
}

class Logo extends StatelessWidget {
  final double height;
  final bool darkBackground;
  const Logo({super.key, this.height = 36, this.darkBackground = true});
  @override
  Widget build(BuildContext context) => Image.asset(
        darkBackground ? 'assets/logo_dark.png' : 'assets/logo_light.png',
        height: height,
        filterQuality: FilterQuality.high,
        errorBuilder: (_, __, ___) => Text(kAppTitle, style: TextStyle(fontSize: height * .6, fontWeight: FontWeight.w900)),
      );
}

/// Signature manuscrite « Asvind ».
class Signature extends StatelessWidget {
  final double size;
  const Signature({super.key, this.size = 18});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(10, 0, 12, 2),
        decoration: BoxDecoration(color: const Color(0xD20A0C10), borderRadius: BorderRadius.circular(10)),
        child: Text(kAppAuthor,
            style: TextStyle(
              fontFamily: 'cursive',
              fontFamilyFallback: const ['Snell Roundhand', 'Savoye LET', 'Noteworthy'],
              fontStyle: FontStyle.italic,
              fontSize: size,
              color: Colors.white.withValues(alpha: .85),
            )),
      );
}

void toast(BuildContext context, String msg) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(noticeBar(context, msg));
}

/// Message court, en bas à droite : il ne recouvre jamais les boutons du menu (en bas à gauche) et disparaît
/// toujours tout seul, même avec un bouton (sinon Flutter le garde affiché jusqu'à ce qu'on le ferme).
SnackBar noticeBar(BuildContext context, String msg, {int seconds = 3, SnackBarAction? action}) {
  final w = MediaQuery.sizeOf(context).width;
  return SnackBar(
    content: Text(msg),
    duration: Duration(seconds: seconds),
    persist: false,
    action: action,
    behavior: SnackBarBehavior.floating,
    margin: EdgeInsets.fromLTRB(w > 640 ? w - 480 : 16, 0, 16, 16),
  );
}

String hostOf(String url) => Uri.tryParse(url)?.host ?? url;

// gardé pour les usages futurs (en-têtes vidéo)
const kVideoHeaders = {'User-Agent': kUserAgent};

/// Option à choisir (remplace les « chips ») : toujours lisible à la télécommande.
///  • choisie : bleu plein, texte blanc gras et coche ✓ ;
///  • non choisie : fond neutre et contour fin ;
///  • sélectionnée par la télécommande : grossie, épais contour clair et halo — impossible à perdre de vue.
class OptChip extends StatefulWidget {
  final Widget label;
  final bool selected;
  final ValueChanged<bool>? onSelected;
  final bool autofocus;
  final Widget? avatar;
  final bool showCheckmark; // gardé pour compatibilité : la coche est toujours affichée sur l'option choisie
  final String? tooltip;
  const OptChip({
    super.key,
    required this.label,
    required this.selected,
    this.onSelected,
    this.autofocus = false,
    this.avatar,
    this.showCheckmark = true,
    this.tooltip,
  });
  @override
  State<OptChip> createState() => _OptChipState();
}

class _OptChipState extends State<OptChip> {
  bool _focus = false;
  @override
  Widget build(BuildContext context) {
    final sel = widget.selected;
    final fg = sel ? Colors.white : kText;
    final Color bg = sel ? kSel : (_focus ? kHi : kCard2);
    final border = _focus
        ? Border.all(color: kFocus, width: 3)
        : Border.all(color: sel ? (kLight ? kSel : Colors.white) : kBorder2, width: sel ? 2 : 1.2);
    Widget chip = AnimatedScale(
      scale: _focus ? 1.08 : 1,
      duration: const Duration(milliseconds: 110),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 110),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: bg,
          border: border,
          borderRadius: BorderRadius.circular(12),
          boxShadow: _focus ? [BoxShadow(color: kAccent.withValues(alpha: .55), blurRadius: 14, spreadRadius: 1)] : null,
        ),
        child: IconTheme.merge(
          data: IconThemeData(color: fg, size: 18),
          child: DefaultTextStyle.merge(
            style: TextStyle(color: fg, fontWeight: sel ? FontWeight.w800 : FontWeight.w500, fontSize: 14),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (sel) ...[const Icon(Icons.check_rounded, size: 18), const SizedBox(width: 6)],
              if (widget.avatar != null && !sel) ...[widget.avatar!, const SizedBox(width: 6)],
              widget.label,
            ]),
          ),
        ),
      ),
    );
    chip = Material(
      type: MaterialType.transparency,
      child: InkWell(
        autofocus: widget.autofocus,
        borderRadius: BorderRadius.circular(12),
        focusColor: Colors.transparent,
        onFocusChange: (f) => setState(() => _focus = f),
        onTap: widget.onSelected == null ? null : () => widget.onSelected!(true),
        child: chip,
      ),
    );
    if (widget.tooltip != null) chip = Tooltip(message: widget.tooltip!, child: chip);
    return Semantics(selected: sel, button: true, child: chip);
  }
}

/// Barre de réglage pour la télécommande : ← → changent la valeur, ↑ ↓ passent au réglage voisin
/// (le Slider standard prend les quatre flèches : impossible d'en sortir à la télécommande).
class TvSlider extends StatefulWidget {
  final double min, max, value;
  final int? divisions;
  final String? label;
  final ValueChanged<double> onChanged;
  const TvSlider({super.key, required this.min, required this.max, required this.value, required this.onChanged, this.divisions, this.label});
  @override
  State<TvSlider> createState() => _TvSliderState();
}

class _TvSliderState extends State<TvSlider> {
  bool _focus = false;

  KeyEventResult _key(FocusNode n, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.arrowRight) {
      final d = widget.divisions;
      final step = (widget.max - widget.min) / (d != null && d > 0 ? d : 20);
      final v = (widget.value + (k == LogicalKeyboardKey.arrowRight ? step : -step)).clamp(widget.min, widget.max);
      widget.onChanged(v.toDouble());
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.arrowDown) {
      n.focusInDirection(k == LogicalKeyboardKey.arrowUp ? TraversalDirection.up : TraversalDirection.down);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      onFocusChange: (f) => setState(() => _focus = f),
      onKeyEvent: _key,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 110),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: _focus ? kHi : Colors.transparent,
          border: Border.all(color: _focus ? kFocus : Colors.transparent, width: 2.5),
        ),
        child: ExcludeFocus(
          child: Slider(
            min: widget.min,
            max: widget.max,
            divisions: widget.divisions,
            value: widget.value.clamp(widget.min, widget.max),
            label: widget.label,
            onChanged: widget.onChanged,
          ),
        ),
      ),
    );
  }
}
