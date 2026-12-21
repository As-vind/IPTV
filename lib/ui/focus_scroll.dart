// Défilement qui suit la télécommande (ou le clavier) : la case choisie glisse à l'écran avec sa rangée entière,
// au lieu d'un saut sec qui laisse les affiches et le grand bandeau coupés.
import 'dart:math';

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Bloc à montrer en entier (rangée avec son titre, grand bandeau) quand un de ses éléments prend le focus.
class FocusSection extends StatelessWidget {
  final Widget child;
  const FocusSection({super.key, required this.child});
  @override
  Widget build(BuildContext context) => child;
}

/// Parcours aux flèches de toute l'application, avec le défilement ci-dessous.
class SmoothTraversalPolicy extends ReadingOrderTraversalPolicy {
  SmoothTraversalPolicy() : super(requestFocusCallback: focusAndReveal);

  /// Haut / bas depuis une rangée : on va toujours à la rangée voisine. Par défaut Flutter préfère la case
  /// alignée, quitte à sauter les rangées plus courtes (celle des genres, par exemple).
  @override
  bool inDirection(FocusNode currentNode, TraversalDirection direction) {
    if (direction == TraversalDirection.up || direction == TraversalDirection.down) {
      final scope = currentNode.nearestScope;
      final cur = scope?.focusedChild;
      final next = cur == null ? null : _nextRow(scope!, cur, direction == TraversalDirection.down);
      if (next != null) {
        invalidateScopeData(scope!);
        requestFocusCallback(next);
        return true;
      }
    }
    return super.inDirection(currentNode, direction);
  }

  FocusNode? _nextRow(FocusScopeNode scope, FocusNode cur, bool down) {
    final ctx = cur.context;
    if (ctx == null) return null;
    final section = _sectionOf(ctx);
    final list = _verticalListOf(ctx);
    if (section == null || list == null) return null;
    final from = _rectOf(section);
    if (from == null) return null;
    final here = cur.rect;
    FocusNode? best;
    var bestGap = double.infinity, bestDx = double.infinity;
    for (final n in scope.traversalDescendants) {
      final c = n.context;
      if (identical(n, cur) || c == null || !n.canRequestFocus || !identical(_verticalListOf(c), list)) continue;
      final sec = _sectionOf(c);
      if (identical(sec, section)) {
        // encore un élément au-dessus / au-dessous dans le même bloc : parcours habituel
        if (down ? n.rect.top >= here.bottom - 1 : n.rect.bottom <= here.top + 1) return null;
        continue;
      }
      final r = sec == null ? n.rect : _rectOf(sec);
      if (r == null) continue;
      final gap = down ? r.top - from.bottom : from.top - r.bottom;
      if (gap < -1) continue;
      final dx = (n.rect.center.dx - here.center.dx).abs();
      if (gap < bestGap - 2 || (gap <= bestGap + 2 && dx < bestDx)) {
        best = n;
        bestGap = gap;
        bestDx = dx;
      }
    }
    return best;
  }
}

Rect? _rectOf(RenderObject o) =>
    o is RenderBox && o.attached && o.hasSize ? o.localToGlobal(Offset.zero) & o.size : null;

RenderObject? _sectionOf(BuildContext context) {
  RenderObject? r;
  context.visitAncestorElements((e) {
    if (e.widget is! FocusSection) return true;
    r = e.renderObject;
    return false;
  });
  return r;
}

ScrollableState? _verticalListOf(BuildContext context) => Scrollable.maybeOf(context, axis: Axis.vertical);

const _kMove = Duration(milliseconds: 180);
DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);

void focusAndReveal(FocusNode node,
    {ScrollPositionAlignmentPolicy? alignmentPolicy, double? alignment, Duration? duration, Curve? curve}) {
  node.requestFocus();
  final ctx = node.context;
  if (ctx == null) return;
  // Flèche maintenue : on suit sans animation, sinon le défilement prend du retard sur la sélection.
  final now = DateTime.now();
  final fast = now.difference(_last) < _kMove;
  _last = now;
  revealFocused(ctx, animate: !fast);
}

/// Amène [context] à l'écran dans chacune des listes qui le contiennent.
void revealFocused(BuildContext context, {bool animate = true}) {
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
    final block = vertical && section != null && _isInside(section, box) ? section : target;
    final viewport = RenderAbstractViewport.maybeOf(inner);
    if (viewport != null) _reveal(pos, viewport, block, target, vertical ? 24 : 40, animate);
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

void _reveal(ScrollPosition pos, RenderAbstractViewport viewport, RenderObject block, RenderObject target, double margin, bool animate) {
  if (!pos.hasPixels || !pos.hasContentDimensions) return;
  (double, double) range(RenderObject o, double margin) => (
        viewport.getOffsetToReveal(o, 1, axis: pos.axis).offset + margin,
        viewport.getOffsetToReveal(o, 0, axis: pos.axis).offset - margin,
      );
  final (tLo, tHi) = range(target, identical(block, target) ? margin : 0);
  final (bLo, bHi) = range(block, margin);
  double fit(double v, double lo, double hi) => lo > hi ? min(hi + margin, lo) : v.clamp(lo, hi);
  // le bloc entier si possible, mais toujours la case choisie (bloc plus haut que l'écran)
  final to = fit(fit(pos.pixels, bLo, bHi), tLo, tHi);
  final goal = to.clamp(pos.minScrollExtent, pos.maxScrollExtent).toDouble();
  if ((goal - pos.pixels).abs() < 1) return;
  if (animate) {
    pos.animateTo(goal, duration: _kMove, curve: Curves.easeOutCubic);
  } else {
    pos.jumpTo(goal);
  }
}
