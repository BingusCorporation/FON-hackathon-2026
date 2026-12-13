import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

class ProgramentorBackground extends StatelessWidget {
  const ProgramentorBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final middleOwlSize = (constraints.maxWidth * 0.12)
            .clamp(96.0, 140.0)
            .toDouble();

        return Stack(
          fit: StackFit.expand,
          children: [
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF080B12), Color(0xFF0C1422)],
                ),
              ),
            ),
            Positioned(
              top: 28,
              right: 72,
              width: 280,
              height: 210,
              child: SvgPicture.asset(
                'resources/sovaVelika.svg',
                fit: BoxFit.contain,
                colorFilter: const ColorFilter.mode(
                  Color(0x2EFFC857),
                  BlendMode.srcIn,
                ),
              ),
            ),
            Positioned(
              left: 24,
              bottom: 20,
              width: 240,
              height: 180,
              child: SvgPicture.asset(
                'resources/sovaSrednja.svg',
                fit: BoxFit.contain,
                colorFilter: const ColorFilter.mode(
                  Color(0x315A9BFF),
                  BlendMode.srcIn,
                ),
              ),
            ),
            for (final owl in const [
              (
                alignment: Alignment(-0.56, -0.24),
                tint: Color(0x235A9BFF),
                scale: 0.72,
              ),
              (
                alignment: Alignment(-0.02, 0.04),
                tint: Color(0x20FFC857),
                scale: 1.0,
              ),
              (
                alignment: Alignment(0.54, -0.36),
                tint: Color(0x235A9BFF),
                scale: 0.82,
              ),
            ])
              Align(
                alignment: owl.alignment,
                child: SvgPicture.asset(
                  'resources/sovaSrednja.svg',
                  width: middleOwlSize * owl.scale,
                  height: middleOwlSize * owl.scale * 0.75,
                  fit: BoxFit.contain,
                  colorFilter: ColorFilter.mode(owl.tint, BlendMode.srcIn),
                ),
              ),
            child,
          ],
        );
      },
    );
  }
}

class ProgramentorWordmark extends StatelessWidget {
  const ProgramentorWordmark({
    super.key,
    this.fontSize = 22,
    this.textAlign = TextAlign.start,
  });

  final double fontSize;
  final TextAlign textAlign;

  @override
  Widget build(BuildContext context) {
    const name = 'programentor';
    const blue = Color(0xFF78AEFF);
    const yellow = Color(0xFFFFCF68);

    return Semantics(
      label: 'Programentor',
      child: ExcludeSemantics(
        child: Text.rich(
          TextSpan(
            children: [
              for (var index = 0; index < name.length; index++)
                TextSpan(
                  text: name[index],
                  style: TextStyle(color: index.isEven ? blue : yellow),
                ),
            ],
          ),
          textAlign: textAlign,
          style: TextStyle(
            fontSize: fontSize,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.8,
            height: 1.1,
          ),
        ),
      ),
    );
  }
}
