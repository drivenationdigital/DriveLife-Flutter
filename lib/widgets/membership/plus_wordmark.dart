import 'package:drivelife/screens/subscription/plus_theme.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:flutter/material.dart';

/// The gold PLUS lozenge that titles the membership section.
///
/// Drawn rather than an asset, because there is no artwork for it yet.
/// When a designer hands over an SVG this becomes an SvgPicture and
/// nothing else changes.
///
/// shortcut: hand-drawn stand-in for the real wordmark, swap for the
/// SVG when artwork lands.
class PlusWordmark extends StatelessWidget {
  final double height;

  const PlusWordmark({super.key, this.height = 30});

  @override
  Widget build(BuildContext context) {
    return Transform(
      // The plate is a parallelogram, and the letters lean WITH it as
      // one lockup - which is what the design shows. An earlier version
      // skewed the plate and then counter-skewed the text to stand it
      // upright; that is a different badge, and not this one.
      transform: Matrix4.skewX(-0.18),
      alignment: Alignment.center,
      // ── NO `alignment:` ON THIS CONTAINER ─────────────────────────
      //
      // A Container given an alignment wraps its child in an Align,
      // and an Align with no width factor FILLS whatever it is given.
      // Inside the header's Expanded that was the whole screen, so the
      // badge stretched from edge to edge.
      //
      // Padding alone sizes it to the text, which is what a badge
      // should do. Do not add an alignment back to centre the text -
      // it is already centred by being the only child.
      child: Container(
        height: height,
        padding: EdgeInsets.symmetric(horizontal: height * 0.46),
        decoration: const BoxDecoration(gradient: PlusPalette.goldPlate),
        child: Center(
          // Center with no factors would fill too, but it is bounded by
          // the Container's own height and the padding, so it only
          // centres vertically - which is what is wanted.
          widthFactor: 1,
          child: Text(
            'PLUS',
            style: DlType.heading(
              fontSize: height * 0.66,
              fontWeight: FontWeight.w800,
              color: PlusPalette.onGold,
              letterSpacing: height * 0.015,
              height: 1,
            ),
          ),
        ),
      ),
    );
  }
}
