import 'package:flutter/widgets.dart';

/// How wide to decode an image that is drawn at some logical width.
///
/// ── WHY THIS IS NOT A CONSTANT ──────────────────────────────────────
///
/// Flutter decodes a network image at its SOURCE size unless told
/// otherwise and holds the result in memory at four bytes a pixel, so
/// an uncapped feed is measured in hundreds of megabytes. Capping it is
/// not the hard part - most of this app already does, with expressions
/// like `44 * devicePixelRatioOf(context)`.
///
/// The feed's own photos were the exception: a flat 1400, with a note
/// calling it "about a phone's screen width in physical pixels". It is,
/// on a 3x 466pt handset. A 390pt phone at 3x draws 1170 and a 2x phone
/// draws 828, so those were decoding 1.4x and 2.9x the pixels they can
/// possibly show. That is paid twice - in memory for every photo the
/// feed is holding at once, and in decode time on the raster thread,
/// which is the one that shows up as a stutter while scrolling.
///
/// [max] is a ceiling rather than a target: on a tablet or an unfolded
/// phone the honest answer gets large, and the ceiling is the thing
/// protecting memory. A slightly soft photo on a big screen is a far
/// better trade than a feed the OS kills.
///
/// [min] stops a mid-layout call, where the width is briefly zero or a
/// pixel, from pinning a thumbnail-sized decode into the image cache
/// under the full-size key.
int decodeWidthFor(
  BuildContext context, {
  double? logicalWidth,
  int min = 320,
  int max = 1400,
}) {
  final width = logicalWidth ?? MediaQuery.sizeOf(context).width;
  final pixels = width * MediaQuery.devicePixelRatioOf(context);

  return clampDecodeWidth(pixels, min: min, max: max);
}

/// How wide to decode an image whose drawn size the LAYOUT fixes.
///
/// [decodeWidthFor]'s floor of 320 is there because a width MEASURED
/// mid-layout is briefly zero or one, and a decode pinned at that size
/// under the full-size key is worse than a large one. A literal in the
/// source cannot do that, so an avatar drawn at 24 may be decoded at
/// 24 points' worth of pixels and no more.
///
/// That floor is the whole reason this exists: applied to the small
/// fixed boxes around the app it would have decoded a 10px club badge
/// at 320, which is most of the waste it was meant to prevent.
int decodeWidthAt(BuildContext context, double logicalWidth) =>
    clampDecodeWidth(
      logicalWidth * MediaQuery.devicePixelRatioOf(context),
      min: 1,
    );

/// The arithmetic of [decodeWidthFor], without a BuildContext.
///
/// Separate so it can be tested directly: the interesting behaviour is
/// the clamping and the handling of a nonsense width, and neither of
/// those needs a widget tree to exercise.
int clampDecodeWidth(double pixels, {int min = 320, int max = 1400}) {
  // A NaN or an infinity reaches here from an unbounded layout, and
  // `round()` throws on both. The ceiling is the safe answer: it is
  // what the feed decoded at before any of this existed.
  if (!pixels.isFinite || pixels <= 0) return max;

  final rounded = pixels.round();

  if (rounded < min) return min;
  if (rounded > max) return max;

  return rounded;
}
