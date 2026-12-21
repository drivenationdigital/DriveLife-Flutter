import 'package:drivelife/api/car_vote_api.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/routes.dart';
import 'package:drivelife/screens/garage/vehicle_detail_screen.dart';
import 'package:drivelife/screens/vote/car_vote_chart.dart';
import 'package:drivelife/screens/vote/vote_standings.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:flutter/material.dart';

/// The whole bracket, including the rounds nobody has voted on yet.
///
/// WHY IT IS A LIST AND NOT A TREE
///
/// A 32-car bracket drawn as the usual tree is about 1,600 points wide.
/// On a phone that means pinch and pan, and the thing people actually
/// want from a bracket is not the shape — it is "where is my car", "who
/// is still in" and "when is the final". A list of rounds answers all
/// three without a gesture.
///
/// The two halves are tabs rather than two columns for the same reason:
/// side by side at 320 points each half gets 150, which is not enough
/// for two car names.
///
/// EVERY ROUND IS HERE FROM DAY ONE
///
/// The server pre-generates all 31 matchups with their dates, so the
/// final has a date on it before a single vote has been cast. The empty
/// slots say which earlier matchup decides them rather than being
/// blank.
class CarVoteBracketScreen extends StatefulWidget {
  /// Pre-loaded state, for tests only.
  @visibleForTesting
  final VoteBracket? initialBracket;

  const CarVoteBracketScreen({super.key, this.initialBracket});

  @override
  State<CarVoteBracketScreen> createState() => _CarVoteBracketScreenState();
}

class _CarVoteBracketScreenState extends State<CarVoteBracketScreen>
    with SingleTickerProviderStateMixin {
  static const Color _gold = Color(ThemeProvider.PRIMARY_COLOR_CODE);
  static const Color _ink = Color(0xFF101010);
  static const Color _cream = Color(0xFFFAF7F1);
  static const Color _tile = Color(0xFFF2F2F2);
  static const Color _line = Color(0xFFE2E2E2);
  static const Color _muted = Color(0xFF767676);

  /// Built in initState rather than as a `late final` initialiser.
  ///
  /// A lazy one is never touched on the no-season path, which draws
  /// no TabBar -- and then dispose() is the first thing to read it,
  /// so the controller gets CONSTRUCTED during teardown. Creating a
  /// Ticker then looks up an ancestor of a deactivated widget and
  /// throws. Opening the bracket with no season and going back is
  /// exactly that path.
  late TabController _tabs;

  /// List of rounds, or the bracket drawn as a bracket.
  ///
  /// Both, rather than one replacing the other. The chart answers
  /// "what is the shape and who is still in" at a glance and cannot
  /// show a date, a seed or a vote count; the list answers all four
  /// and shows no shape at all. They are not two designs for the same
  /// screen, they are two different questions.
  bool _chart = false;

  VoteBracket _state = const VoteBracket();
  bool _loading = true;

  @override
  void initState() {
    super.initState();

    _tabs = TabController(length: 3, vsync: this);

    final seeded = widget.initialBracket;

    if (seeded != null) {
      _state = seeded;
      _loading = false;
      return;
    }

    _load();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final next = await CarVoteAPI.bracket();

    if (!mounted) return;

    setState(() {
      _state = next;
      _loading = false;
    });
  }

  /// Open the thing itself.
  ///
  /// The entries in here are real: a car is a garage entry with
  /// photographs, mods and a history behind it, and a photograph is a
  /// post with a caption and comments. A bracket that only ever shows
  /// a thumbnail and a name is asking people to vote on a caption, so
  /// both ends go somewhere.
  void _openSubject(VoteSubject subject) {
    if (!subject.opens) return;

    if (subject.isPhoto) {
      Navigator.pushNamed(
        context,
        AppRoutes.postDetail,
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

  /// Cars or photographs. See VoteWords: the bracket is the same
  /// either way and nothing in here branches on it.
  VoteWords get _words => _state.season?.words ?? VoteWords.cars;

  // ── Pieces ─────────────────────────────────────────────────────────────────

  /// "Round 1", "Semi", "Half final" — what a round is called.
  ///
  /// Counted from the END rather than from the start, so the same
  /// function names the rounds of a field of 8 and of 32 without
  /// knowing which it has.
  static String _roundLabel(int round, int lastRound) {
    if (round == lastRound) return 'Half final';
    if (round == lastRound - 1) return 'Semi';

    return 'Round $round';
  }

  /// One line of the bracket: two car names, the date, the result.
  Widget _row(VoteMatchup matchup) {
    final a = _state.subject(matchup.entryAId);
    final b = _state.subject(matchup.entryBId);

    final wonA = matchup.winnerEntryId != null &&
        matchup.winnerEntryId == matchup.entryAId;
    final wonB = matchup.winnerEntryId != null &&
        matchup.winnerEntryId == matchup.entryBId;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: matchup.isOpen ? _cream : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: matchup.isOpen ? _gold : _line),
      ),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _dateLabel(matchup.voteDate),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DlType.body(fontSize: 12, color: _muted),
                ),
              ),
              if (matchup.isOpen)
                DlHeading(
                  'Open',
                  fontSize: 10.5,
                  color: _gold,
                  letterSpacing: 0.6,
                )
              else if (matchup.revealed) ...[
                // The turnout, which is also what tells you that the
                // two numbers on the lines below are votes. On their
                // own they are just a pair of figures beside a car.
                Text(
                  matchup.totalVotes == 1
                      ? '1 vote'
                      : '${matchup.totalVotes} votes',
                  style: DlType.body(fontSize: 12, color: _muted),
                ),
                if (matchup.isSettled) ...[
                  const SizedBox(width: 6),
                  DlHeading(
                    'Done',
                    fontSize: 10.5,
                    color: _muted,
                    letterSpacing: 0.6,
                  ),
                ],
              ],
            ],
          ),
          const SizedBox(height: 6),
          _side(matchup, a, wonA, matchup.votesA),
          const SizedBox(height: 4),
          _side(matchup, b, wonB, matchup.votesB),
        ],
      ),
    );
  }

  /// One car's line inside a bracket row.
  ///
  /// Tappable when there is a car in it: this is the list people
  /// scroll while deciding, and "which one is that" is answered by the
  /// vehicle page rather than by a name on a line.
  Widget _side(VoteMatchup matchup, VoteSubject? car, bool won, int votes) {
    final mine = car != null && matchup.myVote == car.id;

    final row = Row(
      children: [
        // The seed, which is what makes a bracket readable: it says at
        // a glance whether a result was an upset.
        SizedBox(
          width: 26,
          child: Text(
            car?.seed == null ? '' : '${car!.seed}',
            style: DlType.body(fontSize: 12, color: _muted),
          ),
        ),
        Expanded(
          child: Text(
            car?.name ?? 'Winner of an earlier round',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: DlType.body(
              fontSize: 14,
              color: car == null ? _muted : _ink,
              fontWeight: won ? FontWeight.w800 : FontWeight.w500,
            ),
          ),
        ),
        if (mine) ...[
          const SizedBox(width: 4),
          const Icon(Icons.check_circle, color: _gold, size: 14),
        ],
        if (matchup.revealed && car != null) ...[
          const SizedBox(width: 8),
          Text(
            '$votes',
            style: DlType.body(
              fontSize: 13,
              color: won ? _gold : _muted,
              fontWeight: won ? FontWeight.w800 : FontWeight.w400,
            ),
          ),
        ],
        if (car != null) ...[
          const SizedBox(width: 2),
          const Icon(Icons.chevron_right, color: _muted, size: 15),
        ],
      ],
    );

    if (car == null) return row;

    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: () => _openSubject(car),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: row,
      ),
    );
  }

  /// "10 Dec" from "2026-12-10".
  ///
  /// Parsed rather than formatted with intl, because the server sends a
  /// LOCAL date — the voter's own day — and handing it to a formatter
  /// that applies a timezone would shift it by one.
  static String _dateLabel(String date) {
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

    final bits = date.split('-');

    if (bits.length != 3) return date;

    final month = int.tryParse(bits[1]);
    final day = int.tryParse(bits[2]);

    if (month == null || day == null || month < 1 || month > 12) return date;

    return '$day ${months[month - 1]}';
  }

  Widget _half(int half) {
    final rounds = _state.rounds(half);

    if (rounds.isEmpty) {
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

    final last = rounds.last.first.round;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
      children: [
        for (final round in rounds) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 8, top: 6),
            child: DlHeading(
              _roundLabel(round.first.round, last),
              fontSize: 12,
              color: _gold,
              letterSpacing: 1.0,
            ),
          ),
          for (final matchup in round) _row(matchup),
        ],
      ],
    );
  }

  Widget _finalTab() {
    final matchup = _state.finalMatchup;
    final winner = _state.season?.winner;

    if (matchup == null) {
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

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
      children: [
        DlHeading('The final', fontSize: 12, color: _gold, letterSpacing: 1.0),
        const SizedBox(height: 8),
        _row(matchup),
        const SizedBox(height: 12),
        Container(
          decoration: BoxDecoration(
            color: _tile,
            borderRadius: BorderRadius.circular(12),
          ),
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Text(
            winner != null
                ? '${winner.name} took it.'
                : 'The winner of bracket A plays the winner of bracket B '
                      'on ${_dateLabel(matchup.voteDate)}.',
            style: DlType.body(fontSize: 14, color: _ink),
          ),
        ),
        // The full result, when there is one. It lives on this tab
        // rather than its own because somebody who has opened the
        // final is already asking how it ended.
        if (_state.standings.isNotEmpty) ...[
          const SizedBox(height: 18),
          VoteStandingsList(
            standings: _state.standings,
            onTapSubject: _openSubject,
            words: _words,
          ),
        ],

        const SizedBox(height: 14),
        Text(
          'A matchup is never the day after the one that decides it. '
          'Voting runs on each person\'s own clock, so one day is live '
          'for about fifty hours around the world, and a round has to '
          'wait for the last of them.',
          style: DlType.body(fontSize: 12.5, color: _muted),
        ),
      ],
    );
  }

  /// What the chart's colours mean.
  ///
  /// Three states and none of them is labelled on the drawing itself,
  /// because labels are what a bracket has no room for. A gold line is
  /// not self-explanatory the first time somebody sees it.
  Widget _chartKey() {
    Widget item(Widget mark, String label) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        mark,
        const SizedBox(width: 5),
        Text(label, style: DlType.body(fontSize: 11.5, color: _muted)),
      ],
    );

    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: _line)),
      ),
      padding: const EdgeInsets.fromLTRB(14, 9, 14, 11),
      child: Wrap(
        spacing: 14,
        runSpacing: 6,
        alignment: WrapAlignment.center,
        children: [
          item(
            Container(width: 16, height: 2.5, color: _gold),
            'still in',
          ),
          item(
            Opacity(
              opacity: 0.32,
              child: Container(
                width: 11,
                height: 11,
                decoration: BoxDecoration(
                  color: _muted,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
            'knocked out',
          ),
          item(
            Container(
              width: 9,
              height: 9,
              decoration: const BoxDecoration(
                color: _gold,
                shape: BoxShape.circle,
              ),
            ),
            'voting today',
          ),
          Text(
            _words.tapHint,
            style: DlType.body(fontSize: 11.5, color: _muted),
          ),
        ],
      ),
    );
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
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
        title: const Text(
          'The bracket',
          style: TextStyle(
            color: _ink,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
        actions: [
          if (_state.hasSeason)
            IconButton(
              icon: Icon(
                _chart ? Icons.view_list_outlined : Icons.account_tree_outlined,
                color: _ink,
                size: 21,
              ),
              tooltip: _chart ? 'List' : 'View chart',
              onPressed: () => setState(() => _chart = !_chart),
            ),
        ],
        bottom: _state.hasSeason && !_chart
            ? TabBar(
                controller: _tabs,
                labelColor: _ink,
                unselectedLabelColor: _muted,
                indicatorColor: _gold,
                tabs: const [
                  Tab(text: 'Bracket A'),
                  Tab(text: 'Bracket B'),
                  Tab(text: 'Final'),
                ],
              )
            : null,
      ),
      body: _loading
          ? const Center(
              child: CircularProgressIndicator(color: _gold, strokeWidth: 2),
            )
          : !_state.hasSeason
          ? Padding(
              padding: const EdgeInsets.fromLTRB(20, 60, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const DlHeading(
                    'No bracket yet',
                    fontSize: 24,
                    color: _ink,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'It is drawn once the field is picked.',
                    style: DlType.body(fontSize: 15, color: _muted),
                  ),
                ],
              ),
            )
          : _chart
          ? Column(
              children: [
                Expanded(
                  child: VoteChart(bracket: _state, onTapSubject: _openSubject),
                ),
                _chartKey(),
              ],
            )
          : TabBarView(
              controller: _tabs,
              children: [_half(1), _half(2), _finalTab()],
            ),
    );
  }
}
