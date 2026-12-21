import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:drivelife/api/trivia_api.dart';
import 'package:drivelife/models/game_boosts.dart';
import 'package:drivelife/providers/points_provider.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/services/trivia_sounds.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:drivelife/widgets/games/boost_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

/// Daily trivia - one question, four options, ten seconds.
///
/// ── THE THREE STATES OF THE CARD ───────────────────────────────────
///
///   not started   "Today's question is ready". No question on screen,
///                 because the app has not been sent it.
///   running       the question, a countdown, four options
///   done          the answer locked in, and what they picked
///
/// The first of those is not a loading state. The server withholds the
/// question until the clock starts - see dl_trivia_game_public() - so
/// there is genuinely nothing to show, and Play is what fetches it.
///
/// ── WHY THE TIMER IS DRAWN HERE AND ENFORCED THERE ─────────────────
///
/// The bar on screen is a picture. What decides is the server, which
/// wrote down the moment it handed the question over and compares that
/// to the moment the answer arrives.
///
/// So this countdown can be wrong - a slow frame, a backgrounded app,
/// a phone whose clock is off - without anybody being cheated either
/// way. It starts from the server's own remaining_ms rather than from
/// the full ten seconds, which is what keeps the two close.
class TriviaScreen extends StatefulWidget {
  /// Which half to open on: 0 play, 1 leaderboard.
  ///
  /// The result notification lands on the leaderboard, because the
  /// result is why it was sent and the question is over by the time it
  /// arrives. Everything else opens the question.
  final int tab;

  const TriviaScreen({super.key, this.tab = 0});

  @override
  State<TriviaScreen> createState() => _TriviaScreenState();
}

class _TriviaScreenState extends State<TriviaScreen>
    with SingleTickerProviderStateMixin {
  static const Color _ink = Color(0xFF0B0B0B);
  static const Color _panel = Color(0xFF1C1C1F);
  static const Color _gold = Color(0xFFAE9159);

  late final TabController _tabs = TabController(
    length: 2,
    vsync: this,
    initialIndex: widget.tab == 1 ? 1 : 0,
  );

  TriviaGame? _today;
  List<TriviaGame> _history = const [];
  List<TriviaRank> _board = const [];

  bool _loading = true;
  bool _sending = false;

  /// A points purchase is in flight.
  ///
  /// Separate from [_sending], which is an answer being saved. Both
  /// read both flags: buying twenty seconds while an answer is in
  /// flight would pay for time on a question already decided.
  bool _buying = false;

  /// How long the last +20s purchase took to come back.
  ///
  /// The button is withdrawn once the clock is inside this, so it is
  /// never offered when the request could not arrive before the
  /// deadline - see [BoostTiming]. Starts on an assumption and is
  /// replaced by a real measurement after the first purchase.
  Duration _boostTrip = BoostTiming.assumed;

  /// Ticks the countdown. One timer for the screen, started when the
  /// question is revealed and stopped the moment it is answered or
  /// runs out - a timer left running on a finished question is a
  /// rebuild every 50ms for nothing.
  Timer? _tick;

  final TriviaSounds _sounds = TriviaSounds.instance;

  /// The last whole second the countdown announced.
  ///
  /// ── WHY AN EDGE AND NOT A MODULO ───────────────────────────────
  ///
  /// The timer fires every 50ms, so "is this a new second" has to be
  /// decided by comparing against the last one announced. Checking
  /// whether the remaining time is near a whole number instead fires
  /// several times per second on some frames and skips a second
  /// entirely on others, which is audible both ways.
  ///
  /// Starts at -1 so the first tick is always a change.
  int _lastSecondPlayed = -1;

  /// Whether the "out of time" sound has gone, so it goes once.
  bool _timeoutPlayed = false;

  /// When the countdown hits zero, from the device's clock.
  ///
  /// Derived from the server's remaining_ms at reveal, so it is the
  /// server's deadline expressed in local time rather than a fresh ten
  /// seconds the app made up.
  DateTime? _deadline;

  @override
  void initState() {
    super.initState();

    // Loaded here rather than at app start: nothing else makes these
    // noises, and the first tick is the one that must not be late.
    // Not awaited - the question takes a round trip to arrive, which
    // is far longer than four small files take to load.
    unawaited(_sounds.prepare());

    _load();
  }

  @override
  void dispose() {
    _tick?.cancel();
    _tabs.dispose();

    // The players hold decoded audio. Left alive they would keep
    // holding it for a screen nobody is looking at.
    unawaited(_sounds.dispose());

    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);

    final results = await Future.wait([
      TriviaAPI.today(),
      TriviaAPI.history(days: 7),
      TriviaAPI.leaderboard(),
    ]);

    if (!mounted) return;

    setState(() {
      _today = results[0] as TriviaGame?;
      _history = results[1] as List<TriviaGame>;
      _board = results[2] as List<TriviaRank>;
      _loading = false;
    });

    // A question already revealed and not yet answered - they left
    // mid-question and came back. The clock did not stop while they
    // were away, so it picks up where the server says it is, which is
    // usually "already over".
    final game = _today;

    if (game != null && game.revealed && !game.answered && game.isOpen) {
      _startCountdown(game, game.remainingMs ?? 0);
    }
  }

  /// Start the bar from [remainingMs], never above the question's own
  /// limit.
  ///
  /// ── WHY IT IS CAPPED HERE AS WELL ──────────────────────────────
  ///
  /// The server used to add its grace period to this, so a ten second
  /// question opened its countdown at twelve. That is fixed on the
  /// server - but a server is a deploy away and this app will meet old
  /// ones, so the screen refuses to show more time than the question
  /// says it allows.
  ///
  /// Capping and not clamping both ends: LESS than the full time is
  /// correct and must pass through, because that is what resuming a
  /// question you walked away from looks like.
  void _startCountdown(TriviaGame game, int remainingMs) {
    _tick?.cancel();

    // Bought seconds count towards the ceiling. Without them in the
    // sum this cap would quietly throw away the twenty seconds just
    // paid for - the server honours them in dl_trivia_remaining_ms(),
    // and a screen that capped them off would show a clock shorter
    // than the one the answer is checked against.
    final allowed = (game.seconds + game.boosts.bonusSeconds) * 1000;

    final capped = remainingMs > allowed ? allowed : remainingMs;

    _deadline = DateTime.now().add(Duration(milliseconds: capped));
    _lastSecondPlayed = -1;
    _timeoutPlayed = false;

    _tick = Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (!mounted) return;

      final left = _remaining;

      setState(() {});

      _announce(left);

      if (left <= Duration.zero) {
        _tick?.cancel();
        _tick = null;
      }
    });
  }

  /// One sound and one buzz per whole second, and one at zero.
  ///
  /// The last three seconds get the urgent pair - a higher tick and a
  /// heavier buzz. Pitch reads faster than volume, which is what that
  /// is for: somebody looking at four options has to be told the time
  /// is nearly up without looking away to find out.
  void _announce(Duration left) {
    if (left <= Duration.zero) {
      if (!_timeoutPlayed) {
        _timeoutPlayed = true;
        unawaited(_sounds.play(TriviaSound.timeout));
      }

      return;
    }

    // Ceiling, matching the number on screen. Flooring would make the
    // sound and the digit disagree by one for most of every second.
    final second = (left.inMilliseconds / 1000).ceil();

    if (second == _lastSecondPlayed) return;

    _lastSecondPlayed = second;

    unawaited(
      _sounds.play(second <= 3 ? TriviaSound.tickUrgent : TriviaSound.tick),
    );
  }

  Duration get _remaining {
    final deadline = _deadline;

    if (deadline == null) return Duration.zero;

    final left = deadline.difference(DateTime.now());

    return left.isNegative ? Duration.zero : left;
  }

  /// Start the clock. The one place that may call reveal.
  Future<void> _play() async {
    final game = _today;

    if (game == null || _sending || game.revealed || !game.isOpen) return;

    setState(() => _sending = true);

    HapticFeedback.mediumImpact();

    final revealed = await TriviaAPI.reveal(game.id);

    if (!mounted) return;

    setState(() {
      _sending = false;

      if (revealed != null) _today = revealed;
    });

    if (revealed == null) {
      _say('Could not start the question. Try again.');

      return;
    }

    if (!revealed.answered) {
      _startCountdown(
        revealed,
        revealed.remainingMs ?? revealed.seconds * 1000,
      );
    }
  }

  Future<void> _answer(int index) async {
    final game = _today;

    if (game == null || _sending || !game.revealed || game.answered) return;

    // Refused locally as well as on the server. The server is what
    // decides, but letting the tap go through after the bar has
    // emptied means a round trip to be told what the screen already
    // knows.
    if (_remaining <= Duration.zero) return;

    setState(() => _sending = true);

    // On the TAP, before the round trip. This one is about the touch
    // registering, and a confirmation that waits for the server lands
    // a second after the finger has left the glass.
    HapticFeedback.selectionClick();

    final result = await TriviaAPI.play(gameId: game.id, choice: index);

    if (!mounted) return;

    _tick?.cancel();
    _tick = null;

    setState(() {
      _sending = false;

      if (result.game != null) _today = result.game;
    });

    if (!result.ok && result.expired) {
      if (!_timeoutPlayed) {
        _timeoutPlayed = true;
        unawaited(_sounds.play(TriviaSound.timeout));
      }

      _say('Out of time. The answer is revealed at 8pm.');

      return;
    }

    if (!result.ok) {
      _say('That did not save. Pull down to refresh.');

      return;
    }

    // The confirmation, once it is actually confirmed. Two notes
    // rising, which is the shape every "that worked" sound has.
    unawaited(_sounds.play(TriviaSound.lock));

    // Reloaded rather than patched: answering changes the history row
    // for today and the number of people who have played.
    unawaited(_refreshQuietly());
  }

  Future<void> _refreshQuietly() async {
    final history = await TriviaAPI.history(days: 7);

    if (!mounted) return;

    setState(() => _history = history);
  }

  void _say(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    return Scaffold(
      backgroundColor: theme.backgroundColor,
      appBar: AppBar(
        backgroundColor: theme.backgroundColor,
        surfaceTintColor: theme.backgroundColor,
        elevation: 0,
        centerTitle: true,
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: theme.textColor),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: DlHeading('Daily trivia', fontSize: 20, color: theme.textColor),
        actions: [
          // ── WHY THIS IS HERE AND NOT IN SETTINGS ─────────────────
          //
          // The sound only exists on this screen, and the moment
          // somebody wants it off is the moment it has just gone off
          // in a quiet room. A toggle two menus away is one they find
          // after the game they wanted to silence.
          //
          // It only silences the SOUND. The buzzes stay - see
          // TriviaSounds.play.
          IconButton(
            tooltip: _sounds.muted ? 'Sound off' : 'Sound on',
            icon: Icon(
              _sounds.muted
                  ? Icons.volume_off_rounded
                  : Icons.volume_up_rounded,
              color: theme.textColor,
            ),
            onPressed: () async {
              await _sounds.setMuted(!_sounds.muted);

              if (mounted) setState(() {});
            },
          ),
          IconButton(
            tooltip: 'Share',
            icon: Icon(Icons.ios_share_rounded, color: theme.textColor),
            onPressed: _share,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: _gold))
          : RefreshIndicator(
              color: _gold,
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
                children: [
                  _tabBar(theme),
                  const SizedBox(height: 16),
                  if (_tabs.index == 0) ...[
                    if (_today == null)
                      _nothingToday(theme)
                    else
                      _card(theme, _today!),
                    const SizedBox(height: 26),
                    _historySection(theme),
                  ] else
                    _leaderboard(theme),
                ],
              ),
            ),
    );
  }

  /// Play / Leaderboard, as a pair of pills.
  ///
  /// Not a TabBar with a TabBarView: the two halves have completely
  /// different heights and a TabBarView forces them to share one, which
  /// means either the board scrolls inside a box or the play card sits
  /// in a tall empty frame.
  Widget _tabBar(ThemeProvider theme) {
    Widget pill(String label, int index) {
      final on = _tabs.index == index;

      return Expanded(
        child: GestureDetector(
          onTap: () => setState(() => _tabs.index = index),
          child: Container(
            height: 48,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: on ? _ink : Colors.transparent,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: on ? _ink : theme.dividerColor,
                width: 1.4,
              ),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
                color: on ? Colors.white : theme.textColor,
              ),
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        pill('Play', 0),
        const SizedBox(width: 10),
        pill('Leaderboard', 1),
      ],
    );
  }

  Widget _nothingToday(ThemeProvider theme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 34),
      decoration: BoxDecoration(
        color: _ink,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        children: [
          const Icon(Icons.question_mark_rounded, color: _gold, size: 30),
          const SizedBox(height: 14),
          const DlHeading(
            'No question today',
            fontSize: 22,
            color: Colors.white,
          ),
          const SizedBox(height: 8),
          Text(
            'Check back tomorrow.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.grey.shade500, fontSize: 14.5),
          ),
        ],
      ),
    );
  }

  // ── The card ───────────────────────────────────────────────────────

  Widget _card(ThemeProvider theme, TriviaGame game) {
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
                  _status(game),
                  style: TextStyle(fontSize: 14.5, color: Colors.grey.shade500),
                ),
              ],
            ),
          ),

          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: game.notYetOpen
                ? _beforeOpening(game)
                : game.revealed
                ? _question(theme, game)
                : _readyToPlay(game),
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
                    _footer(game),
                    style: TextStyle(fontSize: 14, color: Colors.grey.shade500),
                  ),
                ),
                Text(
                  '+${game.points} pts',
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                    color: _gold,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Before 8am. No options, because tapping one would do nothing.
  Widget _beforeOpening(TriviaGame game) {
    final opens = game.opensLabel;

    return _panelBox(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.schedule_rounded, color: _gold, size: 26),
          const SizedBox(height: 12),
          Text(
            opens.isEmpty
                ? 'Come back later to play'
                : 'Come back at $opens to play',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }

  /// Open, and they have not started.
  ///
  /// The question is not on this screen because it is not in the app:
  /// the server sends it when the clock starts. What the copy has to do
  /// is make that obvious, so Play does not feel like a loading button.
  Widget _readyToPlay(TriviaGame game) {
    return Column(
      children: [
        _panelBox(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: const BoxDecoration(
                  color: _gold,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.timer_outlined, color: _ink, size: 27),
              ),
              const SizedBox(height: 16),
              const Text(
                "Today's question is ready",
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Tap play to reveal it. You get ${game.seconds} seconds to '
                'pick one of four answers, and only one go.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14.5,
                  height: 1.4,
                  color: Colors.grey.shade400,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          height: 56,
          child: FilledButton.icon(
            onPressed: _sending ? null : _play,
            style: FilledButton.styleFrom(
              backgroundColor: _gold,
              foregroundColor: _ink,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            icon: _sending
                ? const SizedBox(
                    width: 17,
                    height: 17,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation(_ink),
                    ),
                  )
                : const Icon(Icons.play_arrow_rounded, size: 22),
            label: const Text(
              'Play',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
          ),
        ),
      ],
    );
  }

  /// The question, the clock and the options.
  Widget _question(ThemeProvider theme, TriviaGame game) {
    final answered = game.answered;
    final out = !answered && _remaining <= Duration.zero;

    return Column(
      children: [
        _panelBox(
          align: CrossAxisAlignment.start,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (game.category.trim().isNotEmpty) ...[
                Text(
                  game.category.toUpperCase(),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.2,
                    color: _gold,
                  ),
                ),
                const SizedBox(height: 10),
              ],
              Text(
                game.question,
                style: const TextStyle(
                  fontSize: 22,
                  height: 1.3,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 12),

        if (answered)
          _lockedIn(game)
        else if (out)
          _ranOut()
        else
          _countdown(game),

        // Between the clock and the options, because that is what
        // both purchases are about: one changes the clock, the other
        // changes the options.
        if (!answered && !out) _boostRow(theme, game),

        const SizedBox(height: 12),

        for (var row = 0; row < 2; row++) ...[
          if (row > 0) const SizedBox(height: 10),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var col = 0; col < 2; col++) ...[
                  if (col > 0) const SizedBox(width: 10),
                  Expanded(child: _option(game, row * 2 + col)),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  /// The twenty seconds.
  ///
  /// ── NO HINT HERE, DELIBERATELY ──────────────────────────────────
  ///
  /// The server can sell a trivia 50/50 and the model still reads one,
  /// but it is not offered. Trivia is a ten-second question: two
  /// buttons beside a running clock is one decision too many to put in
  /// front of somebody with ten seconds, and the extra time is the one
  /// that makes the question answerable rather than easier. The hint
  /// stays on Guess the Car, which has all day.
  ///
  /// ── WHY IT IS WITHDRAWN BEFORE THE CLOCK REACHES ZERO ───────────
  ///
  /// Buying is a round trip. Offered right up to the buzzer it would
  /// take the player's last two seconds and then be refused by the
  /// server for arriving late - which is what happened the first time
  /// this shipped. [BoostTiming] withdraws it once the clock is inside
  /// the time a purchase is actually taking on this connection.
  ///
  /// Empty against a server without the boosts module: [GameBoosts.time]
  /// is null there and nothing is drawn.
  Widget _boostRow(ThemeProvider theme, TriviaGame game) {
    final allowance = game.boosts.time;

    if (allowance == null) return const SizedBox.shrink();

    final left = _remaining;
    final live = game.isOpen && !game.answered && left > Duration.zero;
    final inTime = BoostTiming.canLand(left, _boostTrip);

    if (live && !inTime && !_buying) {
      // Said rather than silently greyed. A button that vanished in
      // the last second would read as a glitch, and this is the one
      // moment somebody is looking straight at it.
      return Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Text(
          'Too late for more time.',
          style: TextStyle(fontSize: 13, color: Colors.grey.shade500),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Center(
        child: BoostButton(
          theme: theme,
          onDark: true,
          icon: Icons.more_time_rounded,
          label: '+20 seconds',
          allowance: allowance,
          busy: _buying,
          onPressed: live && inTime && !_sending ? () => _buyTime(game) : null,
        ),
      ),
    );
  }

  /// Spend points for twenty more seconds on this question.
  ///
  /// ── NO CONFIRMATION, AND WHY NOT ────────────────────────────────
  ///
  /// The hint on Guess the Car asks first, because its struck pair
  /// cannot be un-seen and the game is open all day. Neither is true
  /// here. There is nothing to undo - the worst a mis-tap does is give
  /// somebody time they did not want - and a dialog costs the one
  /// thing the purchase exists to buy. Asking "are you sure?" over a
  /// clock with four seconds left is taking the money a different way.
  ///
  /// The price is on the button instead, which is where it has to be
  /// when there is no second screen to put it on.
  ///
  /// The clock is restarted from the server's remaining_ms rather than
  /// by adding twenty to what is on screen. The play row is what the
  /// answer is checked against, and a local clock that ran even
  /// slightly longer would let somebody answer into a window the
  /// server then refuses - having just charged them for it.
  Future<void> _buyTime(TriviaGame game) async {
    final allowance = game.boosts.time;

    if (_buying || _sending || allowance == null || !allowance.available) {
      return;
    }

    final points = context.read<PointsProvider>();

    setState(() => _buying = true);

    // Timed so the button can withdraw itself before the clock gets
    // inside a round trip on the NEXT question - see [BoostTiming].
    // Measured around the request itself rather than from the tap, so
    // a slow frame is not counted as network time.
    final trip = Stopwatch()..start();

    final bought = await TriviaAPI.buyTime(game.id);

    trip.stop();

    if (!mounted) return;

    final updated = bought.game;

    setState(() {
      _buying = false;
      _boostTrip = BoostTiming.settle(trip.elapsed);
      if (updated != null) _today = updated;
    });

    if (!bought.result.ok) {
      _say(bought.result.message ?? 'Could not add time just now.');

      return;
    }

    if (bought.result.charged) {
      points.refresh();
    }

    final left = updated?.remainingMs;

    // Only on a number from the server. Nothing is invented here: a
    // missing remaining_ms leaves the old deadline standing, which is
    // short by twenty seconds but true to what the server will
    // accept. Making one up is how a screen ends up offering time an
    // answer check then refuses.
    if (updated != null && !updated.answered && left != null) {
      // Restarted rather than extended. _startCountdown also resets
      // the tick sounds, so the last three seconds get their urgent
      // pair again on the new window.
      _startCountdown(updated, left);
    }
  }

  Widget _countdown(TriviaGame game) {
    final left = _remaining;

    // Including bought seconds, so the bar stays honest: measured
    // against the base ten it would sit pinned at full for the first
    // twenty seconds and then appear to lurch.
    final total = (game.seconds + game.boosts.bonusSeconds) * 1000;

    final fraction = total <= 0
        ? 0.0
        : (left.inMilliseconds / total).clamp(0.0, 1.0);

    return Row(
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: fraction,
              minHeight: 8,
              backgroundColor: const Color(0xFF2A2A2E),
              // Gold until the last three seconds, red after. The
              // colour is the only warning somebody gets without
              // looking away from the options.
              valueColor: AlwaysStoppedAnimation(
                left.inMilliseconds <= 3000 ? const Color(0xFFE2574C) : _gold,
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        SizedBox(
          width: 42,
          child: Text(
            '${(left.inMilliseconds / 1000).ceil()}s',
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w800,
              color: left.inMilliseconds <= 3000
                  ? const Color(0xFFE2574C)
                  : _gold,
            ),
          ),
        ),
      ],
    );
  }

  Widget _lockedIn(TriviaGame game) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      decoration: BoxDecoration(
        color: _gold.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          const Text(
            'Answer locked in',
            style: TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w800,
              color: _gold,
            ),
          ),
          const Spacer(),
          if (game.elapsedLabel.isNotEmpty)
            Text(
              'in ${game.elapsedLabel}',
              style: TextStyle(fontSize: 14, color: Colors.grey.shade400),
            ),
        ],
      ),
    );
  }

  Widget _ranOut() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      decoration: BoxDecoration(
        color: const Color(0xFFE2574C).withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
      ),
      child: const Text(
        'Out of time',
        style: TextStyle(
          fontSize: 15.5,
          fontWeight: FontWeight.w800,
          color: Color(0xFFE2574C),
        ),
      ),
    );
  }

  /// One of the four.
  ///
  /// After close it colours itself: green for the right answer, red for
  /// a wrong one this player picked. Before close nothing is coloured
  /// beyond "chosen" - any other colour would be telling them something
  /// the server has deliberately withheld.
  Widget _option(TriviaGame game, int index) {
    if (index >= game.options.length) return const SizedBox.shrink();

    final chosen = game.myChoice == index;
    final isAnswer = game.isClosed && game.answerIndex == index;
    final wrongPick = game.isClosed && chosen && !isAnswer;

    // Crossed out by a paid hint, and so untappable: paying was
    // precisely to stop this one being a possibility, and a thumb
    // landing on it anyway would be a safety net with a hole in it.
    //
    // Dropped once the game closes, where the real answer colours
    // take over - by then the eliminated pair is only noise.
    final struck = !game.isClosed && game.boosts.struck(index);

    final border = isAnswer
        ? const Color(0xFF4CAF7D)
        : wrongPick
        ? const Color(0xFFE2574C)
        : chosen
        ? _gold
        : const Color(0xFF3A3A3E);

    final live =
        game.isOpen &&
        game.revealed &&
        !game.answered &&
        !_sending &&
        !struck &&
        _remaining > Duration.zero;

    return Material(
      color: _panel,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: live ? () => _answer(index) : null,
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
          child: Text(
            game.options[index],
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              height: 1.2,
              // Dimmed once the go is over, so the one they picked is
              // what the eye lands on.
              color: struck
                  ? Colors.white30
                  : (game.answered && !chosen && !isAnswer)
                  ? Colors.grey.shade600
                  : Colors.white,
              // Struck through AND faded. A line through text on a
              // dark panel is easy to miss with a clock running, and
              // this is the one state where misreading it costs
              // points twice over.
              decoration: struck ? TextDecoration.lineThrough : null,
              decorationColor: Colors.white30,
            ),
          ),
        ),
      ),
    );
  }

  Widget _panelBox({
    required Widget child,
    CrossAxisAlignment align = CrossAxisAlignment.center,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 22),
      decoration: BoxDecoration(
        color: _panel,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(crossAxisAlignment: align, children: [child]),
    );
  }

  String _status(TriviaGame game) {
    if (game.isClosed) return 'Closed';
    if (game.answered) return 'Played today';

    return 'Closes at ${game.closesLabel}';
  }

  String _footer(TriviaGame game) {
    if (game.isClosed) {
      return game.answer == null || game.answer!.isEmpty
          ? 'The answer is in'
          : 'Answer: ${game.answer}';
    }

    if (game.answered || game.ranOut) {
      return 'Answer revealed at ${game.closesLabel}';
    }

    return '${game.seconds} seconds to answer';
  }

  // ── Previous days ──────────────────────────────────────────────────

  Widget _historySection(ThemeProvider theme) {
    // Today is already the card above it. Listing it twice makes the
    // page look like it has lost its place.
    final rows = _history.where((game) => game.date != _today?.date).toList();

    if (rows.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DlHeading('Previous 7 days', fontSize: 22, color: theme.textColor),
        const SizedBox(height: 6),
        for (final game in rows) _historyRow(theme, game),
      ],
    );
  }

  Widget _historyRow(ThemeProvider theme, TriviaGame game) {
    final missed = !game.answered;
    final correct = game.myCorrect == true;

    final (IconData icon, Color tint) = missed
        ? (Icons.timer_off_outlined, theme.subtextColor)
        : correct
        ? (Icons.check_rounded, _gold)
        : (Icons.close_rounded, theme.subtextColor);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: correct
                  ? _gold.withValues(alpha: 0.15)
                  : theme.dividerColor.withValues(alpha: 0.4),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: tint, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _prettyDate(game.date),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: theme.subtextColor,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  // A question nobody revealed is still secret, even
                  // afterwards - but once it has CLOSED the server
                  // sends it to everybody, so there is nothing left to
                  // protect and the row can say what was asked.
                  game.question.isEmpty ? 'You did not play' : game.question,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    height: 1.25,
                    color: theme.textColor,
                  ),
                ),
                if (game.myChoice != null &&
                    game.myChoice! < game.options.length) ...[
                  const SizedBox(height: 3),
                  Text(
                    'You answered: ${game.options[game.myChoice!]}',
                    style: TextStyle(fontSize: 13.5, color: theme.subtextColor),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                missed ? 'Missed' : (correct ? 'Correct' : 'Wrong'),
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                  color: correct ? _gold : theme.textColor,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                correct ? '+${game.points} pts' : '0 pts',
                style: TextStyle(fontSize: 13, color: theme.subtextColor),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── Leaderboard ────────────────────────────────────────────────────

  Widget _leaderboard(ThemeProvider theme) {
    if (_board.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 40),
        child: Center(
          child: Text(
            'Nobody has played yet. Be the first.',
            style: TextStyle(color: theme.subtextColor, fontSize: 15),
          ),
        ),
      );
    }

    return Column(children: [for (final row in _board) _boardRow(theme, row)]);
  }

  Widget _boardRow(ThemeProvider theme, TriviaRank row) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: row.isMe
            ? _gold.withValues(alpha: 0.12)
            : theme.cardColor.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(12),
        border: row.isMe ? Border.all(color: _gold, width: 1.4) : null,
      ),
      child: Row(
        children: [
          SizedBox(
            width: 30,
            child: Text(
              '${row.place}',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: row.place <= 3 ? _gold : theme.subtextColor,
              ),
            ),
          ),
          ClipOval(
            child: SizedBox(
              width: 36,
              height: 36,
              child: row.image == null
                  ? ColoredBox(
                      color: theme.dividerColor,
                      child: Center(
                        child: Text(
                          row.bestName.characters.first.toUpperCase(),
                          style: TextStyle(
                            color: theme.textColor,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    )
                  : CachedNetworkImage(
                      imageUrl: row.image!,
                      fit: BoxFit.cover,
                      memCacheWidth: 108,
                      errorWidget: (_, __, ___) =>
                          ColoredBox(color: theme.dividerColor),
                    ),
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Text(
              row.bestName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: theme.textColor,
              ),
            ),
          ),
          Text(
            '${row.correct}',
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: _gold,
            ),
          ),
          const SizedBox(width: 4),
          Text(
            '/ ${row.played}',
            style: TextStyle(fontSize: 13, color: theme.subtextColor),
          ),
        ],
      ),
    );
  }

  void _share() {
    final game = _today;

    SharePlus.instance.share(
      ShareParams(
        text: game == null
            ? 'Daily trivia on DriveLife.'
            : 'Daily trivia #${game.number} on DriveLife. '
                  '${game.seconds} seconds, four options, one go.',
      ),
    );
  }

  /// "2 Dec", or "Today".
  String _prettyDate(String iso) {
    final parsed = DateTime.tryParse(iso);

    if (parsed == null) return iso;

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

    return '${parsed.day} ${months[parsed.month - 1]}';
  }
}
