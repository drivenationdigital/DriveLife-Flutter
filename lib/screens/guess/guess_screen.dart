import 'package:share_plus/share_plus.dart';
import 'dart:async';
import 'dart:ui' show ImageFilter;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:drivelife/api/guess_api.dart';
import 'package:drivelife/models/game_boosts.dart';
import 'package:drivelife/providers/points_provider.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/routes.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:drivelife/widgets/games/boost_button.dart';
import 'package:drivelife/widgets/points/points_reward.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// Guess the car.
///
/// " at 8pm", or nothing at all when the time is unknown.
///
/// A joiner rather than a plain interpolation, so each sentence reads
/// correctly BOTH ways: "Answer revealed at 8pm" and, against a
/// server that did not send the time, "Answer revealed". Writing
/// that condition out at every call site is where a stray " at ."
/// comes from.
String _at(String? label) => label == null || label.isEmpty ? '' : ' at $label';

/// One puzzle a day, four options, one guess, locked in. The answer is
/// revealed to everybody at once when it closes.
///
/// ── NO HOUR IS WRITTEN DOWN IN THIS FILE ────────────────────────────
///
/// It used to say "opens at 7am, closes at 7pm", and so did about ten
/// sentences below. Those hours are not a property of the game: they
/// are two columns on each puzzle's row, set when it is scheduled.
/// Moving the game to 8am and 8pm therefore changed the behaviour and
/// left every sentence here claiming 7 - the screen contradicting
/// itself about the single fact it exists to convey.
///
/// Every label now reads [GuessGame.closesLabel] or
/// [GuessGame.opensLabel], which come from the row. Where the time is
/// not known those are empty and the sentence is written to survive
/// that, so it is vague rather than wrong.
///
/// The server never sends the answer before close, so there is nothing
/// in this file that could leak it — `game.answer` is simply null until
/// the game is over.
class GuessScreen extends StatefulWidget {
  /// Which tab to open on. 0 play, 1 leaderboard.
  ///
  /// The result notification deep-links to the leaderboard, because the
  /// result is why it was sent — opening on the puzzle would show a
  /// game that is already over.
  final int initialTab;

  /// One particular day, YYYY-MM-DD, or null for today.
  ///
  /// Shared links are dated, so that one sent on Tuesday still means
  /// Tuesday's car on Friday. Without this the app opened on whatever
  /// was running when the link was tapped, which for anybody who
  /// followed it late was a different game entirely from the one being
  /// talked about.
  final String? date;

  const GuessScreen({super.key, this.initialTab = 0, this.date});

  @override
  State<GuessScreen> createState() => _GuessScreenState();
}

class _GuessScreenState extends State<GuessScreen>
    with SingleTickerProviderStateMixin {
  static const Color _ink = Color(0xFF111113);
  static const Color _panel = Color(0xFF1E1E21);

  late final TabController _tabs = TabController(
    length: 2,
    initialIndex: widget.initialTab.clamp(0, 1),
    vsync: this,
  );

  GuessGame? _today;
  List<GuessGame> _history = const [];

  /// How many days of history to ask for.
  ///
  /// Seven to start with, because the list sits under today's game and
  /// a month of it between the card and the leaderboard would make the
  /// history the page. Thirty is the server's ceiling — see
  /// dl_guess_history.
  int _historyDays = 7;

  static const int _historyMax = 30;

  List<GuessRank> _board = const [];
  int _myCorrect = 0;

  /// Games in a row. See [GuessStreak] for why it counts playing.
  GuessStreak _streak = GuessStreak.none;
  int? _myRank;
  String _scope = 'worldwide';

  bool _loading = true;
  bool _sending = false;

  /// A points purchase is in flight.
  ///
  /// Separate from [_sending], which is a guess being saved. They lock
  /// different things: a guess in flight must not be followed by a
  /// hint, and a hint in flight must not be followed by a guess, so
  /// both buttons read both flags.
  bool _buying = false;

  /// Finished games whose answer this person has asked to see.
  ///
  /// Per screen, not persisted. Reopening offers the reveal again,
  /// which is right: the pause before tapping is the only tension the
  /// game has left once the clock has passed 7pm.
  final Set<int> _revealed = {};

  /// Ticks the thirty-second clock. One timer for the screen.
  Timer? _tick;

  /// When the clock runs out, by the device's clock.
  ///
  /// Derived from the server's time_left_ms at reveal, never from the
  /// full thirty seconds, so a backgrounded app or a slow frame can
  /// never hand somebody more time than the server will honour. Null
  /// means no clock at all, which is NOT the same as a clock at zero.
  DateTime? _deadline;

  /// Games whose clock this screen has already started.
  ///
  /// The reveal is idempotent server-side, so a second call is
  /// harmless -- but without this it would be a POST per rebuild.
  final Set<int> _clockStarted = {};

  /// A reveal is in flight.
  bool _startingClock = false;

  /// How long is left on the clock, never negative.
  Duration get _timeLeft {
    final at = _deadline;

    if (at == null) return Duration.zero;

    final left = at.difference(DateTime.now());

    return left.isNegative ? Duration.zero : left;
  }

  /// The clock has run out.
  ///
  /// Guarded on a deadline existing, so a game with no clock -- an
  /// older server, or a past day being read back -- is never treated
  /// as expired. Without that guard every untimed game would look
  /// like a timed-out one and refuse every tap.
  bool get _outOfTime => _deadline != null && _timeLeft <= Duration.zero;

  @override
  void initState() {
    super.initState();

    // The clock may only start while the car is actually on screen.
    // This screen can open straight onto the leaderboard -- a tap
    // from a result notification does exactly that -- and starting
    // the thirty seconds behind a tab the player is not looking at
    // would spend their go without showing them anything.
    _tabs.addListener(_tabChanged);

    _load();
  }

  void _tabChanged() {
    if (_tabs.indexIsChanging || _tabs.index != 0) return;

    _maybeStartClock(_today);
  }

  @override
  void dispose() {
    _tick?.cancel();
    _tabs.removeListener(_tabChanged);
    _tabs.dispose();
    super.dispose();
  }

  /// The day being looked at, or null for today.
  ///
  /// Starts at whatever the link asked for and clears when the person
  /// taps back to today, so the screen is never stuck in the past.
  late String? _viewingDate = widget.date;

  /// Back to the current game.
  void _backToToday() {
    if (_viewingDate == null) return;

    setState(() => _viewingDate = null);
    _load();
  }

  Future<void> _load() async {
    if (mounted) setState(() => _loading = true);

    final results = await Future.wait([
      GuessAPI.today(date: _viewingDate),
      GuessAPI.history(days: _historyDays),
      GuessAPI.leaderboard(scope: _scope),
    ]);

    if (!mounted) return;

    final board =
        results[2]
            as ({
              List<GuessRank> entries,
              int correct,
              int? rank,
              GuessStreak streak,
            });

    setState(() {
      _today = results[0] as GuessGame?;
      _history = results[1] as List<GuessGame>;
      _board = board.entries;
      _myCorrect = board.correct;
      _myRank = board.rank;
      _streak = board.streak;
      _loading = false;
    });

    // After the setState, not inside it: this posts to the server and
    // sets the game again with the deadline it hands back.
    await _maybeStartClock(_today);
  }

  /// Start the server's clock, the first time the car is on screen.
  ///
  /// Only for a game that is open and not yet finished. A closed game,
  /// a finished one and a past day are all being read rather than
  /// played, and starting a clock on one would burn a go nobody took.
  ///
  /// Against a server without /guess/reveal this returns null, the
  /// game stays untimed, and no countdown is drawn. That is what keeps
  /// the app shippable before the endpoint is live.
  Future<void> _maybeStartClock(GuessGame? game) async {
    if (game == null || _startingClock) return;
    if (!game.isOpen || game.hasPlayed || game.myDone) return;
    if (_clockStarted.contains(game.id)) return;

    // Not while they are on the leaderboard. _tabChanged() calls this
    // again the moment they come back to the car.
    if (_tabs.index != 0) return;

    // Claimed BEFORE the await. Two loads landing together would
    // otherwise both get past the check and post twice.
    _clockStarted.add(game.id);
    _startingClock = true;

    final started = await GuessAPI.reveal(game.id);

    if (!mounted) return;

    setState(() {
      _startingClock = false;

      if (started != null) _today = started;
    });

    if (started == null || !started.onTheClock) return;

    _startCountdown(started);
  }

  /// Run the bar down from whatever the SERVER says is left.
  ///
  /// Capped at the game's own allowance, so a stale or generous
  /// time_left_ms cannot draw a clock longer than the one an answer
  /// is actually checked against.
  void _startCountdown(GuessGame game) {
    _tick?.cancel();

    final allowed = game.seconds * 1000;
    final left = game.timeLeftMs ?? allowed;

    _deadline = DateTime.now().add(
      Duration(milliseconds: left > allowed ? allowed : left),
    );

    _tick = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!mounted) return;

      setState(() {});

      if (_timeLeft > Duration.zero) return;

      _tick?.cancel();
      _tick = null;

      // Ask the server what happened rather than deciding here. It is
      // the one that rules on a timeout, and its answer carries
      // timed_out, which is what the card needs in order to say "you
      // ran out" instead of just going quiet.
      _refreshToday();
    });
  }

  /// Re-read today's game, leaving the rest of the screen alone.
  Future<void> _refreshToday() async {
    final fresh = await GuessAPI.today(date: _viewingDate);

    if (!mounted || fresh == null) return;

    setState(() => _today = fresh);
  }

  Future<void> _loadBoard() async {
    final board = await GuessAPI.leaderboard(scope: _scope);
    if (!mounted) return;

    setState(() {
      _board = board.entries;
      _myCorrect = board.correct;
      _myRank = board.rank;
      _streak = board.streak;
    });
  }

  Future<void> _guess(int choice) async {
    final game = _today;
    if (game == null || _sending || game.hasPlayed || !game.isOpen) return;

    // The server would refuse this with a 409 anyway. Stopping it here
    // means the refusal is a sentence rather than a tap that appears
    // to work and then undoes itself.
    if (_outOfTime) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Out of time on this one. A new car tomorrow.'),
          behavior: SnackBarBehavior.floating,
        ),
      );

      return;
    }

    setState(() => _sending = true);

    final played = await GuessAPI.play(gameId: game.id, choice: choice);
    if (!mounted) return;

    final updated = played.game;

    setState(() {
      _sending = false;
      if (updated != null) {
        _today = updated;
        _streak = played.streak;
      }
    });

    if (updated == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not save that guess. Please try again.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    // No reward here, win or lose. The answer is not known until 7pm —
    // showing anything celebratory now would either be a lie or a tell.
    //
    // The streak is the exception, and the only honest thing a guess
    // can be congratulated for immediately: it counts turning up, which
    // is not a secret being kept until the reveal.
    final run = played.streak.current;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          run >= 2
              ? 'Locked in - day $run of your streak. The answer is '
                    'revealed${_at(played.game?.closesLabel)}.'
              : 'Locked in. The answer is '
                    'revealed${_at(played.game?.closesLabel)}.',
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  /// Spend points to cut the four options down to two.
  ///
  /// The two struck options come back from the server with the
  /// refreshed game, so the screen never has to work out which are
  /// wrong - it is not told the answer and could not.
  ///
  /// Nothing is reset on a refusal. The server says why in a sentence
  /// written for the player, and that sentence is shown as it arrived
  /// rather than being guessed at from a status code.
  Future<void> _buyHint(ThemeProvider theme, GuessGame game) async {
    if (_buying || _sending) return;

    final allowance = game.boosts.hint;
    if (allowance == null || !allowance.available) return;

    // Captured before the dialog, not read back after it. Reaching
    // through the context after an await is the pattern that crashes
    // when the screen has gone, and the provider itself outlives the
    // widget.
    final points = context.read<PointsProvider>();

    final yes = await confirmBoost(
      context,
      theme: theme,
      title: 'Use a hint?',
      body:
          'Two wrong options are crossed out, leaving two to pick from. '
          'It costs ${allowance.cost} points, and you get '
          '${allowance.perWeek} a week. The win is still worth '
          '${game.points}.',
      confirmLabel: 'Use ${allowance.cost} points',
      balance: points.loaded ? points.current : null,
    );

    if (!yes || !mounted) return;

    setState(() => _buying = true);

    final bought = await GuessAPI.buyHint(date: _viewingDate);
    if (!mounted) return;

    setState(() {
      _buying = false;
      if (bought.game != null) _today = bought.game;
    });

    if (!bought.result.ok) {
      _boostRefused(bought.result, 'Could not use a hint just now.');
      return;
    }

    // Only when points actually left the wallet. A repeat of a request
    // that had already succeeded charges nothing, and refreshing then
    // would re-read a balance that has not moved.
    if (bought.result.charged) {
      points.refresh();
    }
  }

  /// Spend points to buy back the day that broke the streak.
  ///
  /// The server picks the day - only yesterday is ever for sale - and
  /// rebuilds the streak afterwards rather than adding one to it,
  /// because the streak is derived from the games played and the
  /// rebuild is the only thing that decides what it is.
  Future<void> _repairStreak(ThemeProvider theme) async {
    if (_buying) return;

    final allowance = _streak.repair;
    final day = _streak.repairDate;

    if (allowance == null || day == null || !allowance.available) return;

    final points = context.read<PointsProvider>();

    final yes = await confirmBoost(
      context,
      theme: theme,
      title: 'Buy back ${_prettyDate(day)}?',
      body:
          'Your streak carries on as if you had played that day. It '
          'costs ${allowance.cost} points, and you get '
          '${allowance.perWeek} a week.',
      confirmLabel: 'Spend ${allowance.cost} points',
      balance: points.loaded ? points.current : null,
    );

    if (!yes || !mounted) return;

    setState(() => _buying = true);

    final bought = await GuessAPI.repairStreak();
    if (!mounted) return;

    setState(() {
      _buying = false;
      if (bought.result.ok) _streak = bought.streak;
    });

    if (!bought.result.ok) {
      _boostRefused(bought.result, 'Could not buy that day back.');
      return;
    }

    if (bought.result.charged) {
      points.refresh();
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          bought.streak.current >= 2
              ? 'Bought back - day ${bought.streak.current} of your streak.'
              : 'Bought back. Play today to keep it going.',
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  /// Say what the server said.
  ///
  /// [fallback] is only for a request that never got an answer - a
  /// dropped connection has no server wording to show, and inventing
  /// "you have no points" for it would be a lie.
  void _boostRefused(BoostPurchase result, String fallback) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(result.message ?? fallback),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    return Scaffold(
      backgroundColor: theme.backgroundColor,
      appBar: AppBar(
        backgroundColor: theme.backgroundColor,
        elevation: 0,
        title: const Text('Guess the car'),
        centerTitle: true,
        actions: [
          IconButton(
            icon: const Icon(Icons.ios_share_rounded),
            tooltip: 'Share',
            onPressed: _share,
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: _loading
          ? _skeleton(theme)
          : Column(
              children: [
                _switcher(theme),
                Expanded(
                  child: TabBarView(
                    controller: _tabs,
                    children: [_playTab(theme), _boardTab(theme)],
                  ),
                ),
              ],
            ),
    );
  }

  /// Grey blocks in the shape of what is coming.
  ///
  /// A spinner says "wait" and nothing else. Blocks the size of the
  /// real card say what is being waited for, and — because they occupy
  /// the same space — the page does not jump when the data lands.
  ///
  /// Deliberately not animated. A shimmer on a load that usually takes
  /// 300ms draws more attention than the wait deserves, and the shapes
  /// are doing the work.
  Widget _skeleton(ThemeProvider theme) {
    Widget block(double height, {double? width, double radius = 12}) =>
        Container(
          height: height,
          width: width,
          decoration: BoxDecoration(
            color: const Color(0xFFEDEDED),
            borderRadius: BorderRadius.circular(radius),
          ),
        );

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
      physics: const NeverScrollableScrollPhysics(),
      children: [
        // The two pills.
        Row(
          children: [
            Expanded(child: block(48, radius: 999)),
            const SizedBox(width: 10),
            Expanded(child: block(48, radius: 999)),
          ],
        ),
        const SizedBox(height: 14),

        // The game card: photo, prompt, four options, footer. Dark,
        // because the real one is — a white skeleton followed by a
        // black card is a flash, not a transition.
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: _ink,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            children: [
              Row(children: [_dark(70, 16), const Spacer(), _dark(84, 16)]),
              const SizedBox(height: 12),
              AspectRatio(
                aspectRatio: 4 / 3,
                child: _dark(double.infinity, double.infinity, radius: 12),
              ),
              const SizedBox(height: 18),
              _dark(120, 16),
              const SizedBox(height: 14),
              for (var row = 0; row < 2; row++) ...[
                if (row > 0) const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(child: _dark(double.infinity, 62)),
                    const SizedBox(width: 10),
                    Expanded(child: _dark(double.infinity, 62)),
                  ],
                ),
              ],
            ],
          ),
        ),

        const SizedBox(height: 28),
        block(24, width: 180),
        const SizedBox(height: 16),

        for (var i = 0; i < 3; i++) ...[
          if (i > 0) const SizedBox(height: 18),
          Row(
            children: [
              block(48, width: 64, radius: 8),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    block(12, width: 60, radius: 6),
                    const SizedBox(height: 6),
                    block(14, width: 140, radius: 6),
                  ],
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  /// A block for use INSIDE the dark card, where #EDEDED would glare.
  Widget _dark(double width, double height, {double radius = 8}) => Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: _panel,
      borderRadius: BorderRadius.circular(radius),
    ),
  );

  /// Play / Leaderboard, as two pills.
  ///
  /// Not a TabBar: these are two whole views rather than slices of one
  /// list, and a pill pair says "choose a mode" where an underline says
  /// "filter what is below".
  Widget _switcher(ThemeProvider theme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
      child: AnimatedBuilder(
        animation: _tabs,
        builder: (context, _) => Row(
          children: [
            for (var i = 0; i < 2; i++) ...[
              if (i > 0) const SizedBox(width: 10),
              Expanded(
                child: GestureDetector(
                  onTap: () => setState(() => _tabs.index = i),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    height: 48,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: _tabs.index == i ? _ink : Colors.transparent,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: _tabs.index == i ? _ink : theme.dividerColor,
                        width: 1.4,
                      ),
                    ),
                    child: Text(
                      i == 0 ? 'Play' : 'Leaderboard',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: _tabs.index == i
                            ? Colors.white
                            : theme.textColor,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Where a shared game points.
  ///
  /// The SEO site, not the app: a share lands on people who have never
  /// installed it, and a drivelife:// link does nothing for them. The
  /// page carries the app-link meta tags, so anybody who DOES have the
  /// app gets offered it on arrival.
  ///
  /// Dated, so the link keeps meaning the game it was sent about. The
  /// bare /guess is always today — right this evening, wrong next week,
  /// when it would show a stranger a car nobody was talking about.
  static String _shareUrl(GuessGame? game) {
    final path = game == null ? '/guess' : '/guess/${game.date}';

    return 'https://app.mydrivelife.com$path?ref=share';
  }

  /// Share today's game.
  ///
  /// Never the answer, closed or not. The line itself goes into a group
  /// chat, where it is read by people who have not played yet; the page
  /// behind the link does the revealing, to somebody who chose to
  /// follow it.
  Future<void> _share() async {
    final game = _today;
    final box = context.findRenderObject() as RenderBox?;

    final text = game == null
        ? 'Guess the car on DriveLife.'
        : game.isClosed
        ? 'The results are in for today\'s Guess the car on DriveLife. '
              'Think you would have got it?'
        : "Today's Guess the car is up on DriveLife."
              '${game.closesLabel.isEmpty ? '' : ' You have until '
                        '${game.closesLabel}.'}';

    await SharePlus.instance.share(
      ShareParams(
        // The link, not just a sentence. Shared without one there was
        // nothing to tap: the message named a game and then left the
        // reader to go and find it.
        text: '$text\n\n${_shareUrl(game)}',
        subject: 'Guess the car',
        // iPad anchors the sheet to this. Without it the share pops
        // from the corner of the screen or throws outright.
        sharePositionOrigin: box == null
            ? null
            : box.localToGlobal(Offset.zero) & box.size,
      ),
    );
  }

  // ── Play ───────────────────────────────────────────────────────────

  Widget _playTab(ThemeProvider theme) {
    return RefreshIndicator(
      onRefresh: _load,
      color: theme.primaryColor,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
        children: [
          if (_viewingDate != null) _pastDayBar(theme),
          // Only above TODAY's game. On a past day it would be a
          // statement about now, sitting over a card about then.
          if (_viewingDate == null && _streak.worthShowing) ...[
            _streakBanner(theme),
            const SizedBox(height: 12),
          ],
          if (_today == null) _noGame(theme) else _gameCard(theme, _today!),
          if (_history.isNotEmpty) ...[
            const SizedBox(height: 28),
            DlHeading(
              _historyDays <= 7 ? 'Previous 7 days' : 'Previous games',
              fontSize: 22,
              color: theme.textColor,
            ),
            const SizedBox(height: 8),
            for (final game in _history) _historyRow(theme, game),

            // ── DELIBERATELY PLAIN ──────────────────────────────────
            //
            // A text button and nothing else: no card, no chevron, no
            // count. Everything above this is the game, and a list of
            // old ones should be findable without competing with it.
            //
            // Hidden once the server has nothing more to give, rather
            // than left to tap and do nothing.
            if (_historyDays < _historyMax &&
                _history.length >= _historyDays) ...[
              const SizedBox(height: 4),
              Center(
                child: TextButton(
                  onPressed: _loading ? null : _moreHistory,
                  child: Text(
                    'Show earlier games',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: theme.subtextColor,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  /// "Day 12 streak", and what is riding on it.
  ///
  /// ── THREE STATES, THREE DIFFERENT THINGS TO SAY ─────────────────
  ///
  /// A run that is still going and unplayed today is the only one with
  /// anything at stake, and it is the one the 07:00 notification is
  /// written for — so arriving here from that notification has to show
  /// the same thing the notification said.
  ///
  /// A run already played today is just a number to be pleased with. A
  /// broken one is not mentioned at all, except as a best to beat —
  /// there is nothing to be gained by opening the app to be told you
  /// lost something.
  Widget _streakBanner(ThemeProvider theme) {
    const gold = Color(0xFFAE9159);

    final run = _streak.current;
    final atRisk = _streak.atRisk;

    final String headline;
    final String note;

    if (run >= 2 && atRisk) {
      headline = 'Day $run streak';
      note = 'Play today to keep it going.';
    } else if (run >= 2) {
      headline = 'Day $run streak';
      note = _streak.best > run
          ? 'Your best is ${_streak.best}.'
          : 'Your best yet — keep going.';
    } else {
      // Nothing current. The best is the only thing worth a line, and
      // it reads as a target rather than a loss.
      headline = 'Best streak: ${_streak.best}';
      note = 'Play today to start a new one.';
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        // Marked out when something is riding on it, quiet otherwise.
        color: atRisk ? const Color(0xFFFBF6EC) : theme.cardColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: atRisk ? gold : theme.dividerColor,
          width: atRisk ? 1.4 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: run >= 2 ? gold : theme.dividerColor,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.local_fire_department_rounded,
                  size: 21,
                  color: run >= 2 ? Colors.white : theme.subtextColor,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      headline,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: theme.textColor,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      note,
                      style: TextStyle(
                        fontSize: 13.5,
                        color: theme.subtextColor,
                      ),
                    ),
                  ],
                ),
              ),
              if (_streak.playedToday)
                const Icon(Icons.check_circle_rounded, color: gold, size: 22),
            ],
          ),

          // Only when the server has a day for sale. It sells
          // yesterday and nothing older, and it refuses once a streak
          // has been broken long enough to be gone - so there is no
          // version of this that offers to resurrect a run from
          // last month.
          if (_streak.canRepair) ...[
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.only(left: 50),
              child: BoostButton(
                theme: theme,
                icon: Icons.restore_rounded,
                label: 'Buy back ${_prettyDate(_streak.repairDate!)}',
                allowance: _streak.repair!,
                busy: _buying,
                onPressed: () => _repairStreak(theme),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// "Viewing 28 Oct — Today", above a game that is not today's.
  ///
  /// Without it a closed game with its answer showing is hard to tell
  /// from today's having already finished, and there is no way back to
  /// the live one short of leaving the screen.
  Widget _pastDayBar(ThemeProvider theme) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Icon(Icons.history, size: 17, color: theme.primaryColor),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              'Viewing ${_prettyDate(_viewingDate!)}',
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
                color: theme.textColor,
              ),
            ),
          ),
          TextButton(
            onPressed: _backToToday,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(
              "Today's game",
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w800,
                color: theme.primaryColor,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _noGame(ThemeProvider theme) {
    return Container(
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        color: _ink,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        children: [
          const Icon(
            Icons.directions_car_outlined,
            size: 38,
            color: Colors.white24,
          ),
          const SizedBox(height: 12),
          DlHeading(
            _viewingDate == null ? 'No game today' : 'No game that day',
            fontSize: 22,
            color: Colors.white,
          ),
          const SizedBox(height: 6),
          Text(
            _viewingDate == null
                ? 'Check back tomorrow morning.'
                : 'Nothing was set for that date.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14.5, color: Colors.grey.shade500),
          ),
        ],
      ),
    );
  }

  Widget _gameCard(ThemeProvider theme, GuessGame game) {
    return Container(
      decoration: BoxDecoration(
        color: _ink,
        borderRadius: BorderRadius.circular(18),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _prettyDate(game.date),
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                ),
                Text(
                  game.isClosed ? 'Closed' : 'Closes${_at(game.closesLabel)}',
                  style: TextStyle(fontSize: 14.5, color: Colors.grey.shade500),
                ),
              ],
            ),
          ),

          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: AspectRatio(
                aspectRatio: 4 / 3,
                child: _puzzleOrReveal(theme, game),
              ),
            ),
          ),

          const SizedBox(height: 18),

          // Nothing to prompt for before it opens. "Pick one below" is
          // a lie when there is nothing below to pick, and the panel
          // that replaces the options says the whole of it on its own.
          if (!game.notYetOpen) ...[
            Center(child: _prompt(theme, game)),

            // Under the verdict, not beside it. "Not this time" is the
            // headline and this is the consolation, and a reader who
            // only takes in one line should take in that one.
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Center(child: _crowdNote(theme, game)),
            ),

            // Above the hint, which is above the options. The clock
            // is the thing that makes the hint worth buying, so it
            // has to be read first.
            _clockBar(theme, game),

            // Above the options, not below them: it changes what the
            // options look like, and an offer to change something
            // placed after it reads as an afterthought.
            _hintRow(theme, game),

            const SizedBox(height: 14),
          ],

          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: game.notYetOpen
                ? _beforeOpening(theme, game)
                : Column(
                    children: [
                      for (var row = 0; row < 2; row++) ...[
                        if (row > 0) const SizedBox(height: 10),
                        // IntrinsicHeight is what makes the stretch legal.
                        //
                        // CrossAxisAlignment.stretch tells a Row to force its
                        // children to the full cross-axis extent. Inside a
                        // Column in a ListView that extent is UNBOUNDED, so
                        // the Row handed its children a tight infinite
                        // height and BoxConstraints.debugAssertIsValid threw
                        // before anything painted.
                        //
                        // IntrinsicHeight measures the taller of the two
                        // options first and gives the Row that height, so
                        // stretch has something finite to stretch to. The
                        // alternative — dropping stretch — lets a two-line
                        // option like "Mercedes SLR McLaren" sit taller than
                        // the one beside it, which is the ragged pair the
                        // mock does not have.
                        IntrinsicHeight(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (var col = 0; col < 2; col++) ...[
                                if (col > 0) const SizedBox(width: 10),
                                Expanded(
                                  child: _option(theme, game, row * 2 + col),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
          ),

          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.fromLTRB(18, 13, 18, 14),
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: Color(0xFF2A2A2E))),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    !game.isClosed
                        ? 'Answer revealed${_at(game.closesLabel)}'
                        : _revealed.contains(game.id)
                        ? 'Answer: ${game.answer ?? '—'}'
                        : 'Tap reveal to see the answer',
                    style: TextStyle(fontSize: 14, color: Colors.grey.shade500),
                  ),
                ),
                Text(
                  '+${game.points} pts',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    color: theme.primaryColor,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Show the answer, and pay off the suspense if they earned it.
  ///
  /// The reward fires HERE rather than when the guess was made,
  /// because at that point nobody — including the server — was willing
  /// to say whether it was right. This is the moment the person finds
  /// out, so it is the moment the points are worth celebrating.
  ///
  /// The points were already awarded server-side when the game
  /// settled; this is the telling, not the giving. PointsReward
  /// ignores a zero, so a wrong answer simply shows nothing.
  Future<void> _reveal(GuessGame game) async {
    setState(() => _revealed.add(game.id));

    if (game.myCorrect != true) return;

    // Let the reveal land first. Firing both in the same frame means
    // the overlay covers the photograph the person just asked to see.
    await Future<void>.delayed(const Duration(milliseconds: 650));
    if (!mounted) return;

    await PointsReward.show(
      context,
      points: game.points,
      reason: 'For guessing the car on ${_prettyDate(game.date)}',
    );
  }

  /// The puzzle photo, a Reveal button, or the car itself.
  ///
  /// Three states in one slot, which is what makes the reveal feel
  /// like something happening rather than a second picture appearing
  /// further down the page.
  Widget _puzzleOrReveal(ThemeProvider theme, GuessGame game) {
    if (!game.isClosed) return _photo(game.image);

    if (_revealed.contains(game.id)) {
      // Falls back to the puzzle shot when no reveal photo was
      // scheduled — a game can run with one image, and an empty frame
      // after tapping Reveal reads as broken.
      final url = game.revealImage.trim().isNotEmpty
          ? game.revealImage
          : game.image;

      return _photo(url);
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        // The puzzle shot stays underneath, blurred. A flat grey panel
        // would lose the sense that there is a specific photograph
        // about to be shown.
        ImageFiltered(
          imageFilter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: _photo(game.image),
        ),
        const ColoredBox(color: Colors.black38),
        Center(
          child: Material(
            color: theme.primaryColor,
            borderRadius: BorderRadius.circular(999),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => _reveal(game),
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 26, vertical: 14),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.visibility_outlined,
                      size: 19,
                      color: Colors.white,
                    ),
                    SizedBox(width: 9),
                    Text(
                      'Reveal the answer',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// The thirty-second clock.
  ///
  /// Drawn only while this player is genuinely on one. A game with no
  /// clock -- an older server, a finished go, a past day being read
  /// back -- shows nothing at all, rather than a bar sitting full or
  /// empty. Either of those would be a statement about time that
  /// nothing is keeping.
  Widget _clockBar(ThemeProvider theme, GuessGame game) {
    if (game.hasPlayed || game.isClosed) return const SizedBox.shrink();
    if (_deadline == null || !game.onTheClock) {
      return const SizedBox.shrink();
    }

    final left = _timeLeft;
    final total = game.seconds * 1000;

    final fraction = total <= 0
        ? 0.0
        : (left.inMilliseconds / total).clamp(0.0, 1.0);

    // Rounded UP, so the last fraction of a second reads "1s" rather
    // than "0s". A clock showing zero while an answer would still be
    // accepted is the one thing this number must never do.
    final secondsLeft = (left.inMilliseconds / 1000).ceil();

    final urgent = secondsLeft <= 5;
    final accent = urgent ? const Color(0xFFE53935) : theme.primaryColor;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.timer_outlined,
                size: 15,
                color: urgent ? accent : Colors.grey.shade500,
              ),
              const SizedBox(width: 6),
              Text(
                left <= Duration.zero ? 'Out of time' : '${secondsLeft}s left',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: urgent ? accent : Colors.grey.shade400,
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: fraction,
              minHeight: 4,
              backgroundColor: const Color(0xFF2A2A2E),
              valueColor: AlwaysStoppedAnimation<Color>(accent),
            ),
          ),
        ],
      ),
    );
  }

  Widget _prompt(ThemeProvider theme, GuessGame game) {
    final shown = _revealed.contains(game.id);

    // Ran out without answering. Checked before the switch below,
    // which would otherwise print "Pick one below" to somebody who
    // can no longer pick anything.
    final ranOut = !game.isClosed && game.timedOut;

    // "You got it right" IS the result, so it waits for the reveal too.
    final text = ranOut
        ? (game.closesLabel.isEmpty
              ? 'Out of time - the answer comes later'
              : 'Out of time - answer at ${game.closesLabel}')
        : switch ((game.isClosed, game.hasPlayed)) {
      (true, true) =>
        shown
            ? (game.myCorrect == true ? 'You got it right' : 'Not this time')
            : 'The results are in',
      (true, false) => 'You did not play today',
      (false, true) =>
        game.closesLabel.isEmpty
            ? 'Locked in - back later'
            : 'Locked in - back at ${game.closesLabel}',
      (false, false) => 'Pick one below',
          };

    final colour = shown && game.hasPlayed
        ? (game.myCorrect == true
              ? const Color(0xFF4CAF50)
              : Colors.grey.shade500)
        : theme.primaryColor;

    return Text(
      text,
      style: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w800,
        color: colour,
      ),
    );
  }

  /// What stands where the four options go, before the game opens.
  ///
  /// ── WHY NOT JUST GREY THE OPTIONS OUT ──────────────────────────
  ///
  /// Because they were already dead and did not look it. A tap did
  /// nothing between midnight and the opening hour, which reads as the
  /// app being broken rather than as the game not having started -
  /// there is no way to tell those apart from a button that ignores
  /// you.
  ///
  /// Hiding the answers has a second use: they are a day's puzzle, and
  /// there is no reason to let somebody read the four candidates for
  /// eight hours before they are allowed to choose.
  ///
  /// ── AND WHY THE HOUR IS NOT WRITTEN HERE ───────────────────────
  ///
  /// It comes off the game's own row - see GuessGame.opensAt. The hours
  /// moved from 7 to 8 once already, and every sentence that had the
  /// old one spelled out had to be found by hand. A game scheduled for
  /// some other hour says that hour.
  Widget _beforeOpening(ThemeProvider theme, GuessGame game) {
    final opens = game.opensLabel;

    return Container(
      width: double.infinity,
      // Roughly the two rows of options it stands in for, so the card
      // does not change height when the game opens.
      constraints: const BoxConstraints(minHeight: 134),
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 22),
      decoration: BoxDecoration(
        color: _panel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF3A3A3E)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.schedule_rounded, size: 26, color: theme.primaryColor),
          const SizedBox(height: 10),
          Text(
            opens.isEmpty
                ? 'Come back later to play'
                : 'Come back at $opens to play',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }

  /// "Use a hint - 25 pts", or what became of the one already used.
  ///
  /// ── WHY IT DISAPPEARS RATHER THAN GREYS OUT ─────────────────────
  ///
  /// Everywhere except an open, unplayed game there is nothing to buy:
  /// after a guess is locked in a hint changes nothing, and on a closed
  /// game it would be selling help with a question already answered.
  /// A disabled button in those places invites a tap and explains
  /// nothing.
  ///
  /// Within an open game it does the opposite and stays put when the
  /// week's allowance is spent, because "used this week" is the answer
  /// to why there is no hint today.
  Widget _hintRow(ThemeProvider theme, GuessGame game) {
    final boosts = game.boosts;
    final allowance = boosts.hint;

    if (!game.isOpen || game.hasPlayed || allowance == null) {
      return const SizedBox.shrink();
    }

    if (boosts.hintUsed) {
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Center(
          child: Text(
            'Hint used - two options crossed out.',
            style: TextStyle(fontSize: 13, color: Colors.grey.shade500),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Center(
        child: BoostButton(
          theme: theme,
          onDark: true,
          icon: Icons.lightbulb_outline_rounded,
          label: 'Use a hint',
          allowance: allowance,
          busy: _buying,
          onPressed: _sending ? null : () => _buyHint(theme, game),
        ),
      ),
    );
  }

  /// One of the four.
  ///
  /// After close it colours itself: green for the right answer, red for
  /// a wrong one the user picked. Before close nothing is coloured —
  /// the only state is "chosen", because any other colour would be
  /// telling them something the server has deliberately withheld.
  Widget _option(ThemeProvider theme, GuessGame game, int index) {
    if (index >= game.options.length) return const SizedBox.shrink();

    // Gated on the REVEAL, not merely on the game being closed.
    //
    // Colouring the right answer green the moment the clock passes 7pm
    // gives it away before the person has tapped Reveal, which is the
    // one piece of theatre this screen has.
    final shown = _revealed.contains(game.id);

    final chosen = game.myChoice == index;
    final isAnswer = shown && game.answerIndex == index;
    final wrongPick = shown && chosen && !isAnswer;

    // Crossed out by a paid hint. Known to be wrong, so it is drawn
    // as spent and cannot be tapped: the whole point of paying was to
    // stop it being a possibility, and letting a thumb land on one
    // anyway would be selling a safety net with a hole in it.
    //
    // Kept visible rather than removed. Two options vanishing would
    // reflow the grid under a thumb already on its way down, and the
    // pair that was eliminated is worth seeing.
    final struck = !shown && game.boosts.struck(index);

    final border = isAnswer
        ? const Color(0xFF4CAF50)
        : wrongPick
        ? const Color(0xFFE53935)
        : chosen
        ? theme.primaryColor
        : const Color(0xFF3A3A3E);

    return Material(
      color: _panel,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap:
            game.isOpen &&
                !game.hasPlayed &&
                !_sending &&
                !struck &&
                !_outOfTime
            ? () => _guess(index)
            : null,
        child: Container(
          constraints: const BoxConstraints(minHeight: 62),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            border: Border.all(
              color: struck ? const Color(0xFF2C2C30) : border,
              width: chosen || isAnswer ? 2 : 1,
            ),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                game.options[index],
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                  color: struck ? Colors.white30 : Colors.white,
                  decoration: struck ? TextDecoration.lineThrough : null,
                  decorationColor: Colors.white30,
                  // Said twice on purpose - struck through AND faded.
                  // A line through text on a dark panel is easy to
                  // miss at a glance, and this is the one state where
                  // misreading it costs points.
                ),
              ),

              // Gated on the reveal for the same reason the colours
              // are: a bar three quarters full against one option is
              // the answer, drawn.
              if (shown && game.crowd.hasCrowd) ...[
                const SizedBox(height: 8),
                _shareBar(theme, game, index, border),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// How many people picked this one, as a bar and a number.
  ///
  /// ── WHY IT IS COLOURED LIKE THE BORDER ──────────────────────────
  ///
  /// Because it is the same fact. The border already says what this
  /// option is — the answer, your wrong pick, or neither — and giving
  /// the bar a colour of its own would make the tile argue with
  /// itself.
  Widget _shareBar(
    ThemeProvider theme,
    GuessGame game,
    int index,
    Color colour,
  ) {
    final share = game.crowd.shareOf(index);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // The track is always full width, so the bars can be read
        // against each other rather than each one on its own.
        ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: SizedBox(
            height: 5,
            child: Stack(
              children: [
                Positioned.fill(
                  child: ColoredBox(color: Colors.white.withValues(alpha: 0.1)),
                ),
                FractionallySizedBox(
                  // Nothing is drawn at zero, rather than a sliver that
                  // looks like somebody.
                  widthFactor: share.clamp(0.0, 1.0),
                  child: ColoredBox(color: colour),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          game.crowd.percentOf(index),
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: Colors.white.withValues(alpha: 0.65),
          ),
        ),
      ],
    );
  }

  /// "You were not alone - 54% said the same."
  ///
  /// The point of the breakdown. Right or wrong says nothing about the
  /// person who answered; being one of the four who spotted it, or
  /// wrong alongside two thirds of the app, is the part worth reading.
  ///
  /// Left out entirely when there is nothing to say — see
  /// GuessCrowd.noteFor.
  Widget _crowdNote(ThemeProvider theme, GuessGame game) {
    if (!_revealed.contains(game.id)) return const SizedBox.shrink();

    final note = game.crowd.noteFor(
      myChoice: game.myChoice,
      correct: game.myCorrect,
    );

    if (note == null) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(
        note,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: Colors.white.withValues(alpha: 0.6),
        ),
      ),
    );
  }

  Widget _historyRow(ThemeProvider theme, GuessGame game) {
    final played = game.hasPlayed;
    final right = game.myCorrect == true;

    // How hard the car turned out to be. Appended to the line about
    // guessing rather than given one of its own: a fourth line makes
    // every row taller, and this is a footnote on a list that is
    // already under the thing people came for.
    final solved = game.crowd.solvedLabel(game.answerIndex);

    return InkWell(
      // Opens that day's game, in the same screen, with the past-day
      // bar above it. There is no second screen for this: the card
      // already knows how to draw a closed game, and the only thing
      // a history row was missing was a way to ask it to.
      onTap: () => _viewDate(game.date),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: _photo(game.image, width: 64, height: 48),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _prettyDate(game.date),
                    style: TextStyle(fontSize: 13, color: theme.subtextColor),
                  ),
                  Text(
                    game.answer ?? '—',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                      color: theme.textColor,
                    ),
                  ),
                  Text(
                    solved == null
                        ? _guessedLabel(game)
                        : '${_guessedLabel(game)}  ·  $solved',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13.5, color: theme.subtextColor),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  !played ? 'No guess' : (right ? 'Correct' : 'Wrong'),
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    color: right ? theme.primaryColor : theme.subtextColor,
                  ),
                ),
                Text(
                  right ? '+${game.points} pts' : '0 pts',
                  style: TextStyle(fontSize: 13, color: theme.subtextColor),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Asks for the rest of the month.
  ///
  /// One step to the ceiling rather than a page at a time. There are
  /// thirty of these at most, they are small, and a second "show even
  /// more" on a list this short would be a control for its own sake.
  Future<void> _moreHistory() async {
    if (_historyDays >= _historyMax) return;

    setState(() => _historyDays = _historyMax);

    await _load();
  }

  /// Looks at one past day.
  ///
  /// The same reload the screen does on open, with a date in it. The
  /// card draws a closed game already — the reveal, the answer, the
  /// shares on each option — so nothing new is drawn here, and there
  /// is nothing to keep in step with the card above.
  Future<void> _viewDate(String date) async {
    if (date.trim().isEmpty || date == _viewingDate) return;

    setState(() {
      _viewingDate = date;
      _loading = true;
    });

    await _load();
  }

  // ── Leaderboard ────────────────────────────────────────────────────

  Widget _boardTab(ThemeProvider theme) {
    return RefreshIndicator(
      onRefresh: _loadBoard,
      color: theme.primaryColor,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
        children: [
          Row(
            children: [
              Expanded(
                child: DlHeading(
                  'Leaderboard',
                  fontSize: 24,
                  color: theme.textColor,
                ),
              ),
              _scopePicker(theme),
            ],
          ),
          const SizedBox(height: 10),

          // Said whenever today is still running, board or no board.
          // Without it somebody who guessed correctly an hour ago sees
          // a number that has not moved and assumes it is broken.
          if (_resultsPending) _pendingNote(theme),

          if (_board.isEmpty)
            _emptyBoard(theme)
          else
            for (final row in _board) _boardRow(theme, row),

          // Your own line, when you are not already on the board. Being
          // 214th is still information; being absent is not.
          if (_myRank != null && !_board.any((r) => r.isMe)) ...[
            Divider(color: theme.dividerColor),
            _myRow(theme),
          ],
        ],
      ),
    );
  }

  /// Whether today's game is still open.
  ///
  /// The leaderboard deliberately ignores a game until it closes — a
  /// count that ticks up the moment you guess tells you that you were
  /// right, twelve hours early. So while today is running, the
  /// standings are yesterday's and the screen should say so.
  bool get _resultsPending => _today != null && !_today!.isClosed;

  Widget _pendingNote(ThemeProvider theme) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: theme.primaryColor.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(
            Icons.hourglass_empty_rounded,
            size: 17,
            color: theme.primaryColor,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              "Today's results are pending. Standings update when the "
              'answer is revealed${_at(_today?.closesLabel)}.',
              style: TextStyle(
                fontSize: 13.5,
                height: 1.35,
                color: theme.textColor,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// An empty board means two completely different things.
  ///
  /// Before any game has closed it means the results are not in; after
  /// one has, it means nobody got it right. Saying "nobody has guessed
  /// right yet" on the first evening is simply false — everybody who
  /// guessed is waiting, not wrong.
  Widget _emptyBoard(ThemeProvider theme) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 40),
      child: Center(
        child: Column(
          children: [
            Icon(
              _resultsPending
                  ? Icons.hourglass_empty_rounded
                  : Icons.emoji_events_outlined,
              size: 34,
              color: theme.dividerColor,
            ),
            const SizedBox(height: 12),
            Text(
              _resultsPending ? 'Results pending' : 'Nobody on the board yet',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: theme.textColor,
              ),
            ),
            const SizedBox(height: 5),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 36),
              child: Text(
                _resultsPending
                    ? 'The first standings appear once today '
                          'closes${_at(_today?.closesLabel)}.'
                    : 'Nobody has guessed right yet. Be the first.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.4,
                  color: theme.subtextColor,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _scopePicker(ThemeProvider theme) {
    return PopupMenuButton<String>(
      initialValue: _scope,
      onSelected: (scope) {
        if (scope == _scope) return;
        setState(() => _scope = scope);
        _loadBoard();
      },
      itemBuilder: (_) => const [
        PopupMenuItem(value: 'worldwide', child: Text('Worldwide')),
        PopupMenuItem(value: 'country', child: Text('My country')),
      ],
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 9, 10, 9),
        decoration: BoxDecoration(
          color: const Color(0xFFF2F2F2),
          borderRadius: BorderRadius.circular(22),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _scope == 'country' ? 'My country' : 'Worldwide',
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
                color: theme.textColor,
              ),
            ),
            Icon(Icons.keyboard_arrow_down, size: 20, color: theme.textColor),
          ],
        ),
      ),
    );
  }

  Widget _boardRow(ThemeProvider theme, GuessRank entry) {
    return InkWell(
      onTap: () => Navigator.pushNamed(
        context,
        AppRoutes.viewProfile,
        arguments: {'userId': '${entry.userId}', 'username': entry.username},
      ),
      child: Container(
        color: entry.isMe
            ? theme.primaryColor.withValues(alpha: 0.07)
            : Colors.transparent,
        padding: const EdgeInsets.symmetric(vertical: 11),
        child: Row(
          children: [
            SizedBox(
              width: 34,
              child: Text(
                '${entry.rank}',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: entry.rank <= 3
                      ? theme.primaryColor
                      : theme.subtextColor,
                ),
              ),
            ),
            _avatar(entry.avatar, entry.bestName),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    entry.isMe ? 'You' : entry.bestName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: theme.textColor,
                    ),
                  ),
                  if (entry.country.isNotEmpty)
                    Text(
                      entry.country,
                      style: TextStyle(
                        fontSize: 13.5,
                        color: theme.subtextColor,
                      ),
                    ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${entry.correct}',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: theme.textColor,
                  ),
                ),
                Text(
                  'correct',
                  style: TextStyle(fontSize: 13, color: theme.subtextColor),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _myRow(ThemeProvider theme) {
    return Container(
      color: theme.primaryColor.withValues(alpha: 0.07),
      padding: const EdgeInsets.symmetric(vertical: 11),
      child: Row(
        children: [
          SizedBox(
            width: 34,
            child: Text(
              '$_myRank',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: theme.subtextColor,
              ),
            ),
          ),
          Expanded(
            child: Text(
              'You',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: theme.textColor,
              ),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '$_myCorrect',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: theme.textColor,
                ),
              ),
              Text(
                'correct',
                style: TextStyle(fontSize: 13, color: theme.subtextColor),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _avatar(String url, String name) {
    const size = 42.0;

    if (url.isEmpty) {
      return Container(
        width: size,
        height: size,
        decoration: const BoxDecoration(
          color: Color(0xFFE8E8E8),
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: Text(
          name.isEmpty ? '?' : name[0].toUpperCase(),
          style: const TextStyle(
            fontWeight: FontWeight.w700,
            color: Color(0xFF8A8A8A),
          ),
        ),
      );
    }

    return ClipOval(
      child: CachedNetworkImage(
        imageUrl: url,
        width: size,
        height: size,
        fit: BoxFit.cover,
        placeholder: (_, _) => Container(
          width: size,
          height: size,
          color: const Color(0xFFE8E8E8),
        ),
        errorWidget: (_, _, _) => Container(
          width: size,
          height: size,
          color: const Color(0xFFE8E8E8),
        ),
      ),
    );
  }

  /// A photograph, or a grey box when there is no URL.
  ///
  /// CachedNetworkImage does NOT treat an empty string as "no image" —
  /// it tries to fetch it and throws "No host specified in URI", which
  /// takes the whole screen down rather than leaving one grey
  /// rectangle. Every other screen in this app checks first; this one
  /// did not, which is what crashed it.
  Widget _photo(String url, {double? width, double? height}) {
    if (url.trim().isEmpty) {
      return Container(
        width: width,
        height: height,
        color: const Color(0xFFEDEDED),
        child: const Center(
          child: Icon(Icons.directions_car_outlined, color: Colors.white54),
        ),
      );
    }

    return CachedNetworkImage(
      imageUrl: url,
      width: width,
      height: height,
      fit: BoxFit.cover,
      placeholder: (_, _) => Container(
        width: width,
        height: height,
        color: const Color(0xFFEDEDED),
      ),
      errorWidget: (_, _, _) => Container(
        width: width,
        height: height,
        color: const Color(0xFFEDEDED),
        child: const Center(
          child: Icon(Icons.broken_image, color: Colors.white54),
        ),
      ),
    );
  }

  /// "You guessed: Ferrari Enzo", safely.
  ///
  /// my_choice is an index into options, and the two arrive from the
  /// server as separate fields — so nothing guarantees the index is in
  /// range. An old game whose options were edited after somebody played
  /// it is enough to put it out, and an out-of-range index is a
  /// RangeError that kills the build rather than one odd-looking row.
  static String _guessedLabel(GuessGame game) {
    final choice = game.myChoice;

    if (choice == null) return 'You did not play';
    if (choice < 0 || choice >= game.options.length) {
      return 'You guessed';
    }

    return 'You guessed: ${game.options[choice]}';
  }

  /// "30 Oct" from "2026-10-30".
  static String _prettyDate(String iso) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];

    final date = DateTime.tryParse(iso);
    if (date == null) return iso;

    return '${date.day} ${months[date.month - 1]}';
  }
}
