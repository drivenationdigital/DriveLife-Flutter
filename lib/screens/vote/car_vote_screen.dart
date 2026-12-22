import 'package:drivelife/utils/image_decode.dart';
import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:drivelife/api/car_vote_api.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/routes.dart';
import 'package:drivelife/screens/garage/vehicle_detail_screen.dart';
import 'package:drivelife/screens/vote/car_vote_bracket_screen.dart';
import 'package:drivelife/screens/vote/vote_standings.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:drivelife/widgets/coach_mark.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// The car vote.
///
/// WHAT THIS SCREEN IS
///
/// Two cars, side by side, pick one. Two of those a day — one from each
/// half of the bracket — until the field of 32 is down to one car.
///
/// THE TALLY IS NOT HERE UNTIL 8PM, AND THAT IS THE POINT
///
/// Voting runs on each person's own clock, so a single day's matchup is
/// open for about fifty hours across the world. A running count
/// published during that window is a bandwagon, and the earliest
/// timezones would set it. So the numbers arrive at the viewer's own
/// 8pm and not before, and the server is the only thing that decides
/// that — see dl_vote_matchup_public(). This screen cannot show a
/// tally it has not been sent.
///
/// A VOTE CANNOT BE CHANGED
///
/// Enforced by a unique key in the database, not by this screen. Which
/// is why a tap opens a confirmation rather than voting: an accidental
/// tap on a card you cannot undo is a worse outcome than one extra
/// sheet.
class CarVoteScreen extends StatefulWidget {
  /// Pre-loaded state, for tests only. The screen fetches when this is
  /// null, which is every real caller.
  @visibleForTesting
  final VoteToday? initialToday;

  /// Also tests only. The real screen gets these from the bracket
  /// payload, and only once the season has finished.
  @visibleForTesting
  final List<VoteStanding>? initialStandings;

  /// Offer the rules on a first visit.
  ///
  /// Off in tests, where a bottom sheet opening on its own over the
  /// screen under test would be in front of everything being
  /// measured. The sheet has its own tests.
  @visibleForTesting
  final bool showRules;

  const CarVoteScreen({
    super.key,
    this.initialToday,
    this.initialStandings,
    this.showRules = true,
  });

  @override
  State<CarVoteScreen> createState() => _CarVoteScreenState();
}

class _CarVoteScreenState extends State<CarVoteScreen> {
  // ── Palette ────────────────────────────────────────────────────────────────

  static const Color _gold = Color(ThemeProvider.PRIMARY_COLOR_CODE);
  static const Color _ink = Color(0xFF101010);
  static const Color _cream = Color(0xFFFAF7F1);
  static const Color _tile = Color(0xFFF2F2F2);
  static const Color _line = Color(0xFFE2E2E2);
  static const Color _muted = Color(0xFF767676);

  VoteToday _state = const VoteToday();
  bool _loading = true;

  /// How the whole field finished. Empty until the final is decided,
  /// which is the server's call and not this screen's - see
  /// dl_vote_standings().
  ///
  /// It comes from the BRACKET payload, not today's, because today's
  /// is two matchups and the standings are thirty-two cars. So this
  /// screen makes a second call, and only once there is a winner to
  /// make it for.
  List<VoteStanding> _standings = const [];

  /// The matchup a vote is in flight for, so one card can show a
  /// spinner without locking the other.
  int? _casting;

  /// The rules sheet, shown once by itself and after that only when
  /// asked for.
  ///
  /// Versioned in the key: if the game ever changes, a new id shows
  /// the new rules to people who read the old ones, rather than
  /// silently never mentioning it.
  static const String _rulesSeenKey = 'car_vote_rules_v1';

  /// The nouns this season uses — cars or photographs.
  ///
  /// THE ONLY THING ON THIS SCREEN THAT KNOWS THERE ARE TWO KINDS OF
  /// SEASON. Everything below asks it for a word and carries on; there
  /// is no `if (isPhotoSeason)` anywhere in here, and there should not
  /// be one. The bracket, the voting, the tally and the standings are
  /// identical either way, so a fork would be a fork in the wording
  /// pretending to be a fork in the feature.
  VoteWords get _words => _state.season?.words ?? VoteWords.cars;

  @override
  void initState() {
    super.initState();

    final seeded = widget.initialToday;

    if (widget.showRules) _offerRules();

    if (seeded != null) {
      _state = seeded;
      _standings = widget.initialStandings ?? const [];
      _loading = false;
      return;
    }

    _load();
  }

  /// The rules, the first time somebody opens the vote.
  ///
  /// A knockout on a daily clock is not guessable from two cars and a
  /// button: that the vote is one day long, that it cannot be changed,
  /// and that the numbers are hidden until 8pm are all things people
  /// work out by getting them wrong. So they are said once, up front,
  /// and then put behind the question mark in the corner for anybody
  /// who wants them again.
  ///
  /// After the first frame, not during it: a bottom sheet needs a
  /// Navigator and this runs from initState.
  void _offerRules() {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;

      if (await DlCoachMarks.seen(_rulesSeenKey)) return;

      if (!mounted) return;

      await DlCoachMarks.markSeen(_rulesSeenKey);

      if (!mounted) return;

      await _showRules();
    });
  }

  Future<void> _load() async {
    final next = await CarVoteAPI.today();

    if (!mounted) return;

    setState(() {
      _state = next;
      _loading = false;
    });

    // Un-awaited, and deliberately after the first paint: the winner
    // card is already on screen by now, and the table underneath it
    // can arrive a moment later. Blocking the whole screen on a
    // second request for something below the fold would be the wrong
    // way round.
    if (next.season?.winner != null) _loadStandings();
  }

  Future<void> _loadStandings() async {
    final bracket = await CarVoteAPI.bracket();

    if (!mounted || bracket.standings.isEmpty) return;

    setState(() => _standings = bracket.standings);
  }

  /// How the game works, in the order somebody needs it.
  ///
  /// Five lines and no more. This is a sheet standing between somebody
  /// and the thing they opened the app to do, so it earns its place by
  /// being shorter than the time it would take to work the same thing
  /// out by losing a vote.
  Future<void> _showRules() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DlHeading(
                  'How the ${_words.one} vote works',
                  fontSize: 21,
                  color: _ink,
                ),
                const SizedBox(height: 14),
                _rule(
                  _words.isPhotos
                      ? Icons.photo_camera_outlined
                      : Icons.directions_car_filled_outlined,
                  _words.rule,
                  _words.ruleBody,
                ),
                _rule(Icons.compare_arrows, 'Two votes a day', _words.twoADay),
                _rule(
                  Icons.lock_outline,
                  'A vote cannot be changed',
                  'One per matchup. That is why picking one asks you to '
                      'confirm it.',
                ),
                _rule(
                  Icons.visibility_off_outlined,
                  'The count is hidden until 8pm',
                  'Everybody votes on their own clock, so a running '
                      'total would just be whoever woke up first.',
                ),
                _rule(
                  Icons.emoji_events_outlined,
                  _words.lastStanding,
                  _words.lastStandingBody,
                ),
                const SizedBox(height: 6),
                SizedBox(
                  height: 50,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: _gold,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: () => Navigator.pop(sheet),
                    child: const Text(
                      'Got it',
                      style: TextStyle(fontWeight: FontWeight.w700),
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

  Widget _rule(IconData icon, String title, String body) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: _cream,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 18, color: _gold),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: DlType.body(
                    fontSize: 15,
                    color: _ink,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(body, style: DlType.body(fontSize: 13.5, color: _muted)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ── Looking ────────────────────────────────────────────────────────────────

  /// Open the vehicle itself: photographs, upgrades, the lot.
  ///
  /// A head to head between two thumbnails and two names is a vote on
  /// captions. The cars in here are real garage entries, and somebody
  /// deciding between them should be able to go and look at both
  /// before they commit to one they cannot change.
  ///
  /// This is why a tap no longer votes. The tile opens the car and
  /// voting is its own button - the safer way round, because a tap
  /// that opens something is recoverable and a tap that votes is not.
  /// Look at the thing properly before voting on it.
  ///
  /// A car opens its vehicle page — photos, mods, the lot. A photograph
  /// opens the POST it came from, because that is where it already
  /// lives: full size, with its caption, its likes and its comments.
  /// Building a second viewer for it would be a worse version of a
  /// screen the app already has.
  void _openSubject(VoteSubject subject) {
    if (!subject.opens) return;

    if (subject.isPhoto) {
      Navigator.pushNamed(
        context,
        AppRoutes.postDetail,
        // An int: postDetail calls toString() on what it is given.
        arguments: {'postId': subject.postId},
      );

      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => VehicleDetailScreen(garageId: '${subject.garageId}'),
      ),
    );
  }

  // ── Voting ─────────────────────────────────────────────────────────────────

  /// Confirm, then cast.
  ///
  /// The confirmation names the car rather than saying "are you sure",
  /// because the thing somebody gets wrong here is WHICH one they
  /// tapped, not whether they meant to vote.
  Future<void> _vote(VoteMatchup matchup, VoteSubject car) async {
    // Three different feelings for three different moments: the sheet
    // opening is a selection, the vote landing is a thing that
    // happened, and a refusal is a thing that did not. On a screen
    // whose whole interaction is one irreversible tap, the difference
    // between "that registered" and "that did not" is worth feeling
    // without reading.
    unawaited(HapticFeedback.selectionClick());

    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DlHeading('Vote for ${car.name}?', fontSize: 20, color: _ink),
              const SizedBox(height: 8),
              Text(
                'One vote per matchup, and it cannot be changed. The '
                'result is in at 8pm.',
                style: DlType.body(fontSize: 14, color: _muted),
              ),
              const SizedBox(height: 18),
              SizedBox(
                height: 50,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: _gold,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: () => Navigator.pop(sheet, true),
                  child: const Text(
                    'Yes, vote',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 46,
                child: TextButton(
                  onPressed: () => Navigator.pop(sheet, false),
                  child: Text(
                    'Not yet',
                    style: DlType.body(fontSize: 15, color: _muted),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _casting = matchup.id);

    final result = await CarVoteAPI.cast(
      matchupId: matchup.id,
      entryId: car.id,
    );

    if (!mounted) return;

    setState(() => _casting = null);

    if (!result.ok) {
      // Not vibrate(): that is a half-second buzz on Android, which
      // is a lot of punishment for a request that did not land.
      unawaited(HapticFeedback.heavyImpact());

      // 'already_voted' is not really a failure — it means a first tap
      // landed and this one did not — so the list is reloaded to show
      // the vote that IS recorded rather than leaving the card looking
      // untouched.
      if (result.code == 'already_voted') {
        await _load();
      }

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.message.isNotEmpty
                ? result.message
                : 'That vote did not go through.',
          ),
        ),
      );

      return;
    }

    unawaited(HapticFeedback.mediumImpact());

    final updated = result.matchup;

    if (updated == null) {
      await _load();
      return;
    }

    setState(() {
      _state = VoteToday(
        season: _state.season,
        matchups: _state.matchups
            .map((m) => m.id == updated.id ? updated : m)
            .toList(),
      );
    });
  }

  // ── Entering ───────────────────────────────────────────────────────────────

  /// Pick one thing to enter.
  ///
  /// A sheet rather than a screen: it is one list and one tap, and a
  /// push would put a back button between somebody and the thing they
  /// came here to do.
  ///
  /// WHAT IS IN THE LIST IS THE SERVER'S DECISION — /vote/options. For
  /// a car season it is their garage; for a photo season it is every
  /// still image across their own posts, FLATTENED. "Pick which shot
  /// competes" is one decision, and making somebody choose a post and
  /// then a photo inside it is two taps for it.
  Future<void> _enter() async {
    final available = await CarVoteAPI.options();

    if (!mounted) return;

    final words = available.words;

    if (available.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(words.nothingYet)));

      return;
    }

    final picked = await showModalBottomSheet<VoteOption>(
      context: context,
      backgroundColor: Colors.white,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 4),
              child: DlHeading(words.which, fontSize: 20, color: _ink),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Text(
                words.oneEach,
                style: DlType.body(fontSize: 13.5, color: _muted),
              ),
            ),
            Flexible(
              child: words.isPhotos
                  ? _photoPicker(sheet, available.options)
                  : _carPicker(sheet, available.options),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );

    if (picked == null || !mounted) return;

    final result = await CarVoteAPI.enter(
      garageId: picked.garageId,
      postId: picked.postId,
      mediaId: picked.mediaId,
    );

    if (!mounted) return;

    if (result.season != null) {
      setState(() {
        _state = VoteToday(season: result.season, matchups: _state.matchups);
      });
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result.ok
              ? words.entered
              : (result.message.isNotEmpty
                    ? result.message
                    : 'That did not go through.'),
        ),
      ),
    );
  }

  /// Their garage, as a list. A car is a name first.
  Widget _carPicker(BuildContext sheet, List<VoteOption> options) {
    return ListView.builder(
      shrinkWrap: true,
      itemCount: options.length,
      itemBuilder: (_, i) {
        final option = options[i];

        return ListTile(
          title: Text(
            option.name,
            style: DlType.body(
              fontSize: 15,
              color: _ink,
              fontWeight: FontWeight.w600,
            ),
          ),
          subtitle: option.date.isEmpty
              ? null
              : Text(
                  option.date,
                  style: DlType.body(fontSize: 13, color: _muted),
                ),
          trailing: const Icon(Icons.chevron_right, color: _muted, size: 20),
          onTap: () => Navigator.pop(sheet, option),
        );
      },
    );
  }

  /// Their photographs, as a grid.
  ///
  /// A grid and not a list, because a photograph is not a name — the
  /// only way to pick between two of your own shots is to see them, and
  /// a list of captions ("", "", "sunset") is not a choice anybody can
  /// make.
  Widget _photoPicker(BuildContext sheet, List<VoteOption> options) {
    return GridView.builder(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 6,
        mainAxisSpacing: 6,
      ),
      itemCount: options.length,
      itemBuilder: (_, i) {
        final option = options[i];

        return InkWell(
          onTap: () => Navigator.pop(sheet, option),
          borderRadius: BorderRadius.circular(10),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: option.photo.isEmpty
                ? Container(
                    color: _tile,
                    child: const Center(
                      child: Icon(
                        Icons.photo_outlined,
                        color: _muted,
                        size: 20,
                      ),
                    ),
                  )
                : CachedNetworkImage(
                    imageUrl: option.photo,
                    // Decoded for no wider than the screen; the source can be far wider.
                    memCacheWidth: decodeWidthFor(context),
                    fit: BoxFit.cover,
                    placeholder: (_, __) => Container(color: _tile),
                    errorWidget: (_, __, ___) => Container(color: _tile),
                  ),
          ),
        );
      },
    );
  }

  Future<void> _withdraw() async {
    final result = await CarVoteAPI.withdraw();

    if (!mounted) return;

    if (result.season != null) {
      setState(() {
        _state = VoteToday(season: result.season, matchups: _state.matchups);
      });
    }

    if (!result.ok && result.message.isNotEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(result.message)));
    }
  }

  // ── Pieces ─────────────────────────────────────────────────────────────────

  /// "ROUND 2 · BRACKET A", or "THE FINAL".
  static String _label(VoteMatchup matchup) {
    if (matchup.isFinal) return 'The final';

    final half = matchup.half == 1 ? 'A' : 'B';

    return 'Round ${matchup.round} · Bracket $half';
  }

  /// "8pm", "7:30pm" — the clock as somebody would say it.
  static String _clock(DateTime? at) {
    if (at == null) return '';

    final hour = at.hour % 12 == 0 ? 12 : at.hour % 12;
    final suffix = at.hour < 12 ? 'am' : 'pm';

    return at.minute == 0
        ? '$hour$suffix'
        : '$hour:${at.minute.toString().padLeft(2, '0')}$suffix';
  }

  Widget _sectionLabel(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: DlHeading(text, fontSize: 12, color: _gold, letterSpacing: 1.0),
  );

  /// One car, as a tappable tile.
  ///
  /// NO HEIGHT OF ITS OWN. The pair is measured by an IntrinsicHeight
  /// row above, so the taller of the two sets both — which is what
  /// stops a long name on one side overflowing a number picked by hand
  /// for the other.
  Widget _carTile({
    required VoteMatchup matchup,
    required VoteSubject? car,
    required bool isA,
  }) {
    if (car == null) {
      return Container(
        decoration: BoxDecoration(
          color: _tile,
          borderRadius: BorderRadius.circular(12),
        ),
        padding: const EdgeInsets.all(14),
        child: Center(
          child: Text(
            'Waiting on an earlier round',
            textAlign: TextAlign.center,
            style: DlType.body(fontSize: 13, color: _muted),
          ),
        ),
      );
    }

    final mine = matchup.myVote == car.id;
    final votes = isA ? matchup.votesA : matchup.votesB;
    final won = matchup.winnerEntryId == car.id;
    final busy = _casting == matchup.id;

    final share = matchup.revealed && matchup.totalVotes > 0
        ? votes / matchup.totalVotes
        : 0.0;

    return Material(
      color: mine ? _cream : Colors.white,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _openSubject(car),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: won ? _gold : (mine ? _gold : _line),
              width: won || mine ? 1.6 : 1,
            ),
          ),
          padding: const EdgeInsets.all(8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: AspectRatio(
                  // Square, where this was 4:3. The tile is half a
                  // phone wide, so the photograph is the one thing in
                  // it with any size to give — and at 4:3 it was
                  // barely taller than the two lines of words under
                  // it. Square buys a third more height in the same
                  // width; going taller still would crop the ends off
                  // a car, which is what somebody is voting on.
                  aspectRatio: 1,
                  child: car.photo.isEmpty
                      ? Container(
                          color: _tile,
                          child: const Center(
                            child: Icon(
                              Icons.directions_car_filled_outlined,
                              color: _muted,
                              size: 26,
                            ),
                          ),
                        )
                      : CachedNetworkImage(
                          imageUrl: car.photo,
                          // Decoded for no wider than the screen; the source can be far wider.
                          memCacheWidth: decodeWidthFor(context),
                          fit: BoxFit.cover,
                          placeholder: (_, __) => Container(color: _tile),
                          errorWidget: (_, __, ___) => Container(
                            color: _tile,
                            child: const Center(
                              child: Icon(
                                Icons.directions_car_filled_outlined,
                                color: _muted,
                                size: 26,
                              ),
                            ),
                          ),
                        ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                car.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: DlType.body(
                  fontSize: 14.5,
                  color: _ink,
                  fontWeight: FontWeight.w700,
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

              // Everything below here hangs off the BOTTOM of the
              // tile, not off the words above it.
              //
              // The two tiles are already the same height - see the
              // IntrinsicHeight in _matchupCard - but their contents
              // stacked from the top, so a car whose name ran to two
              // lines pushed its Vote button a line lower than the
              // one beside it. A Spacer has no intrinsic height, so
              // it takes up the slack without changing what
              // IntrinsicHeight measures.
              const Spacer(),

              // Its own button, and only while there is a vote to
              // cast. FittedBox because "Vote" is three letters in
              // English and may be ten in anything else, in a tile
              // that is about 140 points wide on a small phone.
              if (matchup.isOpen && !matchup.haveVoted) ...[
                const SizedBox(height: 8),
                SizedBox(
                  height: 36,
                  width: double.infinity,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: _gold,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(9),
                      ),
                    ),
                    onPressed: busy ? null : () => _vote(matchup, car),
                    child: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'Vote',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ),
                ),
              ],

              // The numbers, only once the server has sent them. Before
              // the viewer's own 8pm there is nothing here at all —
              // not a zero, not a hidden bar.
              if (matchup.revealed) ...[
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: SizedBox(
                    height: 6,
                    child: LinearProgressIndicator(
                      value: share.clamp(0.0, 1.0),
                      backgroundColor: _tile,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        won ? _gold : _muted,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '$votes ${votes == 1 ? 'vote' : 'votes'}',
                  style: DlType.body(
                    fontSize: 12.5,
                    color: won ? _gold : _muted,
                    fontWeight: won ? FontWeight.w700 : FontWeight.w400,
                  ),
                ),
              ],

              if (mine) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    const Icon(Icons.check_circle, color: _gold, size: 15),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        'Your vote',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: DlType.body(
                          fontSize: 12.5,
                          color: _gold,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// One head to head.
  Widget _matchupCard(VoteMatchup matchup) {
    // What the card says underneath, which is a different sentence in
    // every state and is the only thing telling somebody whether to
    // come back later.
    String footer;

    final look = _words.tapToLook;

    if (matchup.isPending) {
      footer = 'Both ${_words.many} are decided by earlier rounds.';
    } else if (matchup.isOpen && !matchup.haveVoted) {
      final closes = _clock(matchup.closesAt);

      footer = closes.isEmpty
          ? '$look The result is in this evening.'
          : '$look Voting closes at $closes.';
    } else if (matchup.isOpen) {
      final closes = _clock(matchup.closesAt);

      footer = closes.isEmpty
          ? 'Voted. Come back this evening for the result.'
          : 'Voted. The result is in at $closes.';
    } else if (matchup.revealed && !matchup.isSettled) {
      footer =
          'Still being voted on elsewhere in the world, so this can '
          'move. It is final tomorrow morning.';
    } else if (matchup.isTie) {
      footer = 'Level on votes, so the higher seed goes through.';
    } else if (matchup.revealed) {
      footer = matchup.haveVoted
          ? 'Done. That is the result.'
          : 'Done. You did not vote on this one.';
    } else {
      final opens = _clock(matchup.opensAt);

      footer = opens.isEmpty ? 'Opens in the morning.' : 'Opens at $opens.';
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _line),
      ),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: DlHeading(
                  _label(matchup),
                  fontSize: 11.5,
                  color: matchup.isFinal ? _gold : _muted,
                  letterSpacing: 0.8,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (matchup.isOpen && !matchup.haveVoted)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: _cream,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: _gold),
                  ),
                  child: DlHeading(
                    'Vote now',
                    fontSize: 10.5,
                    color: _gold,
                    letterSpacing: 0.6,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),

          // IntrinsicHeight, not a height. The two tiles have to be the
          // same height whatever is in them, and the only honest way to
          // get that is to measure the taller one — a number typed here
          // has to be re-guessed at every text scale.
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _carTile(
                    matchup: matchup,
                    car: matchup.entryA,
                    isA: true,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _carTile(
                    matchup: matchup,
                    car: matchup.entryB,
                    isA: false,
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 10),
          Text(footer, style: DlType.body(fontSize: 12.5, color: _muted)),
        ],
      ),
    );
  }

  /// The entry card, while a season is still taking cars.
  Widget _entryCard(VoteSeason season) {
    final mine = season.myEntry;

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: _cream,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _gold.withValues(alpha: 0.4)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DlHeading(
            mine == null || mine.isWithdrawn
                ? 'Enter your ${season.words.one}'
                : 'You are in',
            fontSize: 20,
            color: _ink,
          ),
          const SizedBox(height: 6),
          Text(
            mine == null || mine.isWithdrawn
                ? '${season.words.rule}. ${season.size} of them make the '
                      'bracket, and then everybody votes.'
                : mine.isAccepted
                ? 'Your ${season.words.one} made the field of '
                      '${season.size}.'
                : 'Entered. We pick the field of ${season.size} when '
                      'entries close.',
            style: DlType.body(fontSize: 14, color: _muted),
          ),
          if (mine?.subject != null) ...[
            const SizedBox(height: 10),
            Text(
              mine!.subject!.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: DlType.body(
                fontSize: 15,
                color: _ink,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              if (season.canEnter)
                Expanded(
                  child: SizedBox(
                    height: 46,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: _gold,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: _enter,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          season.words.enter,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ),
                )
              else if (mine != null && !mine.isWithdrawn)
                Expanded(
                  child: SizedBox(
                    height: 46,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _ink,
                        side: const BorderSide(color: _line),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      onPressed: season.isTakingEntries ? _withdraw : null,
                      child: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text('Take it out'),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '${season.entries} entered so far',
            style: DlType.body(fontSize: 12.5, color: _muted),
          ),
        ],
      ),
    );
  }

  /// The winner, once there is one.
  Widget _winnerCard(VoteSubject car) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: _ink,
        borderRadius: BorderRadius.circular(16),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (car.photo.isNotEmpty)
            AspectRatio(
              aspectRatio: 16 / 9,
              child: CachedNetworkImage(
                imageUrl: car.photo,
                // Decoded for no wider than the screen; the source can be far wider.
                memCacheWidth: decodeWidthFor(context),
                fit: BoxFit.cover,
                placeholder: (_, __) => Container(color: _tile),
                errorWidget: (_, __, ___) => Container(color: _tile),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DlHeading(
                  'Your ${_words.one} of the year',
                  fontSize: 11.5,
                  color: _gold,
                  letterSpacing: 1.0,
                ),
                const SizedBox(height: 6),
                Text(
                  car.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: DlType.body(
                    fontSize: 22,
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (car.owner.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    car.owner,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DlType.body(fontSize: 14, color: Colors.white70),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// A day with no vote on it.
  ///
  /// There are two of these in an 18-day season, and they are not a
  /// gap in the schedule — a round cannot follow the one that feeds it
  /// by a single day, because the day is a different length of time in
  /// different places. Said plainly rather than left looking broken.
  Widget _restDay() {
    return Container(
      decoration: BoxDecoration(
        color: _tile,
        borderRadius: BorderRadius.circular(16),
      ),
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DlHeading('No vote today', fontSize: 18, color: _ink),
          const SizedBox(height: 6),
          Text(
            'The next round needs yesterday\'s votes to finish everywhere '
            'first. Back tomorrow.',
            style: DlType.body(fontSize: 14, color: _muted),
          ),
        ],
      ),
    );
  }

  Widget _empty() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 60, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const DlHeading('No vote running', fontSize: 24, color: _ink),
          const SizedBox(height: 8),
          Text(
            'When the next one opens you will be able to enter '
            'something of your own and vote on everybody else\'s.',
            style: DlType.body(fontSize: 15, color: _muted),
          ),
        ],
      ),
    );
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final season = _state.season;

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new, color: _ink, size: 20),
          onPressed: () => Navigator.pop(context),
        ),
        centerTitle: true,
        title: Text(
          '${_words.oneUpper} vote',
          style: const TextStyle(
            color: _ink,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.help_outline, color: _ink, size: 21),
            tooltip: 'How it works',
            onPressed: _showRules,
          ),
          if (season != null && !season.isTakingEntries)
            IconButton(
              icon: const Icon(
                Icons.account_tree_outlined,
                color: _ink,
                size: 21,
              ),
              tooltip: 'The bracket',
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const CarVoteBracketScreen()),
              ),
            ),
        ],
      ),
      body: _loading
          ? const Center(
              child: CircularProgressIndicator(color: _gold, strokeWidth: 2),
            )
          : season == null
          ? _empty()
          : RefreshIndicator(
              color: _gold,
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
                children: [
                  _sectionLabel(season.title),

                  if (season.winner != null) _winnerCard(season.winner!),

                  // Everybody else. Thirty-one people lost and a
                  // results screen that stops at the winner is a
                  // results screen for one of the thirty-two.
                  if (_standings.isNotEmpty) ...[
                    VoteStandingsList(
                      standings: _standings,
                      onTapSubject: _openSubject,
                      words: _words,
                      // The card above is already the winner, with
                      // their photograph on it.
                      showWinner: false,
                    ),
                    const SizedBox(height: 8),
                  ],

                  if (season.isTakingEntries) _entryCard(season),

                  if (season.isRunning) ...[
                    if (_state.matchups.isEmpty)
                      _restDay()
                    else
                      for (final matchup in _state.matchups)
                        _matchupCard(matchup),
                  ],

                  if (season.isFinished && season.winner == null) _restDay(),
                ],
              ),
            ),
    );
  }
}
