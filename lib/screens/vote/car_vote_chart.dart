import 'package:drivelife/utils/image_decode.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:drivelife/api/car_vote_api.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:flutter/material.dart';

/// The bracket drawn as a bracket.
///
/// Two mirrored halves with the cars down the outside edges and the
/// rounds converging on the final in the middle - the shape everybody
/// already knows from a tournament sheet.
///
/// ── WHAT IS DRAWN AND WHAT IS NOT ───────────────────────────────────
///
/// Only the thirty-two entries get a photograph. The interior is lines,
/// exactly as a printed bracket is, because a car photograph at the
/// seventeen points a round-three slot can afford is a smudge, and
/// thirty more of them would turn the one thing this view is for - the
/// SHAPE - into noise. The list view beside it is where the detail
/// lives.
///
/// The story is told by the lines instead:
///
///   * a GOLD line is the path a car took. One rule produces it: the
///     side of a matchup whose entry is also that matchup's winner.
///     Because a later round's entry_a IS the previous round's winner,
///     the same rule chains, and a surviving car draws as an unbroken
///     gold run from the edge to the middle.
///   * a car that has been knocked out fades. Being eliminated is the
///     most interesting thing that happens to most of the field and
///     nothing else on this screen says it.
///   * the matchup being voted on today is ringed in gold.
///
/// ── NOTHING HAS A FIXED SIZE ────────────────────────────────────────
///
/// Every measurement below is derived from the width the parent gives
/// it: the avatars, the column widths, the row pitch, the height. A
/// bracket is the one layout where a typed-in number cannot survive -
/// it has to fit four columns of connectors and two photographs across
/// a phone that might be 320 points wide, and any constant that works
/// at 390 is an overflow at 320.
class VoteChart extends StatelessWidget {
  final VoteBracket bracket;

  /// Tapping a car opens it. The whole point of the vote is that these
  /// are real vehicles with real photographs behind them.
  final void Function(VoteSubject car) onTapSubject;

  const VoteChart({
    super.key,
    required this.bracket,
    required this.onTapSubject,
  });

  static const Color _gold = Color(ThemeProvider.PRIMARY_COLOR_CODE);
  static const Color _ink = Color(0xFF101010);
  static const Color _tile = Color(0xFFF2F2F2);
  static const Color _line = Color(0xFFD9D9D9);
  static const Color _muted = Color(0xFF767676);

  @override
  Widget build(BuildContext context) {
    final roundsA = bracket.rounds(1);
    final roundsB = bracket.rounds(2);

    if (roundsA.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Not drawn yet.',
            style: DlType.body(fontSize: 14, color: _muted),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;

        const pad = 10.0;
        final usable = width - (pad * 2);

        // The middle, where the final sits. A share of the width rather
        // than a number, with a floor so the two finalists are still
        // recognisable on a small phone and a ceiling so it does not
        // eat the connectors on a large one.
        final centreW = (usable * 0.19).clamp(52.0, 92.0);
        final sideW = (usable - centreW) / 2;

        final rounds = roundsA.length;
        final leaves = roundsA.first.length * 2;

        // A third of its side, within reason -- and then capped at
        // whatever still leaves every round a column to live in.
        //
        // That second clamp is not theoretical. The minimum avatar
        // size and the minimum middle are both floors, so below about
        // 130 points of width they add up to more than there is, the
        // division below goes NEGATIVE, and the bracket draws
        // inside out. No phone is that narrow; a split view or a
        // desktop window dragged small is.
        const minCol = 6.0;

        final leafW = (sideW * 0.33)
            .clamp(26.0, 54.0)
            .clamp(10.0, (sideW - (rounds * minCol)).clamp(10.0, 54.0));

        // Whatever is left over, split between the rounds. This is the
        // measurement that makes the thing fit: it cannot be chosen,
        // only divided.
        final colW = ((sideW - leafW) / rounds).clamp(minCol, sideW);

        final slotH = leafW + 9;
        final chartH = leaves * slotH;

        // ── Geometry ────────────────────────────────────────────────
        //
        // Worked out once, bottom up, rather than by a recursion per
        // segment: a node's y is the midpoint of the two below it, so
        // one pass up the rounds gives every one of them.

        final leafY = <double>[
          for (var i = 0; i < leaves; i++) (i + 0.5) * slotH,
        ];

        // nodeY[r] is round r + 1's node centres, in slot order.
        final nodeY = <List<double>>[];
        var below = leafY;

        for (var r = 0; r < rounds; r++) {
          final here = <double>[
            for (var k = 0; k < below.length ~/ 2; k++)
              (below[k * 2] + below[(k * 2) + 1]) / 2,
          ];

          nodeY.add(here);
          below = here;
        }

        // x of the vertical connector for round r (1-based), left half.
        double nodeX(int round) => pad + leafW + (colW * round);

        // Where a round's children sit: the leaf edge for round 1,
        // otherwise the previous round's connector.
        double childX(int round) => round == 1 ? pad + leafW : nodeX(round - 1);

        double mirror(double x) => width - x;

        final segments = <_Seg>[];

        // Where today's vote is. The gold ring on an avatar only works
        // in round one, because no later round has an avatar -- so
        // from round two on there would otherwise be nothing at all on
        // the chart saying which matchup is live.
        final today = <Offset>[];

        final avatars = <Widget>[];

        for (final half in const [1, 2]) {
          final theseRounds = half == 1 ? roundsA : roundsB;

          if (theseRounds.isEmpty) continue;

          // ── The lines ─────────────────────────────────────────────
          for (var r = 1; r <= rounds && r <= theseRounds.length; r++) {
            final slots = theseRounds[r - 1];
            final kids = r == 1 ? leafY : nodeY[r - 2];

            for (var k = 0; k < slots.length; k++) {
              final m = slots[k];

              final y0 = kids[k * 2];
              final y1 = kids[(k * 2) + 1];

              final cx = half == 1 ? childX(r) : mirror(childX(r));
              final px = half == 1 ? nodeX(r) : mirror(nodeX(r));

              // The one rule that paints the whole story gold. A later
              // round's entry_a IS the previous round's winner, so this
              // chains on its own into an unbroken run.
              final wonA =
                  m.winnerEntryId != null && m.winnerEntryId == m.entryAId;
              final wonB =
                  m.winnerEntryId != null && m.winnerEntryId == m.entryBId;

              segments.add(_Seg(Offset(cx, y0), Offset(px, y0), wonA));
              segments.add(_Seg(Offset(cx, y1), Offset(px, y1), wonB));

              // The upright, in TWO halves rather than one.
              //
              // A winner's line leaves its own row and continues from
              // the midpoint, so a single grey upright puts a grey gap
              // in the middle of every gold run exactly where the path
              // changes row -- which is most of them. Splitting it at
              // the node means the winner's half carries the gold and
              // the loser's half stays grey, and the path reads as one
              // unbroken line from the edge to the middle.
              final mid = (y0 + y1) / 2;

              segments.add(_Seg(Offset(px, y0), Offset(px, mid), wonA));
              segments.add(_Seg(Offset(px, mid), Offset(px, y1), wonB));

              if (m.isOpen) today.add(Offset(px, mid));
            }
          }

          // The stub from the half's winner into the middle.
          final lastRound = theseRounds.length;

          if (lastRound > 0) {
            final halfFinal = theseRounds.last.first;
            final y = nodeY[lastRound - 1].first;

            final from = half == 1
                ? nodeX(lastRound)
                : mirror(nodeX(lastRound));
            final to = half == 1 ? pad + sideW : mirror(pad + sideW);

            segments.add(
              _Seg(
                Offset(from, y),
                Offset(to, y),
                halfFinal.winnerEntryId != null,
              ),
            );
          }

          // ── The cars ──────────────────────────────────────────────
          final first = theseRounds.first;

          for (var k = 0; k < first.length; k++) {
            final m = first[k];

            for (var side = 0; side < 2; side++) {
              final entryId = side == 0 ? m.entryAId : m.entryBId;
              final car = bracket.subject(entryId);

              final y = leafY[(k * 2) + side];

              // Out, and the chart should say so: it is the most
              // interesting thing that happens to most of the field.
              final beaten =
                  m.winnerEntryId != null && m.winnerEntryId != entryId;

              avatars.add(
                Positioned(
                  left: half == 1 ? pad : null,
                  right: half == 1 ? null : pad,
                  top: y - (leafW / 2),
                  width: leafW,
                  height: leafW,
                  child: _avatar(
                    context,
                    car,
                    size: leafW,
                    beaten: beaten,
                    open: m.isOpen,
                  ),
                ),
              );
            }
          }
        }

        // ── The middle ──────────────────────────────────────────────
        final decider = bracket.finalMatchup;

        return SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(0, 10, 0, 28),
            child: SizedBox(
              width: width,
              height: chartH,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: CustomPaint(
                      painter: _BracketPainter(
                        segments: segments,
                        today: today,
                        line: _line,
                        gold: _gold,
                      ),
                    ),
                  ),
                  ...avatars,
                  if (decider != null)
                    Positioned(
                      left: pad + sideW,
                      top: 0,
                      width: centreW,
                      height: chartH,
                      child: Center(child: _centre(context, decider, centreW)),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// The final, in the middle, with the two halves arriving either side.
  Widget _centre(BuildContext context, VoteMatchup decider, double centreW) {
    final a = bracket.subject(decider.entryAId);
    final b = bracket.subject(decider.entryBId);
    final winner = bracket.season?.winner;

    // Smaller than a leaf, because the middle column is the narrowest
    // thing on the chart and two of these have to stack in it.
    final size = (centreW * 0.62).clamp(22.0, 46.0);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: DlHeading(
            'Final',
            fontSize: 10.5,
            color: _gold,
            letterSpacing: 0.8,
          ),
        ),
        const SizedBox(height: 5),
        _avatar(
          context,
          a,
          size: size,
          beaten:
              decider.winnerEntryId != null &&
              decider.winnerEntryId != decider.entryAId,
          open: decider.isOpen,
        ),
        const SizedBox(height: 4),
        _avatar(
          context,
          b,
          size: size,
          beaten:
              decider.winnerEntryId != null &&
              decider.winnerEntryId != decider.entryBId,
          open: decider.isOpen,
        ),
        if (winner != null) ...[
          const SizedBox(height: 5),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              winner.name,
              maxLines: 1,
              style: DlType.body(
                fontSize: 10,
                color: _ink,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ],
    );
  }

  /// One car as a rounded square.
  ///
  /// An empty slot is a dashed-looking placeholder rather than a gap,
  /// because the whole appeal of a bracket drawn on day one is seeing
  /// the shape of what has not happened yet.
  Widget _avatar(
    BuildContext context,
    VoteSubject? car, {
    required double size,
    required bool beaten,
    required bool open,
  }) {
    final radius = BorderRadius.circular(size * 0.22);

    final Widget inner = car == null || car.photo.isEmpty
        ? Container(
            color: _tile,
            child: Center(
              child: Icon(
                Icons.directions_car_filled_outlined,
                color: _muted,
                size: size * 0.42,
              ),
            ),
          )
        : CachedNetworkImage(
            imageUrl: car.photo,
            // Decoded for its box - the caller already states the size.
            memCacheWidth: decodeWidthAt(context, size),
            fit: BoxFit.cover,
            placeholder: (_, __) => Container(color: _tile),
            errorWidget: (_, __, ___) => Container(color: _tile),
          );

    final tile = Container(
      decoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(color: open ? _gold : _line, width: open ? 2 : 1),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.22 - 1),
        child: inner,
      ),
    );

    return Opacity(
      // Knocked out, not hidden. A faded car still holds its place in
      // the shape, which is what makes the gold path legible.
      opacity: beaten ? 0.32 : 1.0,
      child: car == null
          ? tile
          : Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: radius,
                onTap: () => onTapSubject(car),
                child: tile,
              ),
            ),
    );
  }
}

/// One straight line of the bracket.
@immutable
class _Seg {
  final Offset a;
  final Offset b;

  /// On the path a surviving car took.
  final bool gold;

  const _Seg(this.a, this.b, this.gold);
}

class _BracketPainter extends CustomPainter {
  final List<_Seg> segments;

  /// Nodes whose matchup is being voted on today.
  final List<Offset> today;

  final Color line;
  final Color gold;

  const _BracketPainter({
    required this.segments,
    required this.today,
    required this.line,
    required this.gold,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final plain = Paint()
      ..color = line
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;

    final won = Paint()
      ..color = gold
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;

    // The gold goes on last so a winning line is never half covered by
    // a grey one crossing it.
    for (final seg in segments) {
      if (!seg.gold) canvas.drawLine(seg.a, seg.b, plain);
    }

    for (final seg in segments) {
      if (seg.gold) canvas.drawLine(seg.a, seg.b, won);
    }

    // Today's vote, last of all, so nothing is drawn over it. A white
    // halo under the dot because it sits on top of a line and a gold
    // dot on a gold line is invisible.
    final halo = Paint()..color = Colors.white;
    final dot = Paint()..color = gold;

    for (final at in today) {
      canvas.drawCircle(at, 5.5, halo);
      canvas.drawCircle(at, 3.5, dot);
    }
  }

  @override
  bool shouldRepaint(covariant _BracketPainter old) =>
      old.segments != segments ||
      old.today != today ||
      old.line != line ||
      old.gold != gold;
}
