import 'package:flutter/material.dart';

/// The partner brand marks, drawn as widgets so they stay crisp at any size
/// and ship without binary assets.
///
/// They are presentation marks only: no payment data, no network call.
class BrandLogos extends StatelessWidget {
  final double size;
  final String? caption;

  const BrandLogos({super.key, this.size = 64, this.caption});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            OrangeLogo(size: size),
            SizedBox(width: size * 0.30),
            AirtelLogo(size: size),
          ],
        ),
        if (caption != null) ...[
          SizedBox(height: size * 0.22),
          Text(
            caption!,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  letterSpacing: 0.3,
                ),
          ),
        ],
      ],
    );
  }
}

/// Orange wordmark: orange square, white lowercase "orange" with a TM.
class OrangeLogo extends StatelessWidget {
  final double size;

  const OrangeLogo({super.key, this.size = 64});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Orange',
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: const Color(0xFFFF7900),
          borderRadius: BorderRadius.circular(size * 0.18),
          boxShadow: const [
            BoxShadow(
                color: Color(0x14000000), blurRadius: 8, offset: Offset(0, 3)),
          ],
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: size * 0.09),
          child: Align(
            alignment: Alignment.bottomLeft,
            child: Padding(
              padding: EdgeInsets.only(bottom: size * 0.15),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.bottomLeft,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'orange',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: size * 0.30,
                        fontWeight: FontWeight.w600,
                        height: 1,
                        letterSpacing: -0.6,
                      ),
                    ),
                    Padding(
                      padding: EdgeInsets.only(top: size * 0.02, left: 1),
                      child: Text(
                        'TM',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: size * 0.075,
                          fontWeight: FontWeight.w600,
                          height: 1,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Airtel Africa mark: red square, white swoosh over "airtel" / "africa".
class AirtelLogo extends StatelessWidget {
  final double size;

  const AirtelLogo({super.key, this.size = 64});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Airtel Africa',
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: const Color(0xFFE40000),
          borderRadius: BorderRadius.circular(size * 0.18),
          boxShadow: const [
            BoxShadow(
                color: Color(0x14000000), blurRadius: 8, offset: Offset(0, 3)),
          ],
        ),
        padding: EdgeInsets.symmetric(
            horizontal: size * 0.12, vertical: size * 0.09),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              height: size * 0.28,
              width: size * 0.40,
              child: CustomPaint(painter: _AirtelMarkPainter()),
            ),
            SizedBox(height: size * 0.02),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                'airtel',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: size * 0.26,
                  fontWeight: FontWeight.w700,
                  height: 1,
                  letterSpacing: -0.8,
                ),
              ),
            ),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                'africa',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: size * 0.16,
                  fontWeight: FontWeight.w500,
                  height: 1.1,
                  letterSpacing: 0.8,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// White crescent: the abstract swirl at the top of the Airtel mark.
class _AirtelMarkPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.white;
    final outer = Path()
      ..addOval(Rect.fromLTWH(0, 0, size.width, size.height));
    final inner = Path()
      ..addOval(Rect.fromLTWH(size.width * 0.34, size.height * 0.28,
          size.width * 0.86, size.height * 0.86));
    canvas.drawPath(
        Path.combine(PathOperation.difference, outer, inner), paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
