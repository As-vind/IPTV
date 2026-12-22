// Moteur de navigation commun à toutes les interfaces (télécommande, clavier).
//
// Une flèche = un déplacement :
//  • haut / bas : la rangée voisine (jamais la suivante), puis on retrouve la case quittée la dernière fois ;
//  • gauche / droite : la case voisine de la même rangée, y compris celles pas encore construites ;
//  • au bord d'une zone (menu, contenu, panneau) : la zone voisine, à l'endroit où on l'avait laissée.
//
// Toutes les mesures sont faites en coordonnées d'écran : l'interface est réduite sur TV (UiScale), et
// additionner une position d'écran et une taille non réduite faisait sauter une rangée sur deux.
import 'dart:math';

import 'package:clock/clock.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Bloc à montrer en entier (rangée avec son titre, grand bandeau) quand un de ses éléments prend le focus.
/// [id] : nom stable du bloc, pour y retrouver la case quittée la dernière fois.
class FocusSection extends StatelessWidget {
  final String id;
  final Widget child;
  const FocusSection({super.key, this.id = '', required this.child});
  @override
  Widget build(BuildContext context) => child;
}

/// Zone de l'écran (menu, page, panneau). Les flèches restent dans la zone tant qu'il y a où aller,
/// et y reviennent à la dernière case choisie.
class FocusZone extends StatefulWidget {
  final Widget child;

  /// Panneau posé à côté du contenu : en bas de ce panneau, la flèche bas ramène au contenu au lieu de rester bloquée.
  final bool aside;
  const FocusZone({super.key, this.aside = false, required this.child});
  @override
  State<FocusZone> createState() => FocusZoneState();
}

class FocusZoneState extends State<FocusZone> {
  FocusNode? last;
  @override
  Widget build(BuildContext context) => widget.child;
}

/// Signale l'onglet affiché : on revient au menu sur lui, pas sur un voisin.
class FocusEntry extends StatelessWidget {
  final bool selected;
  final Widget child;
  const FocusEntry({super.key, required this.selected, required this.child});
  @override
  Widget build(BuildContext context) => child;
}

/// Contenu principal d'une page (affiches d'un acteur, grille d'une catégorie) : la sélection s'y pose à l'ouverture.
class FocusFirst extends StatelessWidget {
  final Widget child;
  const FocusFirst({super.key, required this.child});
  @override
  Widget build(BuildContext context) => child;
}

// ---------------------------------------------------------------- mesures
/// Rectangle à l'écran, mise à l'échelle comprise. Null si l'élément n'est pas affiché.
Rect? screenRect(RenderObject? o) {
  if (o is! RenderBox || !o.attached || !o.hasSize) return null;
  final r = MatrixUtils.transformRect(o.getTransformTo(null), Offset.zero & o.size);
  return r.isFinite && r.width > 0 && r.height > 0 ? r : null;
}

double _overlap(double a0, double a1, double b0, double b1) => min(a1, b1) - max(a0, b0);

/// Même ligne : les hauteurs se recouvrent d'au moins un tiers de la plus petite.
bool _sameLine(Rect a, Rect b) => _overlap(a.top, a.bottom, b.top, b.bottom) > min(a.height, b.height) / 3;

/// Ce qui entoure une case sélectionnable, relevé en une seule remontée de l'arbre.
class _Spot {
  final FocusNode node;
  final Rect rect;
  final List<ScrollableState> lists = []; // de la plus proche à la page
  Element? section;
  FocusZoneState? zone;
  bool selected = false;
  bool first = false; // dans le contenu principal de la page
  bool bar = false; // dans la barre de titre (bouton retour)

  _Spot(this.node, this.rect, Element context) {
    void visit(Element e) {
      final w = e.widget;
      if (w is FocusSection) {
        section ??= e;
      } else if (w is FocusEntry) {
        selected = w.selected;
      } else if (w is FocusFirst) {
        first = true;
      } else if (w is PreferredSizeWidget) {
        bar = true;
      } else if (e is StatefulElement) {
        final st = e.state;
        if (st is ScrollableState) lists.add(st);
        if (st is FocusZoneState) zone ??= st;
      }
    }

    visit(context);
    context.visitAncestorElements((e) {
      visit(e);
      return e.widget is! Navigator;
    });
  }

  static _Spot? of(FocusNode n) {
    final c = n.context;
    if (c is! Element || !c.mounted) return null;
    final r = screenRect(c.findRenderObject());
    return r == null ? null : _Spot(n, r, c);
  }

  ScrollableState? get row {
    for (final l in lists) {
      if (l.position.axis == Axis.horizontal) return l;
      return null; // une liste verticale dans une rangée : la case appartient d'abord à la colonne
    }
    return null;
  }

  Iterable<ScrollableState> get columns => lists.where((l) => l.position.axis == Axis.vertical);

  bool isIn(ScrollableState l) => lists.any((e) => identical(e, l));
}

/// Photo de l'écran au moment de l'appui : cases sélectionnables et rectangles des listes.
class _Board {
  final List<_Spot> spots;
  final Map<Object, Rect?> _rects = {};
  _Board(FocusScopeNode scope)
      : spots = [
          for (final n in scope.traversalDescendants)
            if (n.canRequestFocus && !n.skipTraversal)
              if (_Spot.of(n) case final s?) s,
        ];

  Rect? rectOf(Object o) => _rects.putIfAbsent(o, () => switch (o) {
        ScrollableState() => screenRect(o.context.findRenderObject()),
        Element() => screenRect(o.renderObject),
        _ => null,
      });

  /// Partie visible de [s] dans les listes que [from] ne partage pas (rangée voisine déjà défilée, grille…).
  bool visible(_Spot s, _Spot? from) {
    for (final l in s.lists) {
      if (from != null && from.isIn(l)) continue;
      final v = rectOf(l);
      if (v == null) return false;
      final horizontal = l.position.axis == Axis.horizontal;
      final seen = horizontal ? _overlap(s.rect.left, s.rect.right, v.left, v.right) : _overlap(s.rect.top, s.rect.bottom, v.top, v.bottom);
      if (seen < (horizontal ? s.rect.width : s.rect.height) * .5) return false;
    }
    return true;
  }
}

// ---------------------------------------------------------------- mémoire des rangées
/// Nom stable d'un bloc : son identifiant et les clés de page qui l'entourent.
String? _sectionKey(Element? section) {
  if (section == null) return null;
  final id = (section.widget as FocusSection).id;
  if (id.isEmpty) return null;
  final b = StringBuffer(id);
  section.visitAncestorElements((e) {
    final k = e.widget.key;
    if (k is PageStorageKey) b.write('|${k.value}');
    return e.widget is! Navigator;
  });
  return '$b';
}

/// Position d'une case dans sa rangée, défilement compris (reste valable quand la rangée est recréée).
double _along(_Spot s) {
  final row = s.row;
  final v = row == null ? null : screenRect(row.context.findRenderObject());
  if (row == null || v == null) return s.rect.center.dx;
  final scale = v.width / max(1.0, row.position.viewportDimension);
  return (s.rect.center.dx - v.left) / scale + row.position.pixels;
}

final Expando<Map<String, double>> _memory = Expando(); // par écran (route)
Map<String, double> _memoryOf(FocusScopeNode scope) => _memory[scope] ??= {};

// ---------------------------------------------------------------- moteur
/// Parcours aux flèches de toute l'application.
class SmoothTraversalPolicy extends ReadingOrderTraversalPolicy {
  SmoothTraversalPolicy() : super(requestFocusCallback: focusAndReveal);

  @override
  bool inDirection(FocusNode currentNode, TraversalDirection direction) {
    final scope = currentNode.nearestScope;
    if (scope == null) return super.inDirection(currentNode, direction);
    final node = scope.focusedChild ?? (currentNode is FocusScopeNode ? null : currentNode);
    // sélection perdue (contenu remplacé) : la flèche la retrouve au lieu de repartir du menu
    if (node == null || !(node.context?.mounted ?? false)) {
      return FocusKeeper.restore(scope) || FocusKeeper.enter(scope) || super.inDirection(currentNode, direction);
    }
    return _move(scope, node, direction, 0);
  }

  bool _move(FocusScopeNode scope, FocusNode node, TraversalDirection d, int attempt) {
    final cur = _Spot.of(node);
    if (cur == null) return FocusKeeper.restore(scope);
    invalidateScopeData(scope);
    _remember(scope, cur);
    final board = _Board(scope);
    final vertical = d == TraversalDirection.up || d == TraversalDirection.down;
    final forward = d == TraversalDirection.down || d == TraversalDirection.right;
    final (next, scroll) = vertical ? _vertical(scope, board, cur, forward) : _horizontal(board, cur, forward);
    if (next != null) {
      _go(next, cur, vertical);
      return true;
    }
    if (scroll != null && attempt < 8) {
      // la suite de la liste n'est pas encore construite : on avance, puis on recommence à l'image suivante
      final p = scroll.position;
      p.jumpTo((p.pixels + (forward ? 1 : -1) * p.viewportDimension * .6).clamp(p.minScrollExtent, p.maxScrollExtent).toDouble());
      SchedulerBinding.instance
        ..addPostFrameCallback((_) {
          if (node.context != null && node.hasFocus) _move(scope, node, d, attempt + 1);
        })
        ..scheduleFrame();
      return true;
    }
    final other = _otherZone(board, cur, d) ??
        (d == TraversalDirection.down && (cur.zone?.widget.aside ?? false) ? _otherZone(board, cur, TraversalDirection.left) : null);
    if (other != null) {
      _go(other, cur, vertical);
      return true;
    }
    return false; // bord de l'écran : la sélection ne bouge pas
  }

  void _go(_Spot next, _Spot from, bool vertical) => focusAndReveal(next.node,
      anchor: vertical && next.section != null && !identical(next.section, from.section));

  static bool _canScroll(ScrollableState l, bool forward) {
    final p = l.position;
    if (!p.hasPixels || !p.hasContentDimensions) return false;
    return forward ? p.pixels < p.maxScrollExtent - 1 : p.pixels > p.minScrollExtent + 1;
  }

  // -------------------------------------------------------------- haut / bas
  (_Spot?, ScrollableState?) _vertical(FocusScopeNode scope, _Board board, _Spot cur, bool down) {
    final here = cur.rect;
    bool past(Rect r, Rect from) {
      final tol = min(r.height, from.height) * .25;
      return down ? r.top >= from.bottom - tol && r.bottom > from.bottom : r.bottom <= from.top + tol && r.top < from.top;
    }

    double gap(Rect r, Rect from) => down ? r.top - from.bottom : from.top - r.bottom;

    final zone = [for (final s in board.spots) if (!identical(s.node, cur.node) && identical(s.zone, cur.zone)) s];
    for (final list in [...cur.columns, null]) {
      final pool = list == null ? zone : [for (final s in zone) if (s.isIn(list)) s];
      final listRect = list == null ? null : board.rectOf(list);
      final section = cur.section;
      // 1. plus bas dans le même bloc, à l'aplomb de la case (boutons puis visages, colonne d'un classement…)
      if (section != null) {
        _Spot? best;
        var bestGap = double.infinity;
        for (final s in pool) {
          if (!identical(s.section, section) || !past(s.rect, here) || !board.visible(s, cur)) continue;
          if (_overlap(s.rect.left, s.rect.right, here.left, here.right) <= 0) continue;
          final g = gap(s.rect, here);
          if (g < bestGap - 2 || (g < bestGap + 2 && _dx(s, here) < _dx(best!, here))) {
            best = s;
            bestGap = min(bestGap, g);
          }
        }
        if (best != null) return (best, null);
        final block = board.rectOf(section);
        // liste intérieure au bloc : on continue avec celle qui le contient
        if (listRect != null && block != null && block.height > listRect.height + 1) continue;
      }
      // 2. la rangée voisine : un bloc entier, ou une ligne de cases libres
      final from = section == null ? here : board.rectOf(section) ?? here;
      Rect? line;
      Element? lineSection;
      var lineGap = double.infinity;
      for (final s in pool) {
        if (section != null && identical(s.section, section)) continue;
        final r = s.section == null ? s.rect : board.rectOf(s.section!);
        if (r == null || !past(r, from)) continue;
        if (s.section == null && list == null && !board.visible(s, cur)) continue;
        final g = gap(r, from);
        if (g < lineGap - .5) {
          line = r;
          lineSection = s.section;
          lineGap = g;
        }
      }
      if (line != null) {
        final row = [
          for (final s in pool)
            if (lineSection != null
                ? identical(s.section, lineSection)
                : s.section == null && _sameLine(s.rect, line) && past(s.rect, from))
              s,
        ];
        return (_enter(scope, board, row, cur, lineSection), null);
      }
      if (list != null && _canScroll(list, down)) return (null, list);
    }
    return (null, null);
  }

  /// Écart entre deux cases. Depuis une case bien plus large (grande image), on vise son bord gauche : on arrive
  /// au début de la rangée suivante et non en son milieu.
  static double _dx(_Spot s, Rect here) => here.width > s.rect.width * 3
      ? (s.rect.left - here.left).abs()
      : (s.rect.center.dx - here.center.dx).abs();

  /// Case où entrer dans une rangée : celle quittée la dernière fois, sinon la plus proche à l'aplomb.
  _Spot _enter(FocusScopeNode scope, _Board board, List<_Spot> row, _Spot cur, Element? section) {
    final seen = [for (final s in row) if (board.visible(s, cur)) s];
    final from = seen.isEmpty ? row : seen;
    final at = _memoryOf(scope)[_sectionKey(section)];
    if (at != null) {
      final known = from.where((s) => (_along(s) - at).abs() < 4).firstOrNull;
      if (known != null) return known;
    }
    // bloc à plusieurs lignes : d'abord ce qui est à l'aplomb, au plus près
    double score(_Spot s) {
      final aside = max(0.0, -_overlap(s.rect.left, s.rect.right, cur.rect.left, cur.rect.right));
      final dy = max(0.0, max(s.rect.top - cur.rect.bottom, cur.rect.top - s.rect.bottom));
      return aside * 4 + dy + _dx(s, cur.rect) / 100;
    }

    return from.reduce((a, b) => score(b) < score(a) ? b : a);
  }

  // -------------------------------------------------------------- gauche / droite
  (_Spot?, ScrollableState?) _horizontal(_Board board, _Spot cur, bool right) {
    final here = cur.rect;
    bool past(Rect r) {
      final c = right ? r.center.dx - here.center.dx : here.center.dx - r.center.dx;
      if (c <= 1) return false;
      final outside = right ? r.left >= here.right - r.width * .25 : r.right <= here.left + r.width * .25;
      // bouton posé dans la case (télécharger un épisode), ou case qui contient ce bouton
      final nested = _sameLine(r, here) && (_holds(here, r) || _holds(r, here));
      return outside || nested;
    }

    _Spot? nearest(Iterable<_Spot> l, double Function(_Spot) cost) {
      _Spot? best;
      var c = double.infinity;
      for (final s in l) {
        final x = cost(s);
        if (x < c) {
          best = s;
          c = x;
        }
      }
      return best;
    }

    final side = [
      for (final s in board.spots)
        if (!identical(s.node, cur.node) && identical(s.zone, cur.zone) && past(s.rect)) s,
    ];
    double byX(_Spot s) => (s.rect.center.dx - here.center.dx).abs() + (s.rect.center.dy - here.center.dy).abs() / 100;
    final row = cur.row;
    if (row != null) {
      final next = nearest(side.where((s) => s.isIn(row)), byX);
      if (next != null) return (next, null);
      if (_canScroll(row, right)) return (null, row);
    }
    bool ok(_Spot s) => board.visible(s, cur);
    final line = nearest(side.where((s) => _sameLine(s.rect, here) && ok(s)), byX);
    if (line != null) return (line, null);
    // rien sur la ligne : un voisin du même bloc, un peu plus haut ou plus bas
    if (row == null) {
      final near = nearest(
          side.where((s) => identical(s.section, cur.section) && s.row == null && ok(s) &&
              (cur.section != null || (s.rect.center.dy - here.center.dy).abs() < here.height * 2.5)),
          (s) => byX(s) + (s.rect.center.dy - here.center.dy).abs() * 2);
      if (near != null) return (near, null);
    }
    return (null, null);
  }

  static bool _holds(Rect a, Rect b) =>
      a.left <= b.left + 1 && a.right >= b.right - 1 && a.top <= b.top + 1 && a.bottom >= b.bottom - 1;

  // -------------------------------------------------------------- d'une zone à l'autre
  _Spot? _otherZone(_Board board, _Spot cur, TraversalDirection d) {
    final mine = cur.zone;
    final from = mine == null ? null : screenRect(mine.context.findRenderObject());
    if (from == null) return null;
    final zones = <FocusZoneState, List<_Spot>>{};
    for (final s in board.spots) {
      if (s.zone != null && !identical(s.zone, mine)) (zones[s.zone!] ??= []).add(s);
    }
    final vertical = d == TraversalDirection.up || d == TraversalDirection.down;
    final forward = d == TraversalDirection.down || d == TraversalDirection.right;
    _Spot? best;
    var bestCost = double.infinity;
    for (final MapEntry(key: z, value: all) in zones.entries) {
      final r = screenRect(z.context.findRenderObject());
      if (r == null) continue;
      final off = vertical ? r.center.dy - from.center.dy : r.center.dx - from.center.dx;
      final side = vertical
          ? _overlap(r.left, r.right, from.left, from.right)
          : _overlap(r.top, r.bottom, from.top, from.bottom);
      if (side <= 8 || (forward ? off < 20 : off > -20)) continue;
      final spots = [for (final s in all) if (board.visible(s, cur)) s];
      if (spots.isEmpty) continue;
      // onglet affiché, sinon dernière case choisie, sinon la plus proche
      _Spot? pick = spots.where((s) => s.selected).firstOrNull ?? spots.where((s) => identical(s.node, z.last)).firstOrNull;
      pick ??= spots.reduce((a, b) => _zoneCost(b.rect, cur.rect, vertical) < _zoneCost(a.rect, cur.rect, vertical) ? b : a);
      if (off.abs() < bestCost) {
        best = pick;
        bestCost = off.abs();
      }
    }
    return best;
  }

  static double _zoneCost(Rect r, Rect here, bool vertical) {
    final dx = (r.center.dx - here.center.dx).abs(), dy = (r.center.dy - here.center.dy).abs();
    return vertical ? dy * 4 + dx : dx + dy * 4;
  }

  static void _remember(FocusScopeNode scope, _Spot s) {
    s.zone?.last = s.node;
    final k = _sectionKey(s.section);
    if (k != null) _memoryOf(scope)[k] = _along(s);
  }
}

// ---------------------------------------------------------------- défilement
const _kMove = Duration(milliseconds: 180);
DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);

void focusAndReveal(FocusNode node,
    {ScrollPositionAlignmentPolicy? alignmentPolicy, double? alignment, Duration? duration, Curve? curve, bool anchor = false}) {
  node.requestFocus();
  final ctx = node.context;
  if (ctx == null) return;
  // Flèche maintenue : on suit sans animation, sinon le défilement prend du retard sur la sélection.
  final now = clock.now();
  final fast = now.difference(_last).abs() < _kMove;
  _last = now;
  revealFocused(ctx, animate: !fast, anchor: anchor);
}

RenderObject? _sectionOf(BuildContext context) {
  RenderObject? r;
  context.visitAncestorElements((e) {
    if (e.widget is! FocusSection) return true;
    r = e.renderObject;
    return false;
  });
  return r;
}

/// Amène [context] à l'écran dans chacune des listes qui le contiennent.
/// [anchor] : changement de rangée, elle se cale en haut de la page (plus de rangée coupée sous l'en-tête).
void revealFocused(BuildContext context, {bool animate = true, bool anchor = false}) {
  final target = context.findRenderObject();
  if (target == null || !target.attached) return;
  final section = _sectionOf(context);
  RenderObject inner = target; // ce que contient directement la liste examinée (une rangée horizontale, pour la page)
  ScrollableState? scrollable = Scrollable.maybeOf(context);
  while (scrollable != null) {
    final pos = scrollable.position;
    final vertical = pos.axis == Axis.vertical;
    final box = scrollable.context.findRenderObject();
    // le bloc entier ne compte que s'il est lui-même dans cette liste
    final whole = vertical && section != null && _isInside(section, box);
    final viewport = RenderAbstractViewport.maybeOf(inner);
    if (viewport != null) _reveal(pos, viewport, whole ? section : target, target, vertical ? 24 : 40, animate, anchor && whole);
    if (box != null) inner = box;
    scrollable = Scrollable.maybeOf(scrollable.context);
  }
}

bool _isInside(RenderObject child, RenderObject? parent) {
  for (RenderObject? o = child.parent; o != null; o = o.parent) {
    if (identical(o, parent)) return true;
  }
  return false;
}

void _reveal(ScrollPosition pos, RenderAbstractViewport viewport, RenderObject block, RenderObject target, double margin,
    bool animate, bool anchor) {
  if (!pos.hasPixels || !pos.hasContentDimensions) return;
  (double, double) range(RenderObject o, double margin) => (
        viewport.getOffsetToReveal(o, 1, axis: pos.axis).offset + margin,
        viewport.getOffsetToReveal(o, 0, axis: pos.axis).offset - margin,
      );
  final (tLo, tHi) = range(target, identical(block, target) ? margin : 0);
  final (bLo, bHi) = range(block, margin);
  double fit(double v, double lo, double hi) => lo > hi ? min(hi + margin, lo) : v.clamp(lo, hi);
  // rangée calée en haut ; la toute première garde le titre de la page au-dessus d'elle
  final top = bHi + margin < pos.viewportDimension * .3 ? pos.minScrollExtent : bHi + margin;
  // le bloc entier si possible, mais toujours la case choisie (bloc plus haut que l'écran)
  final to = fit(anchor ? top : fit(pos.pixels, bLo, bHi), tLo, tHi);
  final goal = to.clamp(pos.minScrollExtent, pos.maxScrollExtent).toDouble();
  if ((goal - pos.pixels).abs() < 1) return;
  if (animate) {
    pos.animateTo(goal, duration: _kMove, curve: Curves.easeOutCubic);
  } else {
    pos.jumpTo(goal);
  }
}

// ---------------------------------------------------------------- touches
/// Touches de la télécommande, avant tout le monde :
///  • flèche maintenue : cadence régulière. Les répétitions accumulées pendant un ralentissement sont
///    abandonnées, au lieu de faire défiler plusieurs rangées d'un coup ;
///  • double appui en moins de 40 ms (rebond de certaines télécommandes) : un seul déplacement.
class RemoteKeys extends StatelessWidget {
  final Widget child;
  const RemoteKeys({super.key, required this.child});

  static final _arrows = {
    LogicalKeyboardKey.arrowUp, LogicalKeyboardKey.arrowDown, LogicalKeyboardKey.arrowLeft, LogicalKeyboardKey.arrowRight,
  };
  static const _bounce = Duration(milliseconds: 40);
  static DateTime _moved = DateTime.fromMillisecondsSinceEpoch(0);
  static Duration _downAt = Duration.zero;
  static LogicalKeyboardKey? _downKey;

  @visibleForTesting
  static KeyEventResult filter(FocusNode node, KeyEvent e) {
    final k = e.logicalKey;
    if (e is KeyUpEvent || !_arrows.contains(k)) return KeyEventResult.ignored;
    final now = clock.now();
    if (e is KeyRepeatEvent) {
      final step = k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.arrowDown ? 150 : 90;
      if (now.difference(_moved).abs() < Duration(milliseconds: step)) return KeyEventResult.handled;
    } else {
      // heure de l'appui donnée par l'appareil (zéro quand elle est inconnue)
      final again = e.timeStamp > Duration.zero && k == _downKey && (e.timeStamp - _downAt).abs() < _bounce;
      _downAt = e.timeStamp;
      _downKey = k;
      if (again) return KeyEventResult.handled;
    }
    _moved = now;
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) =>
      Focus(canRequestFocus: false, skipTraversal: true, onKeyEvent: filter, child: child);
}

// ---------------------------------------------------------------- maintien de la sélection
/// Garde la sélection quand le contenu change sous elle (actualisation, rangée ajoutée, page changée) :
/// si la case choisie disparaît, sa remplaçante au même endroit prend le relais ; si elle est repoussée
/// hors de l'écran, la page la suit.
class FocusKeeper extends StatefulWidget {
  final Listenable? changes;
  final Widget child;
  const FocusKeeper({super.key, this.changes, required this.child});

  static _FocusKeeperState? _active;

  /// À appeler quand une rangée change de taille ou de contenu.
  static void check() => _active?._later();

  static bool restore(FocusScopeNode scope) => _active?._restore(scope) ?? false;

  /// Page ouverte sans sélection : la pose sur son contenu.
  static bool enter(FocusScopeNode scope) => _active?._enter(scope) ?? false;

  @override
  State<FocusKeeper> createState() => _FocusKeeperState();
}

class _FocusKeeperState extends State<FocusKeeper> {
  FocusScopeNode? _scope;
  FocusNode? _node;
  Rect _rect = Rect.zero;
  String? _section;
  FocusZoneState? _zone;
  double _at = 0;
  bool _planned = false;
  bool _waiting = false;

  @override
  void initState() {
    super.initState();
    FocusKeeper._active = this;
    FocusManager.instance.addListener(_focusChanged);
    widget.changes?.addListener(_later);
  }

  @override
  void didUpdateWidget(FocusKeeper old) {
    super.didUpdateWidget(old);
    if (identical(old.changes, widget.changes)) return;
    old.changes?.removeListener(_later);
    widget.changes?.addListener(_later);
  }

  @override
  void dispose() {
    if (identical(FocusKeeper._active, this)) FocusKeeper._active = null;
    FocusManager.instance.removeListener(_focusChanged);
    widget.changes?.removeListener(_later);
    super.dispose();
  }

  bool get _remote => FocusManager.instance.highlightMode == FocusHighlightMode.traditional;

  void _focusChanged() {
    final f = FocusManager.instance.primaryFocus;
    if (f == null || f is FocusScopeNode) {
      _later();
    } else {
      _note(f);
    }
  }

  void _note(FocusNode f) {
    if (!_remote) return;
    final s = _Spot.of(f);
    if (s == null) return;
    _node = f;
    _scope = f.nearestScope;
    _rect = s.rect;
    _section = _sectionKey(s.section);
    _zone = s.zone;
    _at = _along(s);
    s.zone?.last = f;
  }

  void _later() {
    if (_planned || !_remote) return;
    _planned = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _planned = false;
      if (mounted) _check();
    });
  }

  void _check() {
    final f = FocusManager.instance.primaryFocus;
    if (f is FocusScopeNode) {
      identical(f, _scope) ? _restore(f) : _enter(f);
      return;
    }
    final ctx = f?.context;
    if (f == null || ctx == null || !identical(f, _node)) return;
    // la case a bougé toute seule (rangée ajoutée au-dessus) : on la garde à l'écran
    final r = screenRect(ctx.findRenderObject());
    if (r == null || (r.top - _rect.top).abs() < 2 && (r.left - _rect.left).abs() < 2) return;
    revealFocused(ctx, animate: false);
    _note(f);
  }

  /// Page encore vide (chargement) : on regarde de nouveau à la prochaine image affichée, sans en provoquer une.
  void _wait() {
    if (_waiting) return;
    _waiting = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _waiting = false;
      if (mounted && _remote) _check();
    });
  }

  /// Première sélection d'une page, d'un menu ou d'une fenêtre qui vient de s'ouvrir. Sans elle, la première flèche
  /// partait sur le bouton retour et il fallait plusieurs appuis pour atteindre les films.
  bool _enter(FocusScopeNode scope) {
    final ctx = scope.context;
    if (ctx == null || !ctx.mounted || !(ModalRoute.of(ctx)?.isCurrent ?? false)) return false;
    final board = _Board(scope);
    if (board.spots.any((s) => s.zone != null)) return false; // écran principal : la première flèche part du menu
    final all = [for (final s in board.spots) if (!s.bar && board.visible(s, null)) s];
    var pool = [for (final s in all) if (s.first) s];
    if (pool.isEmpty) pool = all;
    if (pool.isEmpty) {
      _wait();
      return false;
    }
    pool.reduce((a, b) {
      final dy = b.rect.top - a.rect.top;
      return dy < -8 || dy <= 8 && b.rect.left < a.rect.left ? b : a;
    }).node.requestFocus();
    return true;
  }

  bool _restore(FocusScopeNode scope) {
    if (!identical(scope, _scope)) return false;
    final old = _node;
    if (old != null && (old.context?.mounted ?? false) && old.canRequestFocus && screenRect(old.context!.findRenderObject()) != null) {
      old.requestFocus();
      return true;
    }
    final board = _Board(scope);
    final all = [for (final s in board.spots) if (board.visible(s, null)) s];
    if (all.isEmpty) return false;
    double dist(_Spot s) => (s.rect.center - _rect.center).distance;
    // même rangée, sinon même zone au même endroit, sinon le contenu plutôt que le menu
    final same = _section == null ? const <_Spot>[] : [for (final s in all) if (_sectionKey(s.section) == _section) s];
    final _Spot pick;
    if (same.isNotEmpty) {
      pick = same.reduce((a, b) => (_along(b) - _at).abs() < (_along(a) - _at).abs() ? b : a);
    } else {
      var pool = [for (final s in all) if (_zone != null && identical(s.zone, _zone)) s];
      if (pool.isEmpty) pool = [for (final s in all) if (s.section != null) s];
      if (pool.isEmpty) pool = all;
      pick = pool.reduce((a, b) => dist(b) < dist(a) ? b : a);
    }
    pick.node.requestFocus();
    if (pick.node.context case final c?) revealFocused(c, animate: false);
    return true;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
