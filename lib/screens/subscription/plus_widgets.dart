import 'package:cached_network_image/cached_network_image.dart';
import 'package:drivelife/models/partner_discount.dart';
import 'package:drivelife/screens/subscription/plus_theme.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:drivelife/utils/image_decode.dart';
import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';

/// A partner's logo.
///
/// Always on a light panel, whatever the ground. Partner logos are
/// drawn for white paper and most of them have a dark wordmark in
/// them - dropping one straight onto this section's black makes about
/// half of the roster vanish.
///
/// ── THE FALLBACK IS A GLYPH, NOT THE NAME ───────────────────────────
///
/// Every place this is drawn already says who the partner is: the grid
/// card has the name directly underneath, the detail screen has it in
/// the offer line and the About heading. A name in the panel as well
/// meant the same words twice in two inches, which reads as a bug
/// rather than as a missing logo.
class PartnerLogo extends StatelessWidget {
  final PartnerDiscount discount;

  /// How tall the panel is. The width is whatever it is given.
  final double height;

  const PartnerLogo({super.key, required this.discount, this.height = 96});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: height,
      width: double.infinity,
      color: const Color(0xFFF2F2F2),
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: discount.logoUrl == null
          ? const _NoLogo()
          : CachedNetworkImage(
              imageUrl: discount.logoUrl!,
              fit: BoxFit.contain,
              memCacheWidth: decodeWidthFor(context),
              errorWidget: (_, _, _) => const _NoLogo(),
            ),
    );
  }
}

class _NoLogo extends StatelessWidget {
  const _NoLogo();

  @override
  Widget build(BuildContext context) =>
      const Icon(Icons.image_outlined, size: 26, color: Color(0xFFB4B4B4));
}

/// A selectable pill.
///
/// Two of them in this section - the category filters and the
/// All/My Events switch - and they differ only in what "selected"
/// fills with, so that is the one parameter.
class PlusPill extends StatelessWidget {
  final String label;

  /// Drawn after the label in the pill's own ink, smaller. The counts
  /// on the Events switch. Null draws nothing.
  final String? count;

  final bool selected;
  final VoidCallback onTap;

  /// What a selected pill fills with. Gold for the filters, white for
  /// the Events switch.
  final Color selectedColor;

  /// Bigger, for the Events switch.
  final bool large;

  const PlusPill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.count,
    this.selectedColor = PlusPalette.gold,
    this.large = false,
  });

  @override
  Widget build(BuildContext context) {
    // Whatever sits on the pill: the fill's opposite when selected,
    // white when not. Derived rather than passed, so a caller cannot
    // choose a selected colour and forget the text on top of it.
    final ink = selected
        ? (ThemeData.estimateBrightnessForColor(selectedColor) ==
                  Brightness.dark
              ? Colors.white
              : PlusPalette.onGold)
        : PlusPalette.text;

    return Material(
      color: selected ? selectedColor : Colors.transparent,
      borderRadius: BorderRadius.circular(100),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(100),
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: large ? 26 : 16,
            vertical: large ? 14 : 9,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(100),
            border: Border.all(
              color: selected ? selectedColor : PlusPalette.line,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Flexible, because the two large pills on the Events
              // tab are each in an Expanded and so have a width
              // imposed on them - "All Events 5" does not fit a half
              // screen on a small phone. The filter pills are free to
              // size themselves and are unaffected.
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DlType.body(
                    fontSize: large ? 15 : 13.5,
                    fontWeight: FontWeight.w700,
                    color: ink,
                  ),
                ),
              ),
              if (count != null) ...[
                const SizedBox(width: 7),
                Text(
                  count!,
                  style: DlType.body(
                    fontSize: large ? 14 : 12.5,
                    fontWeight: FontWeight.w600,
                    color: ink.withValues(alpha: 0.6),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The section's primary button: a full-width gold plate.
class PlusButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;

  /// Outlined rather than filled, for the secondary action on a screen
  /// that already has a gold one. Two gold buttons on a page means
  /// neither is the thing to press.
  final bool outlined;

  const PlusButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
    this.outlined = false,
  });

  @override
  Widget build(BuildContext context) {
    final ink = outlined ? PlusPalette.text : PlusPalette.onGold;

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          height: 54,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            gradient: outlined ? null : PlusPalette.goldCard,
            borderRadius: BorderRadius.circular(14),
            border: outlined ? Border.all(color: PlusPalette.line) : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 20, color: ink),
                const SizedBox(width: 10),
              ],
              Text(
                label,
                style: DlType.body(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: ink,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The shimmer every Plus skeleton uses.
///
/// Its own colours rather than the grey the rest of the app shimmers
/// in: Plus is drawn on black, and grey.shade300 on black is a flash
/// of near-white where the content will be. Base is the card colour
/// the real row will have, so the skeleton settles into the content
/// rather than being replaced by it.
class PlusShimmer extends StatelessWidget {
  final Widget child;

  const PlusShimmer({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return Shimmer.fromColors(
      baseColor: PlusPalette.card,
      highlightColor: PlusPalette.chip,
      child: child,
    );
  }
}

/// A bar standing in for a line of text.
///
/// Its width is a FRACTION of whatever it is given, not a number of
/// points. A fixed width is silently clamped by the column around it,
/// so on a narrow phone every bone ends up the same length and the
/// list reads as a block rather than as text.
class PlusBoneBar extends StatelessWidget {
  /// 0 to 1, of the space available.
  final double widthFactor;
  final double height;

  const PlusBoneBar({super.key, required this.widthFactor, this.height = 12});

  @override
  Widget build(BuildContext context) {
    return FractionallySizedBox(
      alignment: Alignment.centerLeft,
      widthFactor: widthFactor,
      child: Container(
        height: height,
        decoration: BoxDecoration(
          color: PlusPalette.card,
          borderRadius: BorderRadius.circular(height / 2),
        ),
      ),
    );
  }
}

/// The perks list, mid-load.
///
/// Shaped like the real rows - same 14pt padding, same 46pt icon chip,
/// same two lines of text - so nothing moves when the copy lands. A
/// skeleton of a different shape is just a second layout change.
class PlusPerksSkeleton extends StatelessWidget {
  /// Enough to fill a phone. The real list is seven or eight.
  final int count;

  const PlusPerksSkeleton({super.key, this.count = 6});

  @override
  Widget build(BuildContext context) {
    return PlusShimmer(
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 40),
        physics: const NeverScrollableScrollPhysics(),
        itemCount: count + 1,
        separatorBuilder: (_, index) => SizedBox(height: index == 0 ? 14 : 10),
        itemBuilder: (context, index) {
          if (index == 0) {
            return const PlusBoneBar(widthFactor: 0.52, height: 13);
          }

          return Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: PlusPalette.card,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: PlusPalette.chip,
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                const SizedBox(width: 14),
                // The widths alternate so the list does not read as a
                // printed form. Deterministic, not random: a skeleton
                // that reshuffles on every rebuild draws the eye to
                // itself.
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      PlusBoneBar(
                        widthFactor: index.isEven ? 0.62 : 0.48,
                        height: 13,
                      ),
                      const SizedBox(height: 8),
                      PlusBoneBar(widthFactor: index.isEven ? 0.92 : 0.76),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                const SizedBox(
                  width: 54,
                  child: PlusBoneBar(widthFactor: 1, height: 13),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// The member events list, mid-load.
///
/// Shaped like the real rows: a 108pt image block on the left, then the
/// tag pill and three lines of text. Same 14pt radius and same card
/// colour, so the only thing that changes when the events land is the
/// content.
class PlusEventsSkeleton extends StatelessWidget {
  /// Enough to fill a phone without scrolling.
  final int count;

  const PlusEventsSkeleton({super.key, this.count = 4});

  @override
  Widget build(BuildContext context) {
    return PlusShimmer(
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
        physics: const NeverScrollableScrollPhysics(),
        itemCount: count + 1,
        separatorBuilder: (_, _) => const SizedBox(height: 12),
        itemBuilder: (context, index) {
          // The two filter pills above the list, so the rows do not
          // jump up when they appear.
          if (index == 0) {
            return Row(
              children: [
                for (var i = 0; i < 2; i++) ...[
                  if (i == 1) const SizedBox(width: 10),
                  Expanded(
                    child: Container(
                      height: 46,
                      decoration: BoxDecoration(
                        color: PlusPalette.card,
                        borderRadius: BorderRadius.circular(100),
                      ),
                    ),
                  ),
                ],
              ],
            );
          }

          return Container(
            decoration: BoxDecoration(
              color: PlusPalette.card,
              borderRadius: BorderRadius.circular(14),
            ),
            clipBehavior: Clip.antiAlias,
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(width: 108, color: PlusPalette.chip),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // Alternating widths, deterministic so the
                          // list does not reshuffle on every rebuild.
                          PlusBoneBar(
                            widthFactor: index.isEven ? 0.58 : 0.44,
                            height: 22,
                          ),
                          const SizedBox(height: 10),
                          PlusBoneBar(
                            widthFactor: index.isEven ? 0.86 : 0.7,
                            height: 14,
                          ),
                          const SizedBox(height: 8),
                          const PlusBoneBar(widthFactor: 0.6),
                          const SizedBox(height: 8),
                          const PlusBoneBar(widthFactor: 0.34),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The partner offers, mid-load.
///
/// Banner, pill row, then the grid - the same three blocks in the same
/// order and at the same sizes the real tab uses, so nothing moves when
/// the offers land. 236pt cells because that is what the grid delegate
/// pins them to; a ratio here would drift from it on a narrow screen.
class PlusOffersSkeleton extends StatelessWidget {
  /// Enough to fill a phone without scrolling.
  final int count;

  const PlusOffersSkeleton({super.key, this.count = 4});

  @override
  Widget build(BuildContext context) {
    final block = BoxDecoration(
      color: PlusPalette.card,
      borderRadius: BorderRadius.circular(14),
    );

    return PlusShimmer(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
        physics: const NeverScrollableScrollPhysics(),
        children: [
          Container(height: 148, decoration: block),
          const SizedBox(height: 24),
          SizedBox(
            height: 46,
            // Scrolls, like the real pill row: four pills of these
            // widths are wider than a 320pt screen, and a Row would
            // draw the overflow stripes across the top of the tab.
            child: ListView(
              scrollDirection: Axis.horizontal,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                for (final width in const [64.0, 88.0, 76.0, 92.0]) ...[
                  Container(
                    width: width,
                    decoration: BoxDecoration(
                      color: PlusPalette.card,
                      borderRadius: BorderRadius.circular(100),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
              ],
            ),
          ),
          // Matches the real tab's 16pt gap under the pill row.
          const SizedBox(height: 16),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: count,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              mainAxisExtent: 236,
            ),
            itemBuilder: (context, index) => Container(
              decoration: block,
              clipBehavior: Clip.antiAlias,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(height: 92, color: PlusPalette.chip),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(12, 14, 12, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        PlusBoneBar(widthFactor: 0.5, height: 20),
                        SizedBox(height: 10),
                        PlusBoneBar(widthFactor: 0.8),
                        SizedBox(height: 8),
                        PlusBoneBar(widthFactor: 0.55),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Pull to refresh, in the section's own colours.
///
/// One widget rather than three RefreshIndicators, so the spinner is
/// the same gold on the same card grey wherever you pull. Material's
/// default is a blue arrow on white, which on this black background
/// reads as a different app.
///
/// The child has to be able to over-scroll for the gesture to start,
/// so every scrollable under one of these needs
/// AlwaysScrollableScrollPhysics - a short list does not bounce
/// without it, and the pull does nothing.
class PlusRefresh extends StatelessWidget {
  final Future<void> Function() onRefresh;
  final Widget child;

  const PlusRefresh({super.key, required this.onRefresh, required this.child});

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: onRefresh,
      color: PlusPalette.goldText,
      backgroundColor: PlusPalette.card,
      child: child,
    );
  }
}
