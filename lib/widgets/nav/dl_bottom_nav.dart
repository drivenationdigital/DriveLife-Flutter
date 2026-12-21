import 'package:flutter/material.dart';
import 'package:drivelife/widgets/nav/dl_haptics.dart';

/// One destination in the floating bottom bar.
@immutable
class DlNavItem {
  final String label;

  /// Built rather than named so a destination can supply something live —
  /// the account avatar, a badge — instead of a fixed asset.
  final Widget Function(bool selected) icon;

  /// Attached to this item's cell, so something outside the bar can
  /// find out where it is on screen - a coach mark pointing at it,
  /// for instance. Null for every item nothing needs to point at.
  final GlobalKey? pointerKey;

  const DlNavItem({
    required this.label,
    required this.icon,
    this.pointerKey,
  });
}

/// The floating bottom navigation bar.
///
/// A rounded bar inset from the edges rather than a full-width strip across
/// the bottom. It sits over the content, so the page behind it needs bottom
/// padding of roughly [height] or its last row hides underneath.
class DlBottomNav extends StatelessWidget {
  final List<DlNavItem> items;
  final int currentIndex;
  final ValueChanged<int> onChanged;

  /// How much vertical room the bar occupies, before the safe area.
  ///
  /// Set by what has to fit inside the travelling highlight, not picked by
  /// eye. The highlight is [height] minus twice [_inset], and it has to
  /// clear the icon, a 4px gap and a line of 10.5px text, with enough room
  /// left that the label is not touching the grey.
  ///
  /// The icon went 20 -> 24, which is 4 more to find. It came out of
  /// [_inset] rather than out of [height]:
  ///
  ///   was  64 - (6 * 2) = 52, and (52 - 37) / 2 = 7.5 above and below
  ///   now  64 - (5 * 2) = 54, and (54 - 41) / 2 = 6.5 above and below
  ///
  /// 6.5 is tighter than 7.5 and still clear of the 4.5 that put
  /// "Account"'s descender on the edge of the pill. Raising [height]
  /// would have been the cleaner fix and is not safe to do blind:
  /// nothing outside this file reads it, so every scroll view that keeps
  /// its last row clear of the bar does so with a number typed by eye,
  /// and a taller bar would quietly cover them.
  ///
  /// It was 62 with a 7px inset, which left 4.5, and at 4.5 the descender of
  /// a word like "Account" sits all but on the edge of the pill. The icon
  /// and label came down a point each at the same time as this came down
  /// two, so the clearance is unchanged.
  ///
  /// Still a stadium at this height, which is the other constraint: the
  /// radius is half the height, so the ends stay semicircles rather than
  /// becoming rounded corners on a rectangle.
  static const double height = 64;

  /// How much room a scroll view needs at its end to keep its last row
  /// clear of this bar.
  ///
  /// Here rather than typed into each screen, which is the problem the
  /// note on [height] describes: every scroll view was keeping clear of
  /// the bar with a number somebody guessed, so raising [height] would
  /// have quietly covered them. Read this and that stops being true.
  ///
  /// [height] is the bar, 24 is breathing room so the last row is not
  /// touching it, and the view padding is the home indicator the bar
  /// floats above.
  static double clearance(BuildContext context) =>
      height + 24 + MediaQuery.paddingOf(context).bottom;

  /// Inset of the travelling highlight from the bar's own edges.
  static const double _inset = 5;

  /// Shared by the travelling highlight and the labels it passes under, so
  /// the colour change lands with the pill rather than trailing behind it.
  static const Duration _duration = Duration(milliseconds: 260);
  static const Curve _curve = Curves.easeOutCubic;

  const DlBottomNav({
    super.key,
    required this.items,
    required this.currentIndex,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    // How far the bar sits above the bottom of the screen.
    //
    // A home indicator is already a gap, and the SafeArea below clears
    // it, so on those phones this padding is a second gap stacked on the
    // first and the bar floats higher than it needs to. Where there is
    // no indicator this padding is the only thing keeping the bar off
    // the edge of the glass, so it has to stay.
    //
    // viewPadding, not padding: SafeArea consumes `padding` on the way
    // down, so an ancestor that already took the inset would make this
    // read 0 and push the bar back up. viewPadding is the physical
    // inset and is not consumed.
    final gap = MediaQuery.viewPaddingOf(context).bottom > 0 ? 2.0 : 10.0;

    return SafeArea(
      top: false,
      child: Builder(
        builder: (context) {
          final dark = Theme.of(context).brightness == Brightness.dark;

          return Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, gap),
        child: Container(
          height: height,
          decoration: BoxDecoration(
            // The bar floats ABOVE the content, so it has to read as
            // a raised surface - which on a dark page means lighter
            // than the page, not darker. surfaceColor is exactly
            // that in both directions.
            color: dark ? const Color(0xFF1F1F22) : Colors.white,
            // Half the height: a true stadium, so the ends are semicircles
            // rather than corners. Anything less and the straight section
            // between them is what the eye reads.
            borderRadius: BorderRadius.circular(height / 2),
            boxShadow: [
              // Two shadows: a tight one to lift the bar off the content and
              // a wide soft one to ground it. A single shadow either looks
              // pasted on or smudged.
              BoxShadow(
                // Heavier in the dark. A 6% black shadow is invisible
                // against #121212, and without it the bar has no
                // edge at all.
                color: Colors.black.withValues(alpha: dark ? 0.35 : 0.06),
                blurRadius: 4,
                offset: const Offset(0, 1),
              ),
              BoxShadow(
                color: Colors.black.withValues(alpha: dark ? 0.45 : 0.10),
                blurRadius: 24,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          // The highlight is a single widget behind the row rather than a
          // background on each item. That is the whole difference between it
          // sliding to the tab you picked and it fading out in one place
          // while fading in somewhere else — the second reads as two things
          // happening, the first as one thing moving.
          child: LayoutBuilder(
            builder: (context, constraints) {
              final slot = constraints.maxWidth / items.length;

              return Stack(
                children: [
                  AnimatedPositioned(
                    duration: _duration,
                    curve: _curve,
                    left: slot * currentIndex,
                    top: _inset,
                    bottom: _inset,
                    width: slot,
                    child: Center(
                      child: Container(
                        // Every pill the same width, sized to the slot rather
                        // than to its own label. Hugging each label would
                        // make the highlight grow and shrink as it travelled,
                        // which draws the eye to the wrong thing.
                        width: slot - 10,
                        decoration: BoxDecoration(
                          // The travelling highlight. Near-white on a
                          // dark bar reads as a hole punched in it;
                          // on dark it lifts instead.
                          color: dark
                              ? Colors.white.withValues(alpha: 0.10)
                              : const Color(0xFFF2F2F2),
                          // Also a stadium, and for the same reason: a
                          // rounded rectangle travelling inside a pill looks
                          // like a different shape loose in the bar.
                          borderRadius: BorderRadius.circular(
                            (height - _inset * 2) / 2,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      for (var i = 0; i < items.length; i++)
                        Expanded(
                          child: _Item(
                            key: items[i].pointerKey,
                            item: items[i],
                            selected: i == currentIndex,
                            onTap: () {
                              DLHaptics.tabChange();
                              onChanged(i);
                            },
                          ),
                        ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
          );
        },
      ),
    );
  }
}

class _Item extends StatelessWidget {
  final DlNavItem item;
  final bool selected;
  final VoidCallback onTap;

  const _Item({
    required this.item,
    required this.selected,
    required this.onTap,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    const duration = DlBottomNav._duration;
    const curve = DlBottomNav._curve;

    return GestureDetector(
      onTap: onTap,
      // Opaque so the whole column is tappable, not just the glyph. A nav
      // item you have to hit precisely is the most-used fiddly target in an
      // app.
      behavior: HitTestBehavior.opaque,
      child: Center(
        child: Padding(
          // Tighter than it looks it should be. Six destinations on a narrow
          // phone leave about 44 logical pixels a slot, and the padding is
          // the first thing that has to give.
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              item.icon(selected),
              const SizedBox(height: 4),
              AnimatedDefaultTextStyle(
                duration: duration,
                curve: curve,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  // The active destination's word. Near-black on
                  // a dark bar made the SELECTED label the one that
                  // disappeared.
                  // Theme.of rather than the local: this label is
                  // built outside the Builder that resolves `dark`
                  // for the bar itself.
                  color: selected
                      ? Theme.of(context).colorScheme.onSurface
                      : const Color(0xFF9A9A9A),
                ),
                // Shrinks to fit rather than wrapping or clipping. At six
                // destinations "Discover" is wider than its slot on a small
                // screen; scaling it down keeps the word readable, where an
                // ellipsis would turn it into "Disco…" and a wrap would make
                // one item taller than the rest.
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(item.label, maxLines: 1, softWrap: false),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
