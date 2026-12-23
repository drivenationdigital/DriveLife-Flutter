import 'package:drivelife/models/membership_tier.dart';
import 'package:drivelife/providers/account_provider.dart';
import 'package:drivelife/providers/membership_provider.dart';
import 'package:drivelife/screens/subscription/plus_theme.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// The membership card at the top of the Plus section.
///
/// The one thing in here a member will show somebody, so it is built
/// to be looked at rather than read: the name is the size of a title
/// and the three facts underneath are deliberately small.
///
/// ── WHERE THE THREE FACTS COME FROM ─────────────────────────────────
///
/// The membership row on the server, through
/// [MembershipProvider.details]: the member number is the row's own
/// id, and the two dates are joined_at and expires_at.
///
/// All three can be absent, and that is a real state rather than an
/// error - a member whose purchase the server has not been told about
/// yet has a tier from the store and no row behind it. Each fact draws
/// a dash on its own, so one missing date does not blank the others.
/// Nothing here invents a date: this is the one thing in the app a
/// member will hold up to somebody.
class PlusMemberCard extends StatelessWidget {
  final MembershipTier tier;

  const PlusMemberCard({super.key, required this.tier});

  @override
  Widget build(BuildContext context) {
    final user = context.watch<AccountManager>().activeAccount?.user;
    final details = context.watch<MembershipProvider>().details;

    final name = [
      user?.firstName ?? '',
      user?.lastName ?? '',
    ].where((p) => p.trim().isNotEmpty).join(' ').trim();

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        boxShadow: const [
          // The glow under the card. Gold rather than black, which is
          // what makes it sit ON the page instead of being cut out of
          // it - a black shadow on a black ground is invisible.
          BoxShadow(
            color: Color(0x33AE9159),
            blurRadius: 28,
            offset: Offset(0, 8),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          // ── THE GLARE ──────────────────────────────────────────
          //
          // A card is a physical object, and a flat tan rectangle
          // does not read as one. Two things do the work:
          //
          //   * the base gradient, lit from the top left
          //   * a band of light raked across it at an angle
          //
          // The band is a SEPARATE layer rather than more stops on
          // the base gradient, because it runs on a different axis.
          // Flutter cannot express two gradient directions in one
          // fill, and faking it with intermediate stops gives a
          // muddy stripe rather than a highlight.
          //
          // Kept low: 0.00 to 0.28 alpha. Gold is a light colour
          // already, and a strong white band on it goes chalky and
          // takes the black text with it.
          Positioned.fill(
            child: DecoratedBox(
              decoration: const BoxDecoration(gradient: PlusPalette.goldCard),
            ),
          ),
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    // Steeper than the base gradient's corner-to-corner
                    // run, so the two read as separate pieces of
                    // lighting rather than one smear.
                    begin: const Alignment(-1, -1.4),
                    end: const Alignment(1, 1.4),
                    colors: [
                      Colors.white.withValues(alpha: 0.00),
                      Colors.white.withValues(alpha: 0.28),
                      Colors.white.withValues(alpha: 0.06),
                      Colors.white.withValues(alpha: 0.00),
                    ],
                    // Narrow and off-centre: a highlight sits where
                    // the light hits, not down the middle.
                    stops: const [0.18, 0.38, 0.52, 0.72],
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 20, 22, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'DRIVELIFE ${tier.label.toUpperCase()} MEMBER',
                  style: DlType.body(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: PlusPalette.onGold,
                    letterSpacing: 1.6,
                  ),
                ),
                const SizedBox(height: 10),
                DlHeading(
                  // Falls back to the handle, then to the tier, rather than
                  // to an empty space - a membership card with a blank where
                  // the name goes looks broken, not loading.
                  name.isNotEmpty
                      ? name
                      : (user?.username ?? 'DriveLife ${tier.label}'),
                  fontSize: 38,
                  color: PlusPalette.onGold,
                  height: 1,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 4,
                      child: _Fact('Member since', details?.joinedLabel ?? '-'),
                    ),
                    Expanded(
                      flex: 4,
                      child: _Fact('Member no.', details?.memberNoLabel ?? '-'),
                    ),
                    Expanded(
                      flex: 5,
                      // Renews or Expires: the same date means opposite
                      // things either side of a cancellation, and the
                      // person reading this card is often the one who
                      // has just cancelled.
                      child: _Fact(
                        details?.renewsSubject ?? 'Renews',
                        details?.renewsLabel ?? '-',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  final String label;
  final String value;

  const _Fact(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: DlType.body(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            // The label is the quiet half. Not a grey - a grey on gold
            // goes muddy - but the same ink at reduced opacity.
            color: PlusPalette.onGold.withValues(alpha: 0.65),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: DlType.body(
            fontSize: 15,
            fontWeight: FontWeight.w800,
            color: PlusPalette.onGold,
          ),
        ),
      ],
    );
  }
}
