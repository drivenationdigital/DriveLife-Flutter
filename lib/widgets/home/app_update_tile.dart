import 'package:drivelife/api/app_update_api.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

/// "There is a new version" - as a tile, not a wall.
///
/// ── WHY A TILE ─────────────────────────────────────────────────────
///
/// Because the alternative is a modal that blocks the app, and that is
/// the strongest thing an app can do to somebody. It takes a person who
/// opened it to check an event and sends them to the App Store instead,
/// where the download may be 200MB on a train with no signal. Used for
/// a feature launch it loses more people than the feature gains.
///
/// So this sits at the top of the home screen, says what is new in
/// whatever words the server was given, and goes away when dismissed.
///
/// ── IT IS INVISIBLE UNTIL IT IS NOT ────────────────────────────────
///
/// Draws nothing at all when there is nothing to say, which is nearly
/// always. That is why it owns its own fetch and its own state rather
/// than being wired into the screen around it: the home panel should
/// not have to know this exists, and nothing should have to be
/// unwired when the announcement is over.
///
/// ── WHAT DISMISSING MEANS ──────────────────────────────────────────
///
/// Not "never show me an update again". It records the message ID, and
/// the next DIFFERENT message shows. The admin bumps that id whenever
/// the wording changes, so dismissing "update for the new Recap" does
/// not silence "update, the old build has a bug in it".
class AppUpdateTile extends StatefulWidget {
  const AppUpdateTile({super.key});

  @override
  State<AppUpdateTile> createState() => _AppUpdateTileState();
}

class _AppUpdateTileState extends State<AppUpdateTile> {
  /// The last message id this person dismissed.
  static const String _dismissedKey = 'app_update_dismissed_id';

  AppUpdatePrompt? _prompt;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    final prompt = await AppUpdateAPI.check();

    if (!mounted || prompt == null) return;

    // A required one is not dismissible, so there is nothing to look
    // up - and looking it up anyway would let an old dismissal
    // suppress the one message that is not allowed to be suppressed.
    if (!prompt.required_) {
      int dismissed = 0;

      try {
        final prefs = await SharedPreferences.getInstance();
        dismissed = prefs.getInt(_dismissedKey) ?? 0;
      } catch (_) {
        // Unreadable preferences mean we have no record of a
        // dismissal. Showing it again is the lesser mistake: the
        // alternative is silently swallowing something the server
        // decided was worth saying.
      }

      if (!mounted || dismissed >= prompt.id) return;
    }

    setState(() => _prompt = prompt);
  }

  Future<void> _dismiss() async {
    final prompt = _prompt;

    if (prompt == null) return;

    setState(() => _prompt = null);

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_dismissedKey, prompt.id);
    } catch (_) {
      // Gone for this run either way. It will come back next launch,
      // which is a smaller failure than refusing to close.
    }
  }

  Future<void> _open() async {
    final prompt = _prompt;

    if (prompt == null) return;

    final uri = Uri.tryParse(prompt.storeUrl);

    if (uri == null) return;

    // externalApplication: the store is an app, and opening it in a
    // webview is a page that then has to hand off to the store
    // anyway - one more step between somebody who said yes and the
    // thing they said yes to.
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final prompt = _prompt;

    if (prompt == null) return const SizedBox.shrink();

    final theme = Provider.of<ThemeProvider>(context);

    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Material(
        // Near-black in the light feed, where it is meant to stand out.
        // On a #121212 page that is DARKER than the page, so the card
        // loses its edge and the tile reads as loose text. Same pair
        // your_week.dart uses for its black cards: lighter than what it
        // sits on, whichever way round the theme is. The white text on
        // it is correct either way.
        color: theme.isDarkMode
            ? const Color(0xFF232326)
            : const Color(0xFF0B0B0B),
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _open,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 10, 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: theme.primaryColor.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.arrow_circle_up_rounded,
                    color: theme.primaryColor,
                    size: 23,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      DlHeading(
                        prompt.title,
                        fontSize: 19,
                        color: Colors.white,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 3),
                      Text(
                        prompt.message,
                        style: TextStyle(
                          fontSize: 13.5,
                          height: 1.35,
                          fontWeight: FontWeight.w600,
                          color: Colors.white.withValues(alpha: 0.72),
                        ),
                      ),
                      const SizedBox(height: 11),
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 15,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: theme.primaryColor,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              prompt.cta,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                          ),
                          if (!prompt.required_) ...[
                            const SizedBox(width: 6),
                            TextButton(
                              onPressed: _dismiss,
                              style: TextButton.styleFrom(
                                foregroundColor: Colors.white60,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                minimumSize: const Size(0, 36),
                                tapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                              ),
                              // "Not now", not "No". The answer is
                              // about this moment rather than about
                              // the update, and the next message will
                              // ask again.
                              child: const Text(
                                'Not now',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
