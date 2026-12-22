import 'package:drivelife/utils/image_decode.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:drivelife/api/car_vote_api.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:flutter/material.dart';

/// How the season finished, all the way down.
///
/// ── WHY THE WHOLE FIELD AND NOT JUST THE PODIUM ─────────────────────
///
/// Thirty-two people entered and thirty-one of them lost. A
/// results screen that names the winner and stops is a results screen
/// for one person. A knockout places everybody for free - your position
/// is the round you went out in - so printing the lot costs nothing and
/// gives every entrant a line with their car on it.
///
/// Joint positions are joint, and said so. Two cars that both went out
/// in the quarters never played each other, so there is no honest way
/// to put one above the other, and inventing one by vote count would
/// rank a car that drew a popular opponent below one that drew a weak
/// one.
///
/// The first two bands are drawn large with the photograph, because
/// first and second are the result. Everything after is a compact row
/// of names - the point there is to find YOUR car, not to study it.
class VoteStandingsList extends StatelessWidget {
  final List<VoteStanding> standings;

  /// Tapping any of them opens it, the same as everywhere else in the
  /// vote: a car opens its vehicle page, a photo opens its post.
  final void Function(VoteSubject subject) onTapSubject;

  /// Cars or photographs. Only used for the "3 photos, joint" caption;
  /// the table itself is identical either way.
  final VoteWords words;

  /// Draw the winner's own row.
  ///
  /// False where something above has already announced them - today's
  /// screen leads with the winner card and a photograph, and naming
  /// them again two inches below reads as a bug rather than a table.
  final bool showWinner;

  const VoteStandingsList({
    super.key,
    required this.standings,
    required this.onTapSubject,
    this.words = VoteWords.cars,
    this.showWinner = true,
  });

  static const Color _gold = Color(ThemeProvider.PRIMARY_COLOR_CODE);
  static const Color _ink = Color(0xFF101010);
  static const Color _cream = Color(0xFFFAF7F1);
  static const Color _tile = Color(0xFFF2F2F2);
  static const Color _line = Color(0xFFE2E2E2);
  static const Color _muted = Color(0xFF767676);

  @override
  Widget build(BuildContext context) {
    // The server puts the winner first, always. Dropping a band by
    // index would be fragile, so the label is what decides it.
    final bands = showWinner
        ? standings
        : standings.where((b) => b.label != 'Winner').toList();

    if (bands.isEmpty) return const SizedBox.shrink();

    // How far into the table the pictures stop. With the winner card
    // above us, only the runner-up is left to draw large.
    final headlines = showWinner ? 2 : 1;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: DlHeading(
            'How it finished',
            fontSize: 12,
            color: _gold,
            letterSpacing: 1.0,
          ),
        ),
        for (var i = 0; i < bands.length; i++)
          // The first ones are the result and get a picture. After
          // that it is a list to find your own car in.
          i < headlines && bands[i].isSingle
              ? _headline(context, bands[i], first: showWinner && i == 0)
              : _band(bands[i]),
      ],
    );
  }

  /// Winner and runner-up, with the car on show.
  Widget _headline(
    BuildContext context,
    VoteStanding standing, {
    required bool first,
  }) {
    final car = standing.subjects.first;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: first ? _cream : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: first ? _gold : _line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => onTapSubject(car),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(9),
                  child: SizedBox(
                    width: first ? 84 : 62,
                    height: first ? 63 : 47,
                    child: _photo(context, car),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      DlHeading(
                        standing.label,
                        fontSize: 10.5,
                        color: first ? _gold : _muted,
                        letterSpacing: 0.8,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 3),
                      Text(
                        car.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: DlType.body(
                          fontSize: first ? 17 : 15,
                          color: _ink,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (car.owner.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          car.owner,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: DlType.body(fontSize: 12.5, color: _muted),
                        ),
                      ],
                    ],
                  ),
                ),
                const Icon(Icons.chevron_right, color: _muted, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// A joint band: everybody who went out in the same round.
  Widget _band(VoteStanding standing) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _line),
      ),
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: DlHeading(
                  standing.label,
                  fontSize: 10.5,
                  color: _muted,
                  letterSpacing: 0.8,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(
                // Said plainly, because a reader who finds their car
                // under "Last 8" deserves to know it is a tie and not
                // a ranking they came bottom of.
                words.joint(standing.subjects.length),
                style: DlType.body(fontSize: 11.5, color: _muted),
              ),
              const SizedBox(width: 4),
            ],
          ),
          const SizedBox(height: 4),
          for (final car in standing.subjects) _row(car),
        ],
      ),
    );
  }

  Widget _row(VoteSubject car) {
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () => onTapSubject(car),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            // The seed. It is what makes a result readable as an upset
            // or not, and it is the only number left once the votes
            // are behind us.
            SizedBox(
              width: 24,
              child: Text(
                car.seed == null ? '' : '${car.seed}',
                style: DlType.body(fontSize: 12, color: _muted),
              ),
            ),
            Expanded(
              child: Text(
                car.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: DlType.body(
                  fontSize: 14,
                  color: _ink,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            if (car.owner.isNotEmpty) ...[
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  car.owner,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: DlType.body(fontSize: 12, color: _muted),
                ),
              ),
            ],
            const Icon(Icons.chevron_right, color: _muted, size: 15),
          ],
        ),
      ),
    );
  }

  Widget _photo(BuildContext context, VoteSubject car) {
    if (car.photo.isEmpty) {
      return Container(
        color: _tile,
        child: const Center(
          child: Icon(
            Icons.directions_car_filled_outlined,
            color: _muted,
            size: 22,
          ),
        ),
      );
    }

    return CachedNetworkImage(
      imageUrl: car.photo,
      // Decoded for no wider than the screen; the source can be far wider.
      memCacheWidth: decodeWidthFor(context),
      fit: BoxFit.cover,
      placeholder: (_, __) => Container(color: _tile),
      errorWidget: (_, __, ___) => Container(color: _tile),
    );
  }
}
