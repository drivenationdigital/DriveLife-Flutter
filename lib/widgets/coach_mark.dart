import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Points at one thing on screen, once, and then never again.
///
/// ── WHY NOT THE TOUR CARD WE ALREADY HAVE ──────────────────────────
///
/// discover_tips.dart shows a stack of cards in the middle of the
/// screen. That works for teaching a whole page - the Discover map is
/// five things nobody would guess - but it is the wrong shape for
/// "this button does something new". A card in the middle describing a
/// button in the corner makes somebody read a sentence, dismiss the
/// card, and then go looking. An arrow pointing at the button skips
/// all three steps.
///
/// So this draws the target where it actually is: everything else
/// dimmed, a ring around the thing itself, and a short line beside it.
///
/// ── WHY IT IS SHOWN ONCE AND KEYED BY NAME ─────────────────────────
///
/// A pointer that comes back is an interruption. Each mark carries its
/// own id and writes it to preferences the moment it is shown, so
/// closing the app mid-tip does not earn somebody a second showing -
/// and a NEW tip in a later release gets a new id rather than
/// resetting the ones people have already read.
///
/// If preferences cannot be read the answer is "already seen". Showing
/// a tip on every launch because storage is unavailable is far worse
/// than never showing it at all.
@immutable
class DlCoachTip {
  const DlCoachTip({
    required this.id,
    required this.target,
    required this.title,
    required this.body,
  });

  /// The preferences key. Include a version when the tip changes, so a
  /// rewrite is a new tip rather than a silent no-op for everybody who
  /// saw the old one.
  final String id;

  /// The widget to point at. Must be laid out: a tip whose target has
  /// no size is skipped rather than drawn pointing at the top-left
  /// corner.
  final GlobalKey target;

  final String title;
  final String body;
}

abstract final class DlCoachMarks {
  const DlCoachMarks._();

  static Future<bool> seen(String id) async {
    try {
      final prefs = await SharedPreferences.getInstance();

      return prefs.getBool('dl_coach_$id') ?? false;
    } catch (_) {
      // Already seen, so nothing is shown. See the class note.
      return true;
    }
  }

  static Future<void> markSeen(String id) async {
    try {
      final prefs = await SharedPreferences.getInstance();

      await prefs.setBool('dl_coach_$id', true);
    } catch (_) {
      // Worst case it is offered again, which is survivable.
    }
  }

  /// Forgets every tip in [ids], so they show again.
  ///
  /// For a developer build and for the "show me the tips again" case.
  /// Nothing in the app calls this on its own.
  static Future<void> reset(Iterable<String> ids) async {
    try {
      final prefs = await SharedPreferences.getInstance();

      for (final id in ids) {
        await prefs.remove('dl_coach_$id');
      }
    } catch (_) {
      // Nothing to do: the tips stay seen.
    }
  }

  /// The rectangle a target occupies on screen, or null if it is not
  /// laid out.
  ///
  /// Null rather than Rect.zero. A zero rect is a real rect as far as
  /// the painter is concerned, and it would draw a ring in the corner
  /// of the screen pointing at nothing - which is how a missing key
  /// would ship unnoticed.
  static Rect? rectOf(GlobalKey key) {
    final box = key.currentContext?.findRenderObject();

    if (box is! RenderBox || !box.hasSize || box.size.isEmpty) {
      return null;
    }

    return box.localToGlobal(Offset.zero) & box.size;
  }

  /// Shows [tips] one after another, skipping any already seen and any
  /// whose target is not on screen.
  ///
  /// Sequential, not stacked: two pointers at once is a puzzle rather
  /// than a hint, and there is no honest way to dim the screen for one
  /// of them while highlighting the other.
  static Future<void> show(BuildContext context, List<DlCoachTip> tips) async {
    for (final tip in tips) {
      if (await seen(tip.id)) {
        continue;
      }

      // Checked AFTER the seen() await, because that await gives the
      // frame a chance to finish - a target measured before first
      // layout has no size and the tip would be skipped forever on a
      // cold start.
      final rect = rectOf(tip.target);

      if (rect == null) {
        continue;
      }

      if (!context.mounted) {
        return;
      }

      // Marked before it is dismissed, not after. Closing the app with
      // the tip open is a tip that was read.
      await markSeen(tip.id);

      if (!context.mounted) {
        return;
      }

      await showGeneralDialog<void>(
        context: context,
        barrierDismissible: true,
        barrierLabel: 'Close tip',
        // No barrier colour: the overlay paints its own dimming with a
        // hole in it, and a barrier on top would dim the target too.
        barrierColor: Colors.transparent,
        transitionDuration: const Duration(milliseconds: 240),
        pageBuilder: (_, _, _) => DlCoachMarkOverlay(tip: tip, target: rect),
        transitionBuilder: (_, animation, _, child) => FadeTransition(
          opacity: CurvedAnimation(
            parent: animation,
            curve: Curves.easeOut,
          ),
          child: child,
        ),
      );
    }
  }
}

/// The dimmed screen, the ring, the arrow and the card.
///
/// Public so a widget test can draw it against a known rect without
/// standing up the screen it normally points into.
class DlCoachMarkOverlay extends StatelessWidget {
  const DlCoachMarkOverlay({
    required this.tip,
    required this.target,
    super.key,
  });

  final DlCoachTip tip;

  /// Where the thing being pointed at is, in global coordinates.
  final Rect target;

  static const Color _gold = Color(0xFFC9A449);

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final padded = target.inflate(8);

    // ── WHICH SIDE THE CARD GOES ────────────────────────────────────
    //
    // Above the target when the target is in the bottom half, below it
    // otherwise. The one thing that must never happen is the card
    // covering what it is pointing at, which is exactly what a fixed
    // position does for a bottom nav bar.
    final below = target.center.dy < screen.height / 2;

    return Material(
      type: MaterialType.transparency,
      child: GestureDetector(
        // Tapping anywhere closes it. A tip with one dismiss target in
        // the corner is a tip people tap around.
        onTap: () => Navigator.of(context).maybePop(),
        behavior: HitTestBehavior.opaque,
        child: Stack(
          children: [
            // The dim, with the target cut out of it.
            Positioned.fill(
              child: CustomPaint(
                painter: _Spotlight(hole: padded),
              ),
            ),

            // A ring on the target itself, so it reads as picked out
            // rather than as a gap in the dimming.
            Positioned(
              left: padded.left,
              top: padded.top,
              width: padded.width,
              height: padded.height,
              child: IgnorePointer(
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(
                      // A stadium for a wide target, a circle for a
                      // square one. A fixed radius makes a round
                      // button look boxed in.
                      padded.shortestSide / 2,
                    ),
                    border: Border.all(color: _gold, width: 2),
                  ),
                ),
              ),
            ),

            // The words.
            Positioned(
              left: 20,
              right: 20,
              top: below ? padded.bottom + 14 : null,
              bottom: below ? null : screen.height - padded.top + 14,
              child: _Card(tip: tip, pointsDown: !below, target: target),
            ),
          ],
        ),
      ),
    );
  }
}

/// Everything dimmed except [hole].
class _Spotlight extends CustomPainter {
  const _Spotlight({required this.hole});

  final Rect hole;

  @override
  void paint(Canvas canvas, Size size) {
    final scrim = Path()..addRect(Offset.zero & size);

    final cut = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          hole,
          Radius.circular(hole.shortestSide / 2),
        ),
      );

    canvas.drawPath(
      Path.combine(PathOperation.difference, scrim, cut),
      Paint()..color = Colors.black.withValues(alpha: 0.72),
    );
  }

  @override
  bool shouldRepaint(_Spotlight old) => old.hole != hole;
}

class _Card extends StatelessWidget {
  const _Card({
    required this.tip,
    required this.pointsDown,
    required this.target,
  });

  final DlCoachTip tip;

  /// Whether the arrow points down, at a target below the card.
  final bool pointsDown;

  final Rect target;

  static const Color _gold = Color(0xFFC9A449);

  @override
  Widget build(BuildContext context) {
    final arrow = Padding(
      // Lined up with the target horizontally, clamped so it stays on
      // the card: a nav item at the far left would otherwise put the
      // arrow off the end of it.
      padding: EdgeInsets.only(
        left: (target.center.dx - 20 - 11).clamp(
          14.0,
          MediaQuery.sizeOf(context).width - 40 - 36,
        ),
      ),
      child: Icon(
        pointsDown ? Icons.arrow_drop_down_rounded : Icons.arrow_drop_up_rounded,
        color: Colors.white,
        size: 34,
      ),
    );

    final card = Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.28),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 7,
                  vertical: 2,
                ),
                decoration: BoxDecoration(
                  color: _gold.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Text(
                  'NEW',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                    color: Color(0xFF8A6D1C),
                  ),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  tip.title,
                  style: const TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF111111),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            tip.body,
            style: const TextStyle(
              fontSize: 13.5,
              height: 1.35,
              fontWeight: FontWeight.w500,
              color: Color(0xFF555555),
            ),
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: Text(
              'Tap anywhere to close',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: Colors.black.withValues(alpha: 0.38),
              ),
            ),
          ),
        ],
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: pointsDown ? [card, arrow] : [arrow, card],
    );
  }
}
