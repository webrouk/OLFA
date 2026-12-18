import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../core/theme/olfa_colors.dart';
import 'labels.dart';

/// A language's flag as a small rounded 3:2 rectangle with a hairline border
/// (white stripes stay visible on white). Decorative: the language name says it.
class LanguageFlag extends StatelessWidget {
  const LanguageFlag(this.code, {super.key, this.width = 36});
  final String code;
  final double width;

  @override
  Widget build(BuildContext context) {
    final asset = kLanguageFlagAssets[code];
    final h = width * 2 / 3;
    return ExcludeSemantics(
      child: Container(
        width: width,
        height: h,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(width * 0.12),
          border: Border.all(color: OlfaColors.gray, width: 1),
          color: OlfaColors.gray,
        ),
        child: asset == null ? null : SvgPicture.asset(asset, fit: BoxFit.cover, width: width, height: h),
      ),
    );
  }
}
