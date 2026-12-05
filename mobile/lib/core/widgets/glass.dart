import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;

import '../theme/olfa_colors.dart';
import '../theme/olfa_spacing.dart';
import '../theme/olfa_typography.dart';
import 'buttons.dart';

/// A pane of dark frosted glass — the same material as the floating tab bar:
/// blur (σ 18) with a little saturation behind, brand black at 70 %, a thin
/// translucent border, a faint light rim on top and a soft shadow (solid
/// colours, no gradients). High contrast → opaque black.
class OlfaGlass extends StatelessWidget {
  const OlfaGlass({super.key, required this.radius, required this.child, this.opaque});
  final BorderRadius radius;
  final Widget child;

  /// null → follows the system "increase contrast" setting.
  final bool? opaque;

  @override
  Widget build(BuildContext context) {
    final solid = opaque ?? MediaQuery.highContrastOf(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(color: OlfaColors.black.withValues(alpha: 0.22), blurRadius: 26, offset: const Offset(0, 10)),
          BoxShadow(color: OlfaColors.black.withValues(alpha: 0.10), blurRadius: 6, offset: const Offset(0, 2)),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: solid ? ImageFilter.blur() : ImageFilter.compose(outer: saturate(1.4), inner: ImageFilter.blur(sigmaX: 18, sigmaY: 18)),
          child: Stack(children: [
            Positioned.fill(child: ColoredBox(color: solid ? OlfaColors.black : OlfaColors.black.withValues(alpha: 0.70))),
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(decoration: BoxDecoration(borderRadius: radius, border: Border.all(color: OlfaColors.white.withValues(alpha: solid ? 0.30 : 0.14)))),
              ),
            ),
            if (!solid)
              Positioned(
                top: 0.5,
                left: 0,
                right: 0,
                child: Center(child: FractionallySizedBox(widthFactor: 0.6, child: SizedBox(height: 1, child: ColoredBox(color: OlfaColors.white.withValues(alpha: 0.22))))),
              ),
            child,
          ]),
        ),
      ),
    );
  }

  static ColorFilter saturate(double s) {
    const r = 0.2126, g = 0.7152, b = 0.0722;
    final i = 1 - s;
    return ColorFilter.matrix(<double>[
      r * i + s, g * i, b * i, 0, 0,
      r * i, g * i + s, b * i, 0, 0,
      r * i, g * i, b * i + s, 0, 0,
      0, 0, 0, 1, 0,
    ]);
  }
}

/// The page's main action (Continue · Save · Send …) floating in a glass
/// capsule at the bottom, like the tab bar: it stays in place while the
/// content scrolls under it, sits above the home indicator and rises with the
/// keyboard. Text buttons, outlined buttons and text inside turn light so they
/// read on the dark glass; the primary button stays brand burgundy.
class GlassActionBar extends StatelessWidget {
  const GlassActionBar({super.key, required this.child, this.secondary});
  final Widget child;

  /// A quieter choice ("Later", "Have an account? Sign in"): a plain word
  /// under the glass button, never a second button.
  final Widget? secondary;

  /// Height the [secondary] line takes under the capsule.
  static const double secondaryHeight = 40;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onGlass = OlfaColors.white;
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 10),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
       Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 14, 0),
        child: OlfaGlass(
          radius: OlfaRadius.all(30),
          child: Theme(
            data: theme.copyWith(
              textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: onGlass, textStyle: context.type.bodyMedium.copyWith(fontWeight: FontWeight.w600))),
              outlinedButtonTheme: OutlinedButtonThemeData(
                style: OutlinedButton.styleFrom(foregroundColor: onGlass, side: BorderSide(color: onGlass.withValues(alpha: 0.45)), shape: RoundedRectangleBorder(borderRadius: OlfaRadius.all(OlfaRadius.button))),
              ),
              iconButtonTheme: IconButtonThemeData(style: IconButton.styleFrom(foregroundColor: onGlass)),
            ),
            child: DefaultTextStyle.merge(
              style: TextStyle(color: onGlass.withValues(alpha: 0.85)),
              child: IconTheme.merge(data: IconThemeData(color: onGlass), child: OnGlass(child: Padding(padding: const EdgeInsets.all(6), child: child))),
            ),
          ),
        ),
       ),
       if (secondary != null)
        SizedBox(
          height: secondaryHeight,
          child: Center(
            child: TextButtonTheme(
              data: TextButtonThemeData(
                style: TextButton.styleFrom(
                  foregroundColor: OlfaColors.primary,
                  minimumSize: const Size(44, 36),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  textStyle: context.type.bodyMedium.copyWith(fontWeight: FontWeight.w600),
                  overlayColor: OlfaColors.primary.withValues(alpha: 0.06),
                ),
              ),
              child: secondary!,
            ),
          ),
        ),
      ]),
    );
  }
}

/// Scrolling content with a [GlassActionBar] floating over its bottom. The
/// scroll view gets exactly the room the bar takes (measured), so the last
/// field is never hidden under it.
///
/// On a page that scrolls, the bar keeps out of the way: hidden at the top,
/// it slides in as the member scrolls down, stays at the end of the page, and
/// steps aside again when they scroll back up. It is always shown when the
/// page fits the screen, when [ready] is true (everything needed is filled
/// in), with the keyboard open and for screen-reader / switch users.
class GlassActionLayout extends StatefulWidget {
  const GlassActionLayout({super.key, required this.builder, required this.action, this.secondary, this.ready = false});

  /// Builds the scrollable content; apply the given bottom padding to it.
  final Widget Function(BuildContext context, double bottomPadding) builder;
  final Widget? action;
  final Widget? secondary;
  final bool ready;

  @override
  State<GlassActionLayout> createState() => _GlassActionLayoutState();
}

class _GlassActionLayoutState extends State<GlassActionLayout> {
  final _barKey = GlobalKey();
  double _bar = 96;
  bool _scrollable = false;
  bool _atEnd = false;
  bool _down = false; // last user scroll went down the page

  void _measure() {
    final h = _barKey.currentContext?.size?.height;
    if (h != null && (h - _bar).abs() > 0.5 && mounted) setState(() => _bar = h);
  }

  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    bool? down;
    if (n is UserScrollNotification) {
      // reverse = the content moves up = the member scrolls down the page
      if (n.direction == ScrollDirection.reverse) down = true;
      if (n.direction == ScrollDirection.forward) down = false;
    }
    _apply(n.metrics, down: down);
    return false;
  }

  void _apply(ScrollMetrics m, {bool? down}) {
    final scrollable = m.maxScrollExtent > 40;
    final atEnd = m.pixels >= m.maxScrollExtent - 80;
    final d = down ?? _down;
    if (scrollable != _scrollable || atEnd != _atEnd || d != _down) {
      setState(() {
        _scrollable = scrollable;
        _atEnd = atEnd;
        _down = d;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.action == null) return widget.builder(context, 24 + MediaQuery.paddingOf(context).bottom);
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    final mq = MediaQuery.of(context);
    final keyboard = mq.viewInsets.bottom > 0;
    final shown = !_scrollable || _atEnd || _down || widget.ready || keyboard || mq.accessibleNavigation;
    final reduce = mq.disableAnimations;
    // Below and beside the capsule the screen is solid white down to its edge, so
    // no content ever shows under the action bar (it only passes behind the glass).
    final gap = (mq.padding.bottom < 10 ? 10.0 : mq.padding.bottom) + (widget.secondary == null ? 0 : GlassActionBar.secondaryHeight);
    return Stack(children: [
      Positioned.fill(
        child: NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: (n) {
              // content grew or shrank (a chapter switched, an error appeared): re-check
              if (n.depth == 0 && n.metrics.axis == Axis.vertical) _apply(n.metrics);
              return false;
            },
            child: widget.builder(context, _bar + 16),
          ),
        ),
      ),
      Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        height: _bar,
        child: IgnorePointer(
          child: AnimatedOpacity(
            opacity: shown ? 1 : 0,
            duration: Duration(milliseconds: reduce ? 0 : 220),
            child: CustomPaint(painter: _AroundCapsule(gap: gap, side: 14, radius: 30)),
          ),
        ),
      ),
      Positioned(
        left: 0,
        right: 0,
        bottom: 0,
        child: IgnorePointer(
          ignoring: !shown,
          child: AnimatedSlide(
            offset: shown || reduce ? Offset.zero : const Offset(0, 1.25),
            duration: const Duration(milliseconds: 260),
            curve: shown ? Curves.easeOutCubic : Curves.easeInCubic,
            child: AnimatedOpacity(
              opacity: shown ? 1 : 0,
              duration: Duration(milliseconds: reduce ? 120 : 200),
              child: KeyedSubtree(key: _barKey, child: GlassActionBar(secondary: widget.secondary, child: widget.action!)),
            ),
          ),
        ),
      ),
    ]);
  }
}

/// A glass capsule pinned to the bottom of the screen (like the tab bar), with
/// the band around it solid white down to the edge — for action rows that are
/// not a form button (e.g. pass · like · compliment on a profile).
class PinnedGlassBar extends StatelessWidget {
  const PinnedGlassBar({super.key, required this.child, this.radius = 36});
  final Widget child;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final gap = bottom < 10 ? 10.0 : bottom;
    return CustomPaint(
      painter: _AroundCapsule(gap: gap, side: 14, radius: radius),
      child: Padding(
        padding: EdgeInsets.fromLTRB(14, 0, 14, gap),
        child: OlfaGlass(radius: OlfaRadius.all(radius), child: Padding(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7), child: child)),
      ),
    );
  }
}

/// White everywhere in the bar's band except the capsule itself.
class _AroundCapsule extends CustomPainter {
  const _AroundCapsule({required this.gap, required this.side, required this.radius});
  final double gap;
  final double side;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final capsule = RRect.fromLTRBR(side, 0, size.width - side, size.height - gap, Radius.circular(radius));
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addRRect(capsule);
    canvas.drawPath(path, Paint()..color = OlfaColors.white);
  }

  @override
  bool shouldRepaint(_AroundCapsule old) => old.gap != gap || old.side != side || old.radius != radius;
}
