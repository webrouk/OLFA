import 'package:flutter/material.dart';

import '../../core/theme/olfa_colors.dart';

/// A country's flag as a bundled image (assets/flags/cc), so it looks the same
/// on every system — emoji flags are missing on some Android skins, Windows
/// and Linux, where they show as two letters.
class CountryFlag extends StatelessWidget {
  const CountryFlag(this.iso, {super.key, this.width = 24});

  /// From an emoji flag ("🇸🇦" → SA); anything else is drawn as text.
  static Widget fromEmoji(String emoji, {double width = 24}) {
    final iso = isoOfFlagEmoji(emoji);
    return iso == null ? Text(emoji, style: TextStyle(fontSize: width * 0.85)) : CountryFlag(iso, width: width);
  }

  final String iso;
  final double width;

  @override
  Widget build(BuildContext context) {
    final h = (width * 0.75).roundToDouble();
    return ExcludeSemantics(
      child: SizedBox(
        width: width,
        height: h,
        child: Image.asset(
          'assets/flags/cc/${iso.toLowerCase()}.png',
          width: width,
          height: h,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.medium,
          // an unknown code: a quiet placeholder with the letters
          errorBuilder: (context, _, __) => Container(
            alignment: Alignment.center,
            decoration: BoxDecoration(color: OlfaColors.gray, borderRadius: BorderRadius.circular(3)),
            child: Text(iso.toUpperCase(), style: TextStyle(fontSize: width * 0.32, fontWeight: FontWeight.w700, fontFamily: 'Montserrat')),
          ),
        ),
      ),
    );
  }
}

/// "🇸🇦" → "SA"; null when the text is not exactly one flag.
String? isoOfFlagEmoji(String s) {
  final r = s.trim().runes.toList();
  if (r.length != 2 || r.any((c) => c < 0x1F1E6 || c > 0x1F1FF)) return null;
  return String.fromCharCodes(r.map((c) => c - 0x1F1E6 + 65));
}
