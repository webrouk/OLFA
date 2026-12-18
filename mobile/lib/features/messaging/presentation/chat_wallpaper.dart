import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Meetedia's chat wallpaper (v0.63): white, with a quiet pattern of the app's
/// own signs — two linked rings, a heart, a speech bubble, a small sparkle and
/// a dot — in a very light grey, the way messaging apps give chats a texture
/// without competing with the bubbles. Deterministic (the same layout on every
/// phone and every rebuild), drawn once and cached by a RepaintBoundary.
class ChatWallpaper extends StatelessWidget {
  const ChatWallpaper({super.key});

  /// Background of the chat behind the pattern.
  static const background = Color(0xFFFFFFFF);

  /// Ink of the signs: black at a very low opacity (monochrome identity).
  static const ink = Color(0x10000000);

  @override
  Widget build(BuildContext context) {
    return const ExcludeSemantics(
      child: RepaintBoundary(
        child: ColoredBox(color: background, child: CustomPaint(painter: _WallpaperPainter(), size: Size.infinite)),
      ),
    );
  }
}

class _WallpaperPainter extends CustomPainter {
  const _WallpaperPainter();

  static const _tile = 132.0;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = ChatWallpaper.ink
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final fill = Paint()..color = ChatWallpaper.ink;

    // one 132 × 132 tile with six signs, offset every other row (a brick
    // layout reads less like a grid)
    const signs = <(_Sign, double, double, double, double)>[
      // sign, x, y, size, rotation (radians)
      (_Sign.rings, 22, 26, 22, -0.25),
      (_Sign.heart, 86, 18, 16, 0.2),
      (_Sign.bubble, 104, 76, 18, -0.12),
      (_Sign.sparkle, 52, 70, 10, 0),
      (_Sign.heart, 20, 104, 12, -0.35),
      (_Sign.dot, 70, 116, 2.4, 0),
    ];
    final rows = (size.height / _tile).ceil() + 1;
    final cols = (size.width / _tile).ceil() + 1;
    for (var r = 0; r < rows; r++) {
      final shift = r.isOdd ? _tile / 2 : 0.0;
      for (var c = -1; c < cols; c++) {
        final ox = c * _tile + shift, oy = r * _tile;
        for (final (sign, x, y, s, rot) in signs) {
          canvas
            ..save()
            ..translate(ox + x, oy + y)
            ..rotate(rot);
          _draw(canvas, sign, s, stroke, fill);
          canvas.restore();
        }
      }
    }
  }

  void _draw(Canvas canvas, _Sign sign, double s, Paint stroke, Paint fill) {
    switch (sign) {
      case _Sign.rings:
        // two linked rings: marriage
        final r = s * 0.42;
        canvas
          ..drawCircle(Offset(-r * 0.55, 0), r, stroke)
          ..drawCircle(Offset(r * 0.55, 0), r, stroke);
      case _Sign.heart:
        final w = s / 2;
        final p = Path()
          ..moveTo(0, w * 0.9)
          ..cubicTo(-w * 1.25, 0, -w * 0.75, -w * 1.05, 0, -w * 0.4)
          ..cubicTo(w * 0.75, -w * 1.05, w * 1.25, 0, 0, w * 0.9)
          ..close();
        canvas.drawPath(p, stroke);
      case _Sign.bubble:
        final w = s / 2;
        final rr = RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: s, height: s * 0.72), Radius.circular(w * 0.45));
        final p = Path()
          ..addRRect(rr)
          ..moveTo(-w * 0.45, s * 0.36)
          ..lineTo(-w * 0.62, s * 0.62)
          ..lineTo(-w * 0.1, s * 0.36);
        canvas.drawPath(p, stroke);
      case _Sign.sparkle:
        final p = Path();
        for (var i = 0; i < 4; i++) {
          final a = i * math.pi / 2;
          p
            ..moveTo(0, 0)
            ..lineTo(math.cos(a) * s / 2, math.sin(a) * s / 2);
        }
        canvas.drawPath(p, stroke);
      case _Sign.dot:
        canvas.drawCircle(Offset.zero, s, fill);
    }
  }

  @override
  bool shouldRepaint(_WallpaperPainter oldDelegate) => false;
}

enum _Sign { rings, heart, bubble, sparkle, dot }
