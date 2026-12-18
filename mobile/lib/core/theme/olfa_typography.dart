import 'package:flutter/material.dart';

import 'olfa_colors.dart';

/// Typography system: Arabic letters in Rubik, Latin letters and figures in
/// Montserrat — in every language. Every style names Montserrat first with
/// Rubik as its fallback, so in an Arabic sentence the Arabic is drawn in
/// Rubik while a Latin word, a price or a time inside it stays Montserrat
/// (and an Arabic name in the English app is Rubik, not a system font).
/// Weights: Regular 400 (body) · Medium 500 (subtitles) ·
/// SemiBold 600 (buttons, emphasis) · Bold 700 (headings).
class OlfaTypography {
  OlfaTypography._(this.family, this.isArabic);

  factory OlfaTypography.forLocale(Locale locale) {
    final ar = locale.languageCode == 'ar';
    return OlfaTypography._('Montserrat', ar);
  }

  final String family;
  final bool isArabic;

  // Rubik's Arabic is drawn at the same visual size as Montserrat, so the
  // Arabic steps are only half a point larger (Arabic needs a little more room).
  double _s(double ar, double en) => isArabic ? ar : en;

  /// Arabic glyphs come from here (Montserrat has none).
  static const fallback = <String>['Rubik'];

  TextStyle _t(double size, FontWeight w, {double h = 1.5, double ls = 0}) =>
      TextStyle(
        fontFamily: family,
        fontFamilyFallback: fallback,
        fontSize: size,
        fontWeight: w,
        height: h,
        letterSpacing: isArabic ? 0 : ls,
        color: OlfaColors.black,
      );

  TextStyle get display => _t(_s(32, 31), FontWeight.w700, h: 1.3, ls: -0.6);
  TextStyle get h1 => _t(_s(26.5, 26), FontWeight.w700, h: 1.35, ls: -0.5);
  TextStyle get h2 => _t(_s(21.5, 21), FontWeight.w700, h: 1.4);
  TextStyle get h3 => _t(_s(16.5, 16), FontWeight.w600, h: 1.45);
  TextStyle get bodyLarge => _t(_s(15.5, 15), FontWeight.w400, h: 1.65);
  TextStyle get bodyMedium => _t(_s(14.5, 14), FontWeight.w400, h: 1.65);
  TextStyle get bodySmall => _t(_s(13, 12.5), FontWeight.w400, h: 1.6);
  TextStyle get caption =>
      _t(_s(12.5, 12), FontWeight.w400, h: 1.55).copyWith(color: OlfaColors.textMuted);
  TextStyle get button => _t(_s(15.5, 15), FontWeight.w600, h: 1.3);
  TextStyle get inputLabel => _t(13, FontWeight.w500, h: 1.3);

  /// Numbers (counts, prices, ratings, timers) are always set in Montserrat,
  /// in every language, so figures line up the same way across the app.
  TextStyle number(double size, {FontWeight weight = FontWeight.w700, Color color = OlfaColors.black}) =>
      TextStyle(fontFamily: 'Montserrat', fontFamilyFallback: fallback, fontSize: size, fontWeight: weight, height: 1.25, color: color);

  TextTheme toTextTheme() => TextTheme(
        displayLarge: display,
        headlineLarge: h1,
        headlineMedium: h2,
        titleLarge: h3,
        titleMedium: h3,
        bodyLarge: bodyLarge,
        bodyMedium: bodyMedium,
        bodySmall: bodySmall,
        labelLarge: button,
        labelMedium: inputLabel,
        labelSmall: caption,
      );
}

extension OlfaTextX on BuildContext {
  OlfaTypography get type => OlfaTypography.forLocale(Localizations.localeOf(this));
}
