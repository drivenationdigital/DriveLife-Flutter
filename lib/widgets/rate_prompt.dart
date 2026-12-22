import 'package:drivelife/config/feature_flags.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:in_app_review/in_app_review.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// "Enjoying DriveLife?" - and the store rating that follows a yes.
///
/// ── WHY IT ASKS FIRST ──────────────────────────────────────────────
///
/// The native sheet is the only way to leave a rating without leaving
/// the app, and each platform rations it: iOS shows it at most a few
/// times a year per person and gives no way to know whether it
/// appeared. Spending one of those on somebody who is annoyed buys a
/// one-star review, so this asks a question we own first and only
/// spends the sheet on somebody who said yes.
///
/// ── NOT NOW IS NOT NO ──────────────────────────────────────────────
///
/// Tapping it puts the question two days out. Tapping outside the
/// dialog does the same: a dismissal is not an answer, and treating it
/// as one would silence the question for somebody who meant to read it
/// later. Only the rating itself ends the asking.
///
/// ── THE FIRST TIME IS A TIMER, NOT A QUESTION ──────────────────────
///
/// Nobody has an opinion of an app they opened once. The first time
/// this is reached it starts the same two-day clock and shows nothing,
/// so the question lands on somebody who has used the app rather than
/// on somebody who just signed up.
class RatePrompt extends StatelessWidget {
  const RatePrompt._();

  /// How long "not now" lasts, and how long a new install waits.
  ///
  /// One interval doing both jobs on purpose: a second constant would
  /// be a second thing to tune and nothing has said they differ.
  static const Duration _wait = Duration(days: 2);

  /// When the question is next allowed, as epoch milliseconds.
  static const String _dueKey = 'rate_prompt_due_ms';

  /// Set once they have rated. There is no asking after this.
  static const String _ratedKey = 'rate_prompt_rated';

  /// Whether to ask right now, starting the clock if it has not begun.
  ///
  /// Returns false and writes nothing when preferences are unreadable:
  /// with no record of the last ask, asking would mean asking on every
  /// single launch, which is the one outcome worse than never asking.
  static Future<bool> isDue({DateTime? now}) async {
    // Ahead of the stored dates on purpose: the point of the flag is
    // to see the dialog without waiting two days for it, and that has
    // to beat "already rated" as well as the timer.
    if (kDebugMode && FeatureFlags.alwaysAskRating) return true;

    final SharedPreferences prefs;

    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {
      return false;
    }

    if (prefs.getBool(_ratedKey) ?? false) return false;

    final at = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final due = prefs.getInt(_dueKey);

    if (due == null) {
      await prefs.setInt(_dueKey, at + _wait.inMilliseconds);

      return false;
    }

    return at >= due;
  }

  /// Ask again in two days.
  static Future<void> snooze({DateTime? now}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final at = (now ?? DateTime.now()).millisecondsSinceEpoch;

      await prefs.setInt(_dueKey, at + _wait.inMilliseconds);
    } catch (_) {
      // Unwritten means it asks again on the next launch rather than
      // in two days. Mildly annoying beats losing the snooze outright.
    }
  }

  /// They rated. Stop asking.
  static Future<void> rated() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      await prefs.setBool(_ratedKey, true);
    } catch (_) {
      // See snooze: the fallback is asking again, never a crash.
    }
  }

  /// Ask, if it is time, and act on the answer.
  ///
  /// The whole decision lives here rather than at the call site, which
  /// is the shape InterestsPrompt and BrandsPrompt already use - a
  /// second screen deciding for itself is how somebody gets asked
  /// twice.
  static Future<void> maybeShow(BuildContext context) async {
    if (!await isDue()) return;
    if (!context.mounted) return;

    final yes = await showDialog<bool>(
      context: context,
      builder: (_) => const RatePrompt._(),
    );

    // Only a rating that actually reached the store ends the asking.
    // The sheet is the platform's to show or withhold, so when it
    // declines we are back where we started and the question keeps its
    // place in the queue.
    if (yes == true && await _review()) {
      await rated();

      return;
    }

    await snooze();
  }

  /// The platform's rating sheet. True when it was asked for.
  static Future<bool> _review() async {
    try {
      final review = InAppReview.instance;

      if (!await review.isAvailable()) return false;

      // shortcut: requestReview returns once the request is made, not
      // once a rating is left - the OS may show nothing and never says
      // so. Upgrade to openStoreListing() if that certainty is ever
      // worth sending people out of the app; it needs the numeric App
      // Store id, which is not in this repo.
      await review.requestReview();

      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    return AlertDialog(
      backgroundColor: theme.cardColor,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(
        'Enjoying DriveLife?',
        style: TextStyle(fontWeight: FontWeight.w800, color: theme.textColor),
      ),
      content: Text(
        'If the app has been good to you, a rating helps other car '
        'people find it. It takes a few seconds.',
        style: TextStyle(
          fontSize: 14.5,
          height: 1.4,
          color: theme.subtextColor,
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          style: TextButton.styleFrom(foregroundColor: theme.subtextColor),
          child: const Text('Not now'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          style: FilledButton.styleFrom(
            backgroundColor: theme.primaryColor,
            foregroundColor: Colors.white,
          ),
          child: const Text('Rate the app'),
        ),
      ],
    );
  }
}
