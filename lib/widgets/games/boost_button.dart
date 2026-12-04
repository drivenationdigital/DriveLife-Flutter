import 'package:drivelife/models/game_boosts.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:flutter/material.dart';

/// The pill that spends points in a daily game.
///
/// ── WHY ONE WIDGET FOR THREE DIFFERENT PURCHASES ────────────────────
///
/// A hint, twenty more seconds and buying back a streak are the same
/// transaction wearing three labels: a price, a weekly allowance, one
/// tap, and a server that may say no. Drawn separately they drifted -
/// one said "25 pts", one said "25 points", one forgot to say how many
/// were left.
///
/// The price is never written in here. It comes from
/// [BoostAllowance.cost], which the server sends, so changing what a
/// hint costs is one line of PHP and not an app release.
class BoostButton extends StatelessWidget {
  const BoostButton({
    super.key,
    required this.theme,
    required this.label,
    required this.allowance,
    required this.icon,
    required this.onPressed,
    this.busy = false,
    this.onDark = false,
  });

  /// Passed in rather than read from the context, so the button can be
  /// built and tested on its own.
  final ThemeProvider theme;

  /// What it does, as a verb: "Use a hint", "Buy back yesterday".
  final String label;

  /// The price and what is left of this week's allowance. The button
  /// draws itself disabled when there is nothing left, rather than
  /// vanishing - somebody who used their hint on Monday should be able
  /// to see why there is no hint on Tuesday.
  final BoostAllowance allowance;

  final IconData icon;

  /// Null disables it. Combined with [allowance] rather than replacing
  /// it: a hint can be unavailable because the week is spent OR
  /// because the question has already been answered.
  final VoidCallback? onPressed;

  /// A purchase is in flight. Shows a spinner in place of the icon and
  /// stops a second tap - which the server would refuse anyway, but
  /// double-charging is the one thing worth being careful about.
  final bool busy;

  /// Sitting on the games' near-black card rather than on the page.
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final accent = theme.primaryColor;
    final enabled = onPressed != null && !busy && allowance.available;

    final text = enabled
        ? (onDark ? Colors.white : theme.textColor)
        : (onDark ? Colors.white54 : theme.subtextColor);

    final muted = enabled
        ? (onDark ? Colors.white60 : theme.subtextColor)
        : (onDark ? Colors.white38 : Colors.grey);

    return Material(
      color: enabled
          ? accent.withValues(alpha: onDark ? 0.18 : 0.10)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(999),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: enabled ? onPressed : null,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            border: Border.all(
              color: enabled
                  ? accent.withValues(alpha: 0.55)
                  : (onDark
                        ? Colors.white24
                        : Colors.grey.withValues(alpha: 0.4)),
            ),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 17,
                height: 17,
                child: busy
                    ? CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation(accent),
                      )
                    : Icon(icon, size: 17, color: enabled ? accent : muted),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      // The price in the label, not in a tooltip. Points
                      // are spent here and a tap that silently costs
                      // something is the one thing this must not be.
                      allowance.cost > 0
                          ? '$label - ${allowance.cost} pts'
                          : label,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        color: text,
                      ),
                    ),
                    Text(
                      allowance.label,
                      style: TextStyle(fontSize: 11.5, color: muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Ask before spending.
///
/// ── WHY THERE IS A CONFIRMATION AT ALL ──────────────────────────────
///
/// Points are slow to earn and a hint is bought in the middle of a ten
/// second question, thumb already moving. A mis-tap that quietly took
/// 25 points and struck two options would also have spoiled the game
/// it charged for - there is no undo, because the struck pair cannot
/// be un-seen.
///
/// Returns false when dismissed, so a tap outside is a cancel.
///
/// [balance] is shown as a second line when it is known. Not used to
/// disable anything: the balance on hand may be a few seconds old, and
/// refusing a purchase on a stale number would block one the server
/// would have allowed. The server refuses with its own sentence, which
/// is the only reading that is authoritative.
Future<bool> confirmBoost(
  BuildContext context, {
  required ThemeProvider theme,
  required String title,
  required String body,
  required String confirmLabel,
  int? balance,
}) async {
  final answer = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: theme.cardColor,
      title: Text(
        title,
        style: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w800,
          color: theme.textColor,
        ),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            body,
            style: TextStyle(
              fontSize: 14.5,
              height: 1.35,
              color: theme.subtextColor,
            ),
          ),
          if (balance != null) ...[
            const SizedBox(height: 10),
            Text(
              'You have $balance points.',
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
                color: theme.textColor,
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(
            'Cancel',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: theme.subtextColor,
            ),
          ),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(
            confirmLabel,
            style: TextStyle(
              fontWeight: FontWeight.w800,
              color: theme.primaryColor,
            ),
          ),
        ),
      ],
    ),
  );

  return answer == true;
}
