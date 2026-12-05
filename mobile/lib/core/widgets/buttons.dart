import 'package:flutter/material.dart';

import '../theme/olfa_colors.dart';
import '../theme/olfa_spacing.dart';
import 'motion.dart';

class _ButtonContent extends StatelessWidget {
  const _ButtonContent({required this.label, required this.loading, required this.icon, required this.spinner});
  final String label;
  final bool loading;
  final IconData? icon;
  final Color spinner;

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: spinner));
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[Icon(icon, size: 20), const SizedBox(width: 8)],
        Flexible(child: Text(label, overflow: TextOverflow.ellipsis, maxLines: 1)),
      ],
    );
  }
}

/// Filled burgundy button. `loading` disables it to prevent double submission.
class PrimaryButton extends StatelessWidget {
  const PrimaryButton({super.key, required this.label, required this.onPressed, this.loading = false, this.icon, this.expand = true, this.inverted = false});
  final String label;
  final VoidCallback? onPressed;
  final bool loading;
  final IconData? icon;
  final bool expand;
  final bool inverted; // white button on burgundy surfaces

  @override
  Widget build(BuildContext context) {
    if (OnGlass.isOn(context)) return _GlassPrimary(label: label, onPressed: onPressed, loading: loading, icon: icon, expand: expand);
    final style = FilledButton.styleFrom(
      minimumSize: Size(expand ? double.infinity : 0, OlfaSize.buttonHeight),
      padding: const EdgeInsets.symmetric(horizontal: 22),
      backgroundColor: inverted ? OlfaColors.white : null,
      foregroundColor: inverted ? OlfaColors.primary : null,
    );
    return PressScale(
      enabled: onPressed != null && !loading,
      child: FilledButton(
        style: style,
        onPressed: loading ? null : onPressed,
        child: _ButtonContent(label: label, loading: loading, icon: icon, spinner: inverted ? OlfaColors.primary : OlfaColors.white),
      ),
    );
  }
}

/// Marks a subtree as sitting on the dark frosted glass of an action bar:
/// [PrimaryButton] then drops its burgundy fill and becomes part of the glass.
class OnGlass extends InheritedWidget {
  const OnGlass({super.key, required super.child});
  static bool isOn(BuildContext context) => context.dependOnInheritedWidgetOfExactType<OnGlass>() != null;
  @override
  bool updateShouldNotify(OnGlass oldWidget) => false;
}

/// The main action on the glass bar: no red fill — white label on the glass,
/// with the icon in the brand colour (a burgundy disc, white glyph, so it
/// stays legible on the dark glass). Disabled: dimmed label, grey disc.
class _GlassPrimary extends StatelessWidget {
  const _GlassPrimary({required this.label, required this.onPressed, required this.loading, required this.icon, required this.expand});
  final String label;
  final VoidCallback? onPressed;
  final bool loading;
  final IconData? icon;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null && !loading;
    final text = Theme.of(context).textTheme.labelLarge ?? const TextStyle();
    final disc = AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      width: 34,
      height: 34,
      decoration: BoxDecoration(shape: BoxShape.circle, color: enabled || loading ? OlfaColors.primary : OlfaColors.white.withValues(alpha: 0.16)),
      alignment: Alignment.center,
      child: loading
          ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2, color: OlfaColors.white))
          : Icon(icon ?? Icons.arrow_forward_rounded, size: 18, color: OlfaColors.white.withValues(alpha: enabled ? 1 : 0.6)),
    );
    final content = Row(mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
      Flexible(
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: text.copyWith(color: OlfaColors.white.withValues(alpha: enabled ? 1 : 0.5), fontWeight: FontWeight.w600, fontSize: 16),
        ),
      ),
      const SizedBox(width: 12),
      disc,
    ]);
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      child: PressScale(
        enabled: enabled,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: enabled ? onPressed : null,
            borderRadius: OlfaRadius.all(24),
            splashColor: OlfaColors.white.withValues(alpha: 0.10),
            highlightColor: OlfaColors.white.withValues(alpha: 0.06),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: OlfaSize.buttonHeight, minWidth: expand ? double.infinity : 0),
              child: Padding(padding: const EdgeInsetsDirectional.fromSTEB(20, 6, 8, 6), child: content),
            ),
          ),
        ),
      ),
    );
  }
}

/// Outlined neutral button for secondary actions.
class SecondaryButton extends StatelessWidget {
  const SecondaryButton({super.key, required this.label, required this.onPressed, this.loading = false, this.icon, this.expand = true});
  final String label;
  final VoidCallback? onPressed;
  final bool loading;
  final IconData? icon;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    return PressScale(
      enabled: onPressed != null && !loading,
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(minimumSize: Size(expand ? double.infinity : 0, OlfaSize.buttonHeight), padding: const EdgeInsets.symmetric(horizontal: 18)),
        onPressed: loading ? null : onPressed,
        child: _ButtonContent(label: label, loading: loading, icon: icon, spinner: OlfaColors.primary),
      ),
    );
  }
}

enum OlfaIconStyle { plain, soft, elevated, filled }

/// 44×44 minimum tap target, consistent radius, semantic label required.
class OlfaIconButton extends StatelessWidget {
  const OlfaIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.style = OlfaIconStyle.plain,
    this.size = 44,
    this.circle = false,
    this.iconSize,
  });
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final OlfaIconStyle style;
  final double size;
  final bool circle;
  final double? iconSize;

  @override
  Widget build(BuildContext context) {
    final (bg, fg, border) = switch (style) {
      OlfaIconStyle.plain => (Colors.transparent, OlfaColors.black, null),
      OlfaIconStyle.soft => (OlfaColors.gray, OlfaColors.black, null),
      OlfaIconStyle.elevated => (OlfaColors.white, OlfaColors.black, const BorderSide(color: OlfaColors.gray)),
      OlfaIconStyle.filled => (OlfaColors.primary, OlfaColors.white, null),
    };
    final shape = circle
        ? CircleBorder(side: border ?? BorderSide.none)
        : RoundedRectangleBorder(borderRadius: OlfaRadius.all(14), side: border ?? BorderSide.none);
    return Tooltip(
      message: tooltip,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        enabled: onPressed != null,
        label: tooltip,
        child: Opacity(
          opacity: onPressed == null ? 0.35 : 1,
          child: PressScale(
            enabled: onPressed != null,
            child: Material(
              color: bg,
              shape: shape,
              child: InkWell(
                customBorder: shape,
                onTap: onPressed,
                child: SizedBox.square(dimension: size, child: Icon(icon, size: iconSize ?? size * 0.48, color: fg)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
