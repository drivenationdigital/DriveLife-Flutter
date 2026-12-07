import 'package:drivelife/utils/image_decode.dart';
import 'package:flutter_test/flutter_test.dart';

/// What size a feed photo is decoded at.
///
/// ── WHAT THIS GUARDS ────────────────────────────────────────────────
///
/// A decoded image costs four bytes a pixel and the feed holds several
/// at once, so this number is the difference between a feed that
/// scrolls and one the OS kills. It used to be a flat 1400 whatever
/// phone was running it.
///
/// Both ends matter. Too high and a 2x phone decodes nearly three
/// times the pixels it can draw; too low and the photo is visibly
/// soft, which is the thing people notice first.
void main() {
  test('asks for what the screen can actually draw', () {
    // 390pt at 3x. The number that was being over-decoded by 40%.
    expect(clampDecodeWidth(1170), 1170);
  });

  test('a 2x phone asks for far less than the old constant', () {
    // 414pt at 2x. 828 against 1400 is less than half the pixels, and
    // this is the common mid-range handset rather than an edge case.
    expect(clampDecodeWidth(828), 828);
  });

  test('a big screen is capped rather than honoured', () {
    // A tablet at 2x. The ceiling is what protects memory, and a
    // slightly soft photo on a large screen is the better trade.
    expect(clampDecodeWidth(2048), 1400);
  });

  test('a tiny width is floored, not taken at face value', () {
    // Mid-layout a width can be a pixel or two. Decoding at that would
    // put a thumbnail in the image cache under the full-size key, so
    // the real photo arrives blurred and stays blurred.
    expect(clampDecodeWidth(2), 320);
  });

  test('an unbounded layout falls back to the ceiling', () {
    // round() throws on both of these, and the feed rendering nothing
    // is worse than it decoding big for one frame.
    expect(clampDecodeWidth(double.infinity), 1400);
    expect(clampDecodeWidth(double.nan), 1400);
  });

  test('a zero or negative width falls back rather than flooring', () {
    // Zero is not a small screen, it is no answer yet.
    expect(clampDecodeWidth(0), 1400);
    expect(clampDecodeWidth(-100), 1400);
  });

  test('the caller can set its own bounds', () {
    // An avatar wants nothing like a feed photo's ceiling.
    expect(clampDecodeWidth(500, min: 64, max: 132), 132);
  });
}
