import 'package:flutter/material.dart';

import '../theme/olfa_colors.dart';

enum OlfaLogoVariant { burgundy, black, symbolOnly }

/// The Meetedia symbol: two partners whose bodies form one shared heart.
/// App-icon variants never contain the "Meetedia" wordmark.
class OlfaLogo extends StatelessWidget {
  const OlfaLogo({
    super.key,
    this.size = 48,
    this.variant = OlfaLogoVariant.burgundy,
    this.symbolColor = OlfaColors.white,
  });

  final double size;
  final OlfaLogoVariant variant;
  final Color symbolColor;

  @override
  Widget build(BuildContext context) {
    final bg = switch (variant) {
      OlfaLogoVariant.burgundy => OlfaColors.primary,
      OlfaLogoVariant.black => OlfaColors.black,
      OlfaLogoVariant.symbolOnly => null,
    };
    return Semantics(
      label: 'Meetedia',
      image: true,
      child: SizedBox.square(
        dimension: size,
        child: CustomPaint(painter: _OlfaSymbolPainter(bg: bg, fg: symbolColor)),
      ),
    );
  }
}

class _OlfaSymbolPainter extends CustomPainter {
  _OlfaSymbolPainter({required this.bg, required this.fg});
  final Color? bg;
  final Color fg;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 48; // designed on a 48-unit grid
    if (bg != null) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(11 * s)),
        Paint()..color = bg!,
      );
    }
    canvas.save();
    canvas.scale(s);
    canvas.translate(0, 1);
    final fill = Paint()..color = fg;
    canvas.drawCircle(const Offset(17.2, 11.4), 3.4, fill);
    canvas.drawCircle(const Offset(30.8, 11.4), 3.4, fill);
    final heart = Path()
      ..moveTo(24, 38.2)
      ..lineTo(13.4, 27.6)
      ..arcToPoint(const Offset(21.9, 19.1), radius: const Radius.circular(6))
      ..lineTo(24, 21.2)
      ..lineTo(26.1, 19.1)
      ..arcToPoint(const Offset(34.6, 27.6), radius: const Radius.circular(6))
      ..close();
    canvas.drawPath(
      heart,
      Paint()
        ..color = fg
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_OlfaSymbolPainter old) => old.bg != bg || old.fg != fg;
}

/// Full logo lockup: symbol separated from the bilingual wordmark.
class OlfaWordmark extends StatelessWidget {
  const OlfaWordmark({super.key, this.color = OlfaColors.white, this.scale = 1});
  final Color color;
  final double scale;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'ميتيديا',
          textDirection: TextDirection.rtl,
          style: TextStyle(
            fontFamily: 'Rubik',
            fontWeight: FontWeight.w800,
            fontSize: 46 * scale,
            height: 1.1,
            color: color,
          ),
        ),
        SizedBox(height: 6 * scale),
        Text(
          'Meetedia',
          textDirection: TextDirection.ltr,
          style: TextStyle(
            fontFamily: 'Montserrat',
            fontWeight: FontWeight.w600,
            fontSize: 15 * scale,
            letterSpacing: 6.3 * scale,
            color: color.withValues(alpha: 0.9),
          ),
        ),
      ],
    );
  }
}

/// The name written by hand, as a signature: "Meetedia" in a script face
/// (Great Vibes, SIL OFL) appears from left to right as if the pen were
/// moving, then a single swash is drawn beneath it. Always the Latin name
/// (it is a signature), in every language. Shown at once, without motion,
/// when the phone asks for reduced motion.
class SignatureWordmark extends StatefulWidget {
  const SignatureWordmark({super.key, this.color = OlfaColors.white, this.fontSize = 66, this.duration = const Duration(milliseconds: 2000)});
  final Color color;
  final double fontSize;
  final Duration duration;

  @override
  State<SignatureWordmark> createState() => _SignatureWordmarkState();
}

class _SignatureWordmarkState extends State<SignatureWordmark> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: widget.duration);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.of(context).disableAnimations) {
      _c.value = 1;
    } else if (!_c.isAnimating && _c.value == 0) {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = Text(
      'Meetedia',
      textDirection: TextDirection.ltr,
      style: TextStyle(fontFamily: 'GreatVibes', fontSize: widget.fontSize, height: 1.15, color: widget.color),
    );
    return Semantics(
      label: 'Meetedia',
      image: true,
      child: ExcludeSemantics(
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final t = _c.value;
            // the letters take the first 80 % of the time, the swash the last 40 %
            final write = Curves.easeInOutCubic.transform((t / 0.8).clamp(0.0, 1.0));
            final swash = Curves.easeOut.transform(((t - 0.6) / 0.4).clamp(0.0, 1.0));
            return Column(mainAxisSize: MainAxisSize.min, children: [
              // a moving edge, slightly soft like wet ink, uncovers the name left to right (a mask, not a colour)
              ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (r) => LinearGradient(
                  colors: const [Color(0xFFFFFFFF), Color(0xFFFFFFFF), Color(0x00FFFFFF), Color(0x00FFFFFF)],
                  stops: [0, write, (write + 0.05).clamp(0.0, 1.0), 1],
                ).createShader(r),
                child: text,
              ),
              CustomPaint(size: Size(widget.fontSize * 3.4, widget.fontSize * 0.22), painter: _SwashPainter(swash, widget.color)),
            ]);
          },
        ),
      ),
    );
  }
}

class _SwashPainter extends CustomPainter {
  _SwashPainter(this.progress, this.color);
  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size s) {
    if (progress <= 0) return;
    final p = Path()
      ..moveTo(s.width * 0.08, s.height * 0.75)
      ..cubicTo(s.width * 0.35, s.height * 0.15, s.width * 0.7, s.height * 0.1, s.width * 0.9, s.height * 0.45)
      ..quadraticBezierTo(s.width * 0.96, s.height * 0.7, s.width * 0.86, s.height * 0.55);
    final m = p.computeMetrics().first;
    canvas.drawPath(
      m.extractPath(0, m.length * progress),
      Paint()
        ..color = color.withValues(alpha: 0.85)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_SwashPainter old) => old.progress != progress || old.color != color;
}
