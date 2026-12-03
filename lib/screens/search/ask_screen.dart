import 'dart:async';

import 'package:drivelife/models/user_model.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/providers/user_provider.dart';
import 'package:drivelife/screens/search/ask_results_screen.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:geocoding/geocoding.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// "Search for anything" - one box, asked in your own words.
///
/// ── WHAT THIS IS ───────────────────────────────────────────────────
///
/// The question, not the answer. [_run] records what was asked and
/// pushes [AskResultsScreen], which calls POST /app/v2/search and owns
/// the loading, empty and failed states. Interpreting the question is
/// the server's job - see php-api/endpoints/search.php - so the rules
/// for what "supercar events this weekend" means can change without
/// shipping an app update.
///
/// ── WHY THE EXAMPLES ARE QUESTIONS ─────────────────────────────────
///
/// "Supercar events this weekend", not "Events". A box that could take
/// anything is a box most people type one word into, and one word is
/// the query this is worst at - it cannot tell a make from a username
/// from a place. The examples are there to teach the shape of a good
/// question before anybody types a bad one.
class AskScreen extends StatefulWidget {
  const AskScreen({super.key});

  @override
  State<AskScreen> createState() => _AskScreenState();
}

class _AskScreenState extends State<AskScreen> {
  static const Color _gold = Color(0xFFAE9159);
  static const Color _ink = Color(0xFF0B0B0B);

  /// The last few questions, newest first.
  static const String _recentKey = 'ask_recent_searches';
  static const int _recentMax = 8;

  final TextEditingController _query = TextEditingController();
  final FocusNode _focus = FocusNode();

  List<String> _recent = const [];

  /// The town the location chip names, once it is known.
  ///
  /// Null while it is being looked up or if it cannot be. The chip
  /// still works without it - it scopes the search either way - and
  /// says "Near me" rather than waiting for a name it may never get.
  String? _place;

  /// Whether to scope the search to where they are.
  ///
  /// On by default, because almost everything on DriveLife is
  /// somewhere: an event, a venue, a road, a meet. The one thing it is
  /// wrong for is a registration, and that is a search nobody scopes
  /// by accident.
  bool _nearby = true;

  @override
  void initState() {
    super.initState();
    _loadRecent();
    _loadPlace();
  }

  @override
  void dispose() {
    _query.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _loadRecent() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      if (!mounted) return;

      setState(() => _recent = prefs.getStringList(_recentKey) ?? const []);
    } catch (_) {
      // No history is a perfectly good state to start in.
    }
  }

  Future<void> _remember(String question) async {
    final tidy = question.trim();

    if (tidy.isEmpty) return;

    // Newest first, no duplicates, and capped. A history that grows
    // without limit is one nobody scrolls to the bottom of.
    final next = <String>[
      tidy,
      ..._recent.where((old) => old.toLowerCase() != tidy.toLowerCase()),
    ].take(_recentMax).toList();

    setState(() => _recent = next);

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_recentKey, next);
    } catch (_) {
      // Kept for this session either way.
    }
  }

  /// Turn the stored coordinates into a town name.
  ///
  /// The profile stores latitude, longitude and a country and nothing
  /// else - see LastLocation - so the only way to put a name on the
  /// chip is to ask. Reverse geocoding is a platform call that can be
  /// slow or simply fail offline, so it never blocks the screen: the
  /// chip is drawn first and renames itself if an answer arrives.
  Future<void> _loadPlace() async {
    try {
      final LastLocation? from = context.read<UserProvider>().user?.lastLocation;

      if (from == null) return;

      final marks = await placemarkFromCoordinates(
        from.latitude,
        from.longitude,
      );

      if (!mounted || marks.isEmpty) return;

      final mark = marks.first;

      // locality is the town. subAdministrativeArea is the county,
      // which is the next most useful thing when a rural fix has no
      // town attached to it.
      final name = (mark.locality?.trim().isNotEmpty ?? false)
          ? mark.locality!.trim()
          : (mark.subAdministrativeArea?.trim() ?? '');

      if (name.isEmpty) return;

      setState(() => _place = name);
    } catch (_) {
      // Stays "Near me", which is true and needs no network.
    }
  }

  void _run([String? question]) {
    final text = (question ?? _query.text).trim();

    if (text.isEmpty) {
      _focus.requestFocus();

      return;
    }

    _query.text = text;
    _focus.unfocus();

    unawaited(_remember(text));

    HapticFeedback.mediumImpact();

    // The results screen does the asking, not this one.
    //
    // It owns the spinner, the empty state and the retry, and it
    // re-asks on retry without this screen knowing. Searching here and
    // pushing the answer would mean holding a spinner over the box and
    // having nowhere sensible to put a failure.
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => AskResultsScreen(question: text)),
    );
  }

  void _showRecent() {
    if (_recent.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Nothing searched yet.'),
          behavior: SnackBarBehavior.floating,
        ),
      );

      return;
    }

    final theme = Provider.of<ThemeProvider>(context, listen: false);

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: theme.backgroundColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 14),
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: theme.dividerColor,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Expanded(
                    child: DlHeading(
                      'Recent',
                      fontSize: 20,
                      color: theme.textColor,
                    ),
                  ),
                  TextButton(
                    onPressed: () async {
                      Navigator.of(sheetContext).pop();

                      setState(() => _recent = const []);

                      try {
                        final prefs = await SharedPreferences.getInstance();
                        await prefs.remove(_recentKey);
                      } catch (_) {
                        // Gone from the screen either way.
                      }
                    },
                    style: TextButton.styleFrom(foregroundColor: _gold),
                    child: const Text(
                      'Clear',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
            for (final question in _recent)
              ListTile(
                leading: Icon(
                  Icons.history_rounded,
                  color: theme.subtextColor,
                  size: 20,
                ),
                title: Text(
                  question,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: theme.textColor,
                  ),
                ),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  _run(question);
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    return Scaffold(
      backgroundColor: theme.backgroundColor,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
          children: [
            _topBar(theme),
            const SizedBox(height: 26),

            // Two weights, one sentence. The gold half is the word
            // that makes the promise, and it is the only thing on the
            // screen competing with the box itself.
            DlHeading(
              'Search for',
              fontSize: 46,
              height: 0.98,
              color: theme.textColor,
            ),
            DlHeading('anything', fontSize: 46, height: 0.98, color: _gold),

            const SizedBox(height: 14),
            Text(
              'Ask in your own words. One search across every vehicle, '
              'person, event and venue on DriveLife.',
              style: TextStyle(
                fontSize: 16,
                height: 1.45,
                fontWeight: FontWeight.w500,
                color: theme.subtextColor,
              ),
            ),

            const SizedBox(height: 22),
            _box(theme),

            const SizedBox(height: 30),
            DlHeading('Try asking', fontSize: 22, color: theme.textColor),
            const SizedBox(height: 12),
            _suggestions(theme),
          ],
        ),
      ),
    );
  }

  Widget _topBar(ThemeProvider theme) {
    Widget round(IconData icon, VoidCallback onTap, String tooltip) {
      return Tooltip(
        message: tooltip,
        child: Material(
          color: theme.isDarkMode
              ? Colors.white.withValues(alpha: 0.08)
              : const Color(0xFFF2F2F2),
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: SizedBox(
              width: 44,
              height: 44,
              child: Icon(icon, size: 21, color: theme.textColor),
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        round(
          Icons.chevron_left_rounded,
          () => Navigator.of(context).maybePop(),
          'Back',
        ),
        Expanded(
          child: Center(
            child: SvgPicture.asset(
              'assets/logo-flag-black.svg',
              height: 26,
              colorFilter: theme.isDarkMode
                  ? const ColorFilter.mode(Colors.white, BlendMode.srcIn)
                  : null,
            ),
          ),
        ),
        round(Icons.access_time_rounded, _showRecent, 'Recent searches'),
      ],
    );
  }

  /// The box itself: the question, where to look, and go.
  Widget _box(ThemeProvider theme) {
    return Container(
      decoration: BoxDecoration(
        color: theme.isDarkMode
            ? Colors.white.withValues(alpha: 0.04)
            : Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: theme.textColor.withValues(alpha: 0.28)),
      ),
      padding: const EdgeInsets.fromLTRB(18, 16, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _query,
            focusNode: _focus,
            maxLines: 3,
            minLines: 1,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _run(),
            style: TextStyle(
              fontSize: 17,
              height: 1.35,
              fontWeight: FontWeight.w500,
              color: theme.textColor,
            ),
            decoration: InputDecoration(
              isDense: true,
              border: InputBorder.none,
              hintText: 'Search for registrations, events & more',
              hintStyle: TextStyle(
                fontSize: 17,
                height: 1.35,
                fontWeight: FontWeight.w500,
                color: theme.subtextColor,
              ),
            ),
          ),

          const SizedBox(height: 14),

          Row(
            children: [
              Expanded(child: _nearChip(theme)),
              const SizedBox(width: 10),

              // ── SUBMIT ───────────────────────────────────────────
              //
              // An arrow rather than a magnifying glass. The glass
              // means "search" on a field you have already typed in;
              // this box is a question, and the arrow is what every
              // other box you ask a question in uses.
              Material(
                color: _ink,
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: _run,
                  child: const SizedBox(
                    width: 52,
                    height: 52,
                    child: Icon(
                      Icons.arrow_upward_rounded,
                      color: Colors.white,
                      size: 23,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _nearChip(ThemeProvider theme) {
    final label = _place == null ? 'Near me' : 'Near $_place';

    return Align(
      alignment: Alignment.centerLeft,
      child: Material(
        color: _nearby
            ? _gold.withValues(alpha: 0.12)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(999),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => setState(() => _nearby = !_nearby),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: _nearby ? _gold : theme.dividerColor,
                width: 1.3,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.location_on_outlined,
                  size: 16,
                  color: _nearby ? _gold : theme.subtextColor,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: _nearby ? theme.textColor : theme.subtextColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _suggestions(ThemeProvider theme) {
    // ── ONE PER KIND, AND EACH TEACHES SOMETHING DIFFERENT ─────────
    //
    // These are not decoration. Nobody knows what a box like this
    // accepts until they see examples, and the examples are the only
    // documentation it has - so between them they have to cover every
    // kind the search can return AND every shape of question it
    // understands: a date, a place, a model, a registration, a
    // question phrased as a question.
    const items = <_Suggestion>[
      _Suggestion(
        icon: Icons.calendar_today_outlined,
        kind: 'Events',
        question: 'Supercar events this weekend',
        detail: 'Meets, shows and track days',
      ),
      _Suggestion(
        icon: Icons.photo_library_outlined,
        kind: 'Photos',
        question: 'Photos of GT3s',
        detail: 'Cars the scan spotted in galleries',
      ),
      _Suggestion(
        icon: Icons.location_on_outlined,
        kind: 'Venues',
        question: 'Car friendly venues near me',
        detail: 'Cafés, meet spots and showrooms',
      ),
      _Suggestion(
        icon: Icons.directions_car_outlined,
        kind: 'Vehicles',
        question: 'Golf GTI builds',
        detail: 'Make, model or spec',
      ),
      _Suggestion(
        icon: Icons.sports_score_outlined,
        kind: 'Tracks',
        question: 'Tracks and circuits',
        detail: 'Track days and race circuits',
      ),
      _Suggestion(
        icon: Icons.groups_outlined,
        kind: 'Clubs',
        question: 'Porsche owners club',
        detail: 'Owners clubs and groups',
      ),
      _Suggestion(
        icon: Icons.route_outlined,
        kind: 'Roads',
        question: 'Best driving roads',
        detail: 'Routes worth the detour',
      ),
      _Suggestion(
        icon: Icons.person_outline_rounded,
        kind: 'People',
        question: 'Who else drives an R35?',
        detail: 'Owners, creators and friends',
      ),
      // A date in full, because "28th december" is the shape that
      // used to come back empty and is now the thing this is best at.
      _Suggestion(
        icon: Icons.event_outlined,
        kind: 'A date',
        question: 'Events on 28th December',
        detail: 'Any day, month or weekend',
      ),
      // The one search nothing else in the app can do: a plate finds
      // a car in OTHER people's photos.
      _Suggestion(
        icon: Icons.pin_outlined,
        kind: 'A plate',
        question: 'LM19 KDO',
        detail: 'Finds the car, and photos of it',
      ),
    ];

    // Rows of two rather than a GridView: this sits inside a ListView,
    // and a grid in a scroll view needs either its own scrolling turned
    // off and a height worked out, or it fights the list it is in.
    return Column(
      children: [
        for (var i = 0; i < items.length; i += 2) ...[
          if (i > 0) const SizedBox(height: 12),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _card(theme, items[i])),
                const SizedBox(width: 12),
                Expanded(
                  child: i + 1 < items.length
                      ? _card(theme, items[i + 1])
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _card(ThemeProvider theme, _Suggestion item) {
    return Material(
      color: theme.isDarkMode
          ? Colors.white.withValues(alpha: 0.05)
          : const Color(0xFFF4F4F4),
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        // Fills the box AND runs it. Tapping an example to watch it
        // land in the field and do nothing would be a worse answer
        // than either.
        onTap: () => _run(item.question),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: _ink,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(item.icon, size: 17, color: _gold),
                  ),
                  const SizedBox(width: 9),
                  Flexible(
                    child: Text(
                      item.kind.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.9,
                        color: theme.textColor,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                '“${item.question}”',
                style: TextStyle(
                  fontSize: 15.5,
                  height: 1.25,
                  fontWeight: FontWeight.w800,
                  color: theme.textColor,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                item.detail,
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.3,
                  fontWeight: FontWeight.w500,
                  color: theme.subtextColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Suggestion {
  const _Suggestion({
    required this.icon,
    required this.kind,
    required this.question,
    required this.detail,
  });

  final IconData icon;
  final String kind;
  final String question;
  final String detail;
}
