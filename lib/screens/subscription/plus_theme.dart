import 'package:flutter/material.dart';

/// The Plus section's own palette.
///
/// ── WHY THIS IGNORES ThemeProvider ──────────────────────────────────
///
/// Every other screen in the app follows light/dark. This one does not,
/// and that is the design rather than an oversight: the membership
/// section is black and gold in both modes, the way a card in a wallet
/// is the same card indoors and out.
///
/// It is also the only way the gold works. Gold on white is a beige
/// smudge - it needs a dark ground to read as metal, and the gradient
/// card at the top of the section IS the product. A light variant of
/// it would be a different, worse thing rather than the same thing
/// adapted.
///
/// Confined to lib/screens/subscription/ on purpose. A PlusBadge drawn
/// on somebody's profile is in the profile's world and uses
/// MembershipTier.colour, not these.
abstract final class PlusPalette {
  const PlusPalette._();

  /// The ground. Pure black, not #121212: the gradient card and the
  /// gold hairlines both lose their glow against a lifted black.
  static const Color background = Color(0xFF000000);

  /// Rows, tiles and the filter pills.
  static const Color card = Color(0xFF161616);

  /// A tile sitting on top of [card] - the icon chips in Perks.
  static const Color chip = Color(0xFF212121);

  static const Color line = Color(0xFF2A2A2A);

  static const Color text = Color(0xFFFFFFFF);
  static const Color subtext = Color(0xFF9C9C9C);

  /// The brand gold, as a solid. The same value as
  /// MembershipTier.supercharged.colour, and deliberately so: the top
  /// tier wears the section's colour.
  static const Color gold = Color(0xFFAE9159);

  /// Gold for TEXT on black. [gold] itself is too dark to read at
  /// label size against #000 - this is the same hue lifted until it
  /// clears contrast.
  static const Color goldText = Color(0xFFC9A96A);

  /// The membership card, and the primary buttons.
  ///
  /// Lit from the top left, which is what makes it read as a pressed
  /// metal card rather than a flat tan rectangle.
  static const LinearGradient goldCard = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFDBC693), Color(0xFFC2A264)],
  );

  /// The PLUS badge's plate.
  ///
  /// Separate from [goldCard] because it is a different object at a
  /// different size. The card is a broad surface and wants a soft
  /// corner-to-corner wash; the badge is 100pt wide, and that same
  /// wash across it reads as a flat tan rectangle. A bright band just
  /// left of centre is what makes something this small look struck
  /// rather than filled.
  static const LinearGradient goldPlate = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [
      Color(0xFF9E7C38),
      Color(0xFFF2DEAC),
      Color(0xFFC9A75F),
      Color(0xFF8E6E30),
    ],
    stops: [0.0, 0.34, 0.62, 1.0],
  );

  /// What sits ON the gold card. Near-black rather than black, so the
  /// card does not look like a hole punched in the page.
  static const Color onGold = Color(0xFF14110A);
}

/// How much room the bottom of a Plus tab has to leave clear.
///
/// The section hides the shell's bottom bar entirely - it draws its own
/// header and its own tabs, and a third row of navigation under that
/// read as two apps stacked - so there is no bar to clear here, only
/// the home indicator.
///
/// One function rather than the number in three tabs, because the three
/// have to agree: a tab that leaves more draws a gap, one that leaves
/// less puts its last card under the gesture area.
double plusTabBottomInset(BuildContext context) =>
    MediaQuery.paddingOf(context).bottom + 24;
