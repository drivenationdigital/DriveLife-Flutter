import 'package:drivelife/api/car_vote_api.dart';
import 'package:drivelife/screens/vote/car_vote_bracket_screen.dart';
import 'package:drivelife/screens/vote/car_vote_chart.dart';
import 'package:drivelife/screens/vote/car_vote_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The car vote.
///
/// ── WHAT THIS GUARDS ────────────────────────────────────────────────
///
/// Two things, and the first matters more than the layout.
///
/// THE TALLY MUST NOT BE ON SCREEN BEFORE IT IS REVEALED. The server
/// decides that and simply does not send the numbers, so the test for
/// it is "given a matchup with no tally, is there anything on screen
/// that looks like one" — because the failure mode is not a leak from
/// the server but a screen that renders a default zero and teaches
/// people that the count starts at nothing. A visible count during a
/// window that is open for fifty hours across the world is the
/// bandwagon the whole design exists to avoid.
///
/// And the layout, at the widths and text sizes phones come in. Two
/// cars side by side is the tightest row in the app — at 320 points
/// each tile gets about 140 — and flutter test has no real fonts, so
/// every glyph measures a square em and these are stricter than a
/// phone. The slack that buys is roughly what a translation or a large
/// accessibility size eats.
void main() {
  // ── Fixtures ──────────────────────────────────────────────────────

  VoteSubject car(
    int id,
    String name, {
    int? seed,
    String owner = 'Sam',
    int half = 1,
  }) {
    return VoteSubject(
      id: id,
      garageId: id * 10,
      name: name,
      variant: 'Competition',
      year: '2019',
      // Empty on purpose: a URL in a widget test is a network fetch
      // that fails, and what is being measured is the text beside the
      // picture rather than the picture.
      photo: '',
      owner: owner,
      seed: seed,
      half: half,
    );
  }

  /// One photograph in the field: a post plus which image of it is in.
  VoteSubject photo(
    int id,
    String name, {
    int? seed,
    String owner = 'Sam',
    int half = 1,
  }) {
    return VoteSubject(
      id: id,
      kind: 'post',
      postId: id * 10,
      mediaId: (id * 10) + 1,
      name: name,
      // A photograph has neither, and the card must not invent them.
      variant: '',
      year: '',
      photo: '',
      owner: owner,
      seed: seed,
      half: half,
    );
  }

  VoteMatchup matchup({
    int id = 1,
    int half = 1,
    int round = 1,
    int slot = 1,
    String date = '2026-12-10',
    VoteSubject? a,
    VoteSubject? b,
    String status = 'open',
    int? myVote,
    bool revealed = false,
    bool settled = false,
    int votesA = 0,
    int votesB = 0,
    int? winner,
    bool isFinal = false,
  }) {
    return VoteMatchup(
      id: id,
      half: half,
      round: round,
      slot: slot,
      voteDate: date,
      isFinal: isFinal,
      status: status,
      entryA: a,
      entryB: b,
      entryAId: a?.id,
      entryBId: b?.id,
      myVote: myVote,
      opensAt: DateTime(2026, 12, 10, 8),
      closesAt: DateTime(2026, 12, 10, 20),
      revealed: revealed,
      isSettled: settled,
      votesA: votesA,
      votesB: votesB,
      winnerEntryId: winner,
    );
  }

  VoteSeason season({
    String status = 'running',
    bool entriesOpen = false,
    VoteEntry? mine,
    VoteSubject? winner,
    int entries = 48,
    String? endsOn,
    String kind = 'car',
  }) {
    return VoteSeason(
      id: 1,
      title: kind == 'post'
          ? 'DriveLife Photo of the Year 2026'
          : 'DriveLife Car of the Year 2026',
      kind: kind,
      status: status,
      size: 32,
      startsOn: '2026-12-10',
      endsOn: endsOn,
      entriesOpen: entriesOpen,
      entries: entries,
      accepted: 32,
      myEntry: mine,
      winner: winner,
    );
  }

  final supra = car(101, 'Toyota Supra', seed: 1);
  final rx7 = car(102, 'Mazda RX-7', seed: 32);
  final e30 = car(201, 'BMW E30 M3', seed: 2, half: 2);
  final gti = car(202, 'Volkswagen Golf GTI', seed: 31, half: 2);

  VoteToday today({VoteSeason? with_, List<VoteMatchup>? matchups}) {
    return VoteToday(
      season: with_ ?? season(),
      matchups:
          matchups ??
          [
            matchup(id: 1, half: 1, a: supra, b: rx7),
            matchup(id: 2, half: 2, a: e30, b: gti),
          ],
    );
  }

  Future<void> draw(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double textScale = 1.0,
    VoteToday? state,
    List<VoteStanding>? results,
    bool showRules = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;

    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: CarVoteScreen(
            initialToday: state ?? today(),
            initialStandings: results,
            // Off by default here: a sheet that opens on its own sits
            // in front of everything these tests measure. The two
            // tests that are ABOUT the sheet turn it back on.
            showRules: showRules,
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();
  }

  Future<void> drawBracket(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double textScale = 1.0,
    VoteBracket? state,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;

    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: CarVoteBracketScreen(initialBracket: state),
        ),
      ),
    );

    await tester.pumpAndSettle();
  }

  // ── Layout ────────────────────────────────────────────────────────

  for (final size in const [
    Size(320, 568),
    Size(360, 640),
    Size(390, 844),
    Size(430, 932),
  ]) {
    testWidgets('two cars fit side by side at ${size.width.toInt()}pt', (
      tester,
    ) async {
      await draw(tester, size: size);

      expect(tester.takeException(), isNull);
    });
  }

  for (final scale in const [1.3, 1.6]) {
    testWidgets('fits at text scale $scale', (tester) async {
      await draw(tester, size: const Size(360, 640), textScale: scale);

      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a long car name does not burst the tile', (tester) async {
    // The longest thing somebody can put in a garage: make, model and
    // a variant, at 320 points, at the biggest text size.
    await draw(
      tester,
      size: const Size(320, 568),
      textScale: 1.6,
      state: today(
        matchups: [
          matchup(
            id: 1,
            a: car(1, 'Mercedes-Benz C63 S AMG Edition 1 Coupe'),
            b: car(2, 'Lamborghini Aventador SVJ Roadster'),
          ),
        ],
      ),
    );

    expect(tester.takeException(), isNull);
  });

  testWidgets('a revealed matchup with its bars fits too', (tester) async {
    await draw(
      tester,
      size: const Size(320, 568),
      textScale: 1.6,
      state: today(
        matchups: [
          matchup(
            id: 1,
            a: supra,
            b: rx7,
            status: 'closed',
            myVote: supra.id,
            revealed: true,
            settled: true,
            votesA: 1284,
            votesB: 976,
            winner: supra.id,
          ),
        ],
      ),
    );

    expect(tester.takeException(), isNull);
  });

  // ── The tally is hidden until it is revealed ──────────────────────

  testWidgets('no vote count before the reveal', (tester) async {
    await draw(tester);

    // Nothing that looks like a tally. A rendered zero would be worse
    // than nothing: it says the count starts there, and somebody
    // checking back at lunchtime would read it as "nobody has voted".
    expect(find.textContaining(RegExp(r'\d+ votes?')), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('and no count even after voting', (tester) async {
    await draw(
      tester,
      state: today(
        matchups: [matchup(id: 1, a: supra, b: rx7, myVote: supra.id)],
      ),
    );

    expect(find.byType(LinearProgressIndicator), findsNothing);

    // What they DO see is which one they picked.
    expect(find.text('Your vote'), findsOneWidget);
  });

  testWidgets('the count arrives once the server reveals it', (tester) async {
    await draw(
      tester,
      state: today(
        matchups: [
          matchup(
            id: 1,
            a: supra,
            b: rx7,
            status: 'closed',
            revealed: true,
            settled: true,
            votesA: 12,
            votesB: 7,
            winner: supra.id,
          ),
        ],
      ),
    );

    expect(find.text('12 votes'), findsOneWidget);
    expect(find.text('7 votes'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNWidgets(2));
  });

  testWidgets('one vote is not "1 votes"', (tester) async {
    await draw(
      tester,
      state: today(
        matchups: [
          matchup(
            id: 1,
            a: supra,
            b: rx7,
            status: 'closed',
            revealed: true,
            settled: true,
            votesA: 1,
            votesB: 0,
            winner: supra.id,
          ),
        ],
      ),
    );

    expect(find.text('1 vote'), findsOneWidget);
    expect(find.text('0 votes'), findsOneWidget);
  });

  // ── What each state says ──────────────────────────────────────────

  testWidgets('an open matchup asks for a vote', (tester) async {
    await draw(tester);

    expect(find.text('VOTE NOW'), findsNWidgets(2));
    expect(find.textContaining('Voting closes at 8pm'), findsNWidgets(2));
  });

  testWidgets('a voted matchup says when the result is in', (tester) async {
    await draw(
      tester,
      state: today(
        matchups: [matchup(id: 1, a: supra, b: rx7, myVote: rx7.id)],
      ),
    );

    expect(find.text('VOTE NOW'), findsNothing);
    expect(find.textContaining('The result is in at 8pm'), findsOneWidget);
  });

  testWidgets('a provisional result says so', (tester) async {
    // Past the viewer's own 8pm but not settled: the rest of the world
    // is still voting and the number can still move. Saying so is the
    // difference between a provisional figure and a wrong one.
    await draw(
      tester,
      state: today(
        matchups: [
          matchup(
            id: 1,
            a: supra,
            b: rx7,
            status: 'closed',
            revealed: true,
            settled: false,
            votesA: 40,
            votesB: 38,
          ),
        ],
      ),
    );

    expect(
      find.textContaining('Still being voted on elsewhere'),
      findsOneWidget,
    );
  });

  testWidgets('a tie explains the tie-break', (tester) async {
    await draw(
      tester,
      state: today(
        matchups: [
          matchup(
            id: 1,
            a: supra,
            b: rx7,
            status: 'closed',
            revealed: true,
            settled: true,
            votesA: 9,
            votesB: 9,
            winner: supra.id,
          ),
        ],
      ),
    );

    expect(
      find.text('Level on votes, so the higher seed goes through.'),
      findsOneWidget,
    );
  });

  testWidgets('an undecided matchup names why it is empty', (tester) async {
    await draw(
      tester,
      state: today(
        matchups: [
          matchup(id: 1, round: 2, a: null, b: null, status: 'pending'),
        ],
      ),
    );

    expect(find.text('Waiting on an earlier round'), findsNWidgets(2));
    expect(
      find.text('Both cars are decided by earlier rounds.'),
      findsOneWidget,
    );
  });

  testWidgets('a rest day is a sentence, not a blank', (tester) async {
    await draw(tester, state: today(matchups: const []));

    expect(find.text('NO VOTE TODAY'), findsOneWidget);
    expect(
      find.textContaining('needs yesterday\'s votes to finish everywhere'),
      findsOneWidget,
    );
  });

  testWidgets('the final is named rather than numbered', (tester) async {
    await draw(
      tester,
      state: today(
        matchups: [
          matchup(id: 31, half: 0, round: 5, a: supra, b: e30, isFinal: true),
        ],
      ),
    );

    expect(find.text('THE FINAL'), findsOneWidget);
    expect(find.text('ROUND 1 · BRACKET A'), findsNothing);
  });

  testWidgets('both brackets are labelled', (tester) async {
    await draw(tester);

    expect(find.text('ROUND 1 · BRACKET A'), findsOneWidget);
    expect(find.text('ROUND 1 · BRACKET B'), findsOneWidget);
  });

  // ── Entries ───────────────────────────────────────────────────────

  testWidgets('entries open asks for a car', (tester) async {
    await draw(
      tester,
      state: VoteToday(
        season: season(status: 'entries', entriesOpen: true),
        matchups: const [],
      ),
    );

    expect(find.text('ENTER YOUR CAR'), findsOneWidget);
    expect(find.text('Enter a car'), findsOneWidget);
    expect(find.text('48 entered so far'), findsOneWidget);
  });

  testWidgets('an entered car is not asked for again', (tester) async {
    await draw(
      tester,
      state: VoteToday(
        season: season(
          status: 'entries',
          entriesOpen: true,
          mine: VoteEntry(
            id: 7,
            garageId: 70,
            status: 'pending',
            subject: supra,
          ),
        ),
        matchups: const [],
      ),
    );

    expect(find.text('YOU ARE IN'), findsOneWidget);
    expect(find.text('Enter a car'), findsNothing);
    expect(find.text('Take it out'), findsOneWidget);
    expect(find.text('Toyota Supra'), findsOneWidget);
  });

  testWidgets('a withdrawn entry can be put back', (tester) async {
    await draw(
      tester,
      state: VoteToday(
        season: season(
          status: 'entries',
          entriesOpen: true,
          mine: const VoteEntry(id: 7, garageId: 70, status: 'withdrawn'),
        ),
        matchups: const [],
      ),
    );

    expect(find.text('ENTER YOUR CAR'), findsOneWidget);
    expect(find.text('Enter a car'), findsOneWidget);
  });

  testWidgets('closed entries cannot be entered', (tester) async {
    await draw(
      tester,
      state: VoteToday(
        season: season(status: 'entries'),
        matchups: const [],
      ),
    );

    expect(find.text('Enter a car'), findsNothing);
  });

  // ── The winner ────────────────────────────────────────────────────

  testWidgets('a finished season leads with the winner', (tester) async {
    await draw(
      tester,
      state: VoteToday(
        season: season(status: 'finished', winner: supra),
        matchups: const [],
      ),
    );

    expect(find.text('YOUR CAR OF THE YEAR'), findsOneWidget);
    expect(find.text('Toyota Supra'), findsOneWidget);
    expect(find.text('Sam'), findsOneWidget);
  });

  testWidgets('no season is a sentence, not an empty frame', (tester) async {
    await draw(tester, state: const VoteToday());

    expect(find.text('NO VOTE RUNNING'), findsOneWidget);
  });

  // ── The bracket screen ────────────────────────────────────────────

  VoteBracket bracket() {
    final subjects = <int, VoteSubject>{
      supra.id: supra,
      rx7.id: rx7,
      e30.id: e30,
      gti.id: gti,
    };

    return VoteBracket(
      season: season(),
      subjects: subjects,
      matchups: [
        matchup(
          id: 1,
          half: 1,
          round: 1,
          slot: 1,
          a: supra,
          b: rx7,
          status: 'closed',
          revealed: true,
          settled: true,
          votesA: 30,
          votesB: 11,
          winner: supra.id,
        ),
        // Round 2 with one slot still waiting, which is the state the
        // bracket is in for most of a season.
        matchup(
          id: 2,
          half: 1,
          round: 2,
          slot: 1,
          date: '2026-12-18',
          a: supra,
          b: null,
          status: 'pending',
        ),
        // Rounds 3 and 4, empty and dated -- the whole bracket is
        // generated on day one, so these exist from the start and the
        // round names are counted from the last of them.
        matchup(
          id: 4,
          half: 1,
          round: 3,
          slot: 1,
          date: '2026-12-22',
          status: 'pending',
        ),
        matchup(
          id: 5,
          half: 1,
          round: 4,
          slot: 1,
          date: '2026-12-25',
          status: 'pending',
        ),
        matchup(
          id: 3,
          half: 2,
          round: 1,
          slot: 1,
          date: '2026-12-10',
          a: e30,
          b: gti,
          status: 'open',
        ),
        matchup(
          id: 31,
          half: 0,
          round: 5,
          slot: 1,
          date: '2026-12-27',
          a: null,
          b: null,
          status: 'pending',
          isFinal: true,
        ),
      ],
    );
  }

  for (final size in const [Size(320, 568), Size(390, 844), Size(430, 932)]) {
    testWidgets('the bracket fits at ${size.width.toInt()}pt', (tester) async {
      await drawBracket(tester, size: size, state: bracket());

      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('the bracket fits at text scale 1.6', (tester) async {
    await drawBracket(
      tester,
      size: const Size(360, 640),
      textScale: 1.6,
      state: bracket(),
    );

    expect(tester.takeException(), isNull);
  });

  testWidgets('the bracket groups by round and names them', (tester) async {
    await drawBracket(tester, state: bracket());

    // Four rounds in half 1. The last two are named rather than
    // numbered, counted from the end -- which is what lets the same
    // function label a field of 8 and a field of 32.
    expect(find.text('ROUND 1'), findsOneWidget);
    expect(find.text('ROUND 2'), findsOneWidget);
    expect(find.text('SEMI'), findsOneWidget);
    expect(find.text('HALF FINAL'), findsOneWidget);
  });

  testWidgets('an empty slot says what decides it', (tester) async {
    await drawBracket(tester, state: bracket());

    // Round 2 is half filled; rounds 3 and 4 are empty. Five slots
    // waiting, each saying so rather than being blank.
    expect(find.text('Winner of an earlier round'), findsNWidgets(5));
  });

  testWidgets('a local date is not shifted by a timezone', (tester) async {
    await drawBracket(tester, state: bracket());

    // '2026-12-10' must read as 10 Dec. Handing it to a formatter that
    // applies a timezone is how it becomes the 9th for half the world.
    expect(find.text('10 Dec'), findsOneWidget);
    expect(find.text('18 Dec'), findsOneWidget);
  });

  testWidgets('the final tab dates the final before it exists', (tester) async {
    await drawBracket(tester, state: bracket());

    await tester.tap(find.text('Final'));
    await tester.pumpAndSettle();

    expect(find.textContaining('on 27 Dec'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('no bracket is a sentence, not an empty frame', (tester) async {
    await drawBracket(tester, state: const VoteBracket());

    expect(find.text('NO BRACKET YET'), findsOneWidget);
  });

  // ── The chart ─────────────────────────────────────────────────────

  /// A full 32-car bracket: 4 rounds a half, plus the final.
  ///
  /// Built rather than hand written, because the chart's geometry is
  /// entirely a function of how many rounds and leaves it is given,
  /// and a two-round stub would not exercise the column division that
  /// is the whole reason it can overflow.
  VoteBracket fullBracket({int settledRounds = 1}) {
    final subjects = <int, VoteSubject>{};
    final matchups = <VoteMatchup>[];
    var id = 1;

    for (final half in const [1, 2]) {
      // Round 1: 8 matchups, 16 cars.
      final alive = <int>[];

      for (var slot = 1; slot <= 8; slot++) {
        final aId = (half * 1000) + (slot * 2);
        final bId = (half * 1000) + (slot * 2) + 1;

        subjects[aId] = car(aId, 'Car $aId', seed: slot, half: half);
        subjects[bId] = car(bId, 'Car $bId', seed: 33 - slot, half: half);

        final done = settledRounds >= 1;

        matchups.add(
          matchup(
            id: id++,
            half: half,
            round: 1,
            slot: slot,
            a: subjects[aId],
            b: subjects[bId],
            status: done ? 'closed' : 'open',
            revealed: done,
            settled: done,
            votesA: done ? 10 : 0,
            votesB: done ? 4 : 0,
            winner: done ? aId : null,
          ),
        );

        alive.add(aId);
      }

      // Rounds 2 to 4, each halving, filled only as far as the caller
      // asked for.
      var below = alive;

      for (var round = 2; round <= 4; round++) {
        final next = <int>[];

        for (var slot = 1; slot <= below.length ~/ 2; slot++) {
          final aId = below[(slot - 1) * 2];
          final bId = below[((slot - 1) * 2) + 1];
          final known = settledRounds >= round - 1;
          final done = settledRounds >= round;

          matchups.add(
            matchup(
              id: id++,
              half: half,
              round: round,
              slot: slot,
              date: '2026-12-${(10 + round).toString().padLeft(2, '0')}',
              a: known ? subjects[aId] : null,
              b: known ? subjects[bId] : null,
              status: known ? (done ? 'closed' : 'open') : 'pending',
              revealed: done,
              settled: done,
              winner: done ? aId : null,
            ),
          );

          next.add(aId);
        }

        below = next;
      }
    }

    matchups.add(
      matchup(
        id: id++,
        half: 0,
        round: 5,
        slot: 1,
        date: '2026-12-28',
        isFinal: true,
        status: 'pending',
      ),
    );

    return VoteBracket(
      season: season(),
      subjects: subjects,
      matchups: matchups,
    );
  }

  Future<void> drawChart(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double textScale = 1.0,
    VoteBracket? state,
    void Function(VoteSubject)? onTap,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;

    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: Scaffold(
            body: VoteChart(
              bracket: state ?? fullBracket(),
              onTapSubject: onTap ?? (_) {},
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();
  }

  for (final size in const [
    Size(320, 568),
    Size(360, 640),
    Size(390, 844),
    Size(430, 932),
  ]) {
    testWidgets('a 32 chart fits at ${size.width.toInt()}pt', (tester) async {
      // The one that matters. Four connector columns and two
      // photographs have to cross a phone that might be 320 points
      // wide, and every width in that layout is divided out of the
      // space rather than typed in -- which is a claim this test is
      // here to keep honest.
      //
      // Checked by MEASURING, not by waiting for an exception: a
      // Stack does not overflow, it just paints outside itself, so a
      // bracket whose columns had gone negative would sail through a
      // takeException() and look fine until somebody opened it.
      await drawChart(tester, size: size);

      expect(tester.takeException(), isNull);

      final cars = find.byType(InkWell);

      // 32 entries, every one of them tappable.
      expect(cars, findsNWidgets(32));

      var leftMost = size.width;
      var rightMost = 0.0;

      for (var i = 0; i < 32; i++) {
        final rect = tester.getRect(cars.at(i));

        expect(rect.width, greaterThan(0));
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(size.width));

        leftMost = leftMost < rect.left ? leftMost : rect.left;
        rightMost = rightMost > rect.right ? rightMost : rect.right;
      }

      // The two columns of cars are the outer edges, so between them
      // there has to be room for four connector columns a side plus
      // the middle. If that ever came out as zero the halves would be
      // drawn on top of each other.
      expect(rightMost - leftMost, greaterThan(size.width * 0.8));
    });
  }

  testWidgets('an absurdly narrow window does not turn it inside out', (
    tester,
  ) async {
    // Narrower than any phone, which is the point: the minimum avatar
    // and the minimum middle are both floors, and below about 130
    // points they add up to more than there is. Without a guard the
    // column division goes negative and the bracket draws backwards --
    // silently, because a Stack never complains.
    await drawChart(tester, size: const Size(140, 600));

    expect(tester.takeException(), isNull);

    final cars = find.byType(InkWell);

    for (var i = 0; i < 32; i++) {
      final rect = tester.getRect(cars.at(i));

      expect(rect.width, greaterThan(0));
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(140));
    }
  });

  testWidgets('the chart fits at text scale 1.6', (tester) async {
    await drawChart(
      tester,
      size: const Size(320, 568),
      textScale: 1.6,
      state: fullBracket(settledRounds: 4),
    );

    expect(tester.takeException(), isNull);
  });

  testWidgets('every car in the field is drawn', (tester) async {
    await drawChart(tester);

    // 32 leaves, plus the two finalist slots in the middle. The
    // interior is lines, deliberately: a car photograph at the size a
    // round-three slot can afford is a smudge.
    expect(find.byType(CustomPaint), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping a car on the chart opens it', (tester) async {
    VoteSubject? tapped;

    await drawChart(tester, onTap: (c) => tapped = c);

    // The first leaf. InkWells are only put on slots that have a car
    // in them, so an empty later round cannot be tapped into nothing.
    await tester.tap(find.byType(InkWell).first);
    await tester.pumpAndSettle();

    expect(tapped, isNotNull);
  });

  testWidgets('an undrawn bracket says so rather than painting nothing', (
    tester,
  ) async {
    await drawChart(tester, state: const VoteBracket());

    expect(find.text('Not drawn yet.'), findsOneWidget);
  });

  testWidgets('the chart is reachable from the bracket screen', (tester) async {
    await drawBracket(tester, state: fullBracket());

    expect(find.byTooltip('View chart'), findsOneWidget);

    await tester.tap(find.byTooltip('View chart'));
    await tester.pumpAndSettle();

    expect(find.byType(VoteChart), findsOneWidget);

    // The tabs go while the chart is up: it shows both halves at once,
    // so a "Bracket A" tab over the top of it would be a lie.
    expect(find.text('Bracket A'), findsNothing);

    // And the key, because a gold line is not self-explanatory.
    expect(find.text('still in'), findsOneWidget);
    expect(find.text('knocked out'), findsOneWidget);

    expect(tester.takeException(), isNull);
  });

  testWidgets('and the list comes back', (tester) async {
    await drawBracket(tester, state: fullBracket());

    await tester.tap(find.byTooltip('View chart'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('List'));
    await tester.pumpAndSettle();

    expect(find.byType(VoteChart), findsNothing);
    expect(find.text('Bracket A'), findsOneWidget);
  });

  // ── Looking before voting ─────────────────────────────────────────

  testWidgets('an open matchup offers a vote button per car', (tester) async {
    await draw(
      tester,
      state: today(
        matchups: [matchup(id: 1, a: supra, b: rx7)],
      ),
    );

    // One per car. Voting is its own button rather than a tap on the
    // tile, because the tile now opens the vehicle -- and a tap that
    // opens something is recoverable where a tap that votes is not.
    expect(find.widgetWithText(FilledButton, 'Vote'), findsNWidgets(2));
  });

  testWidgets('a voted matchup offers no vote button', (tester) async {
    await draw(
      tester,
      state: today(
        matchups: [matchup(id: 1, a: supra, b: rx7, myVote: supra.id)],
      ),
    );

    expect(find.widgetWithText(FilledButton, 'Vote'), findsNothing);
  });

  testWidgets('a closed matchup offers no vote button', (tester) async {
    await draw(
      tester,
      state: today(
        matchups: [
          matchup(
            id: 1,
            a: supra,
            b: rx7,
            status: 'closed',
            revealed: true,
            settled: true,
            votesA: 3,
            votesB: 1,
            winner: supra.id,
          ),
        ],
      ),
    );

    expect(find.widgetWithText(FilledButton, 'Vote'), findsNothing);
  });

  testWidgets('the card says the car can be looked at', (tester) async {
    await draw(tester);

    expect(find.textContaining('Tap a car to look round it'), findsNWidgets(2));
  });

  // ── How it finished ──────────────────────────────────

  /// The standings a finished 8-car season produces.
  ///
  /// Small on purpose: the thing under test is that joint bands read
  /// as joint and that every entrant gets a line, and eight cars
  /// shows both without a page of fixture.
  List<VoteStanding> standings() {
    return [
      VoteStanding(
        label: 'Winner',
        subjects: [car(1, 'Toyota Supra', seed: 1)],
      ),
      VoteStanding(
        label: 'Runner-up',
        subjects: [car(2, 'Mazda RX-7', seed: 2)],
      ),
      VoteStanding(
        label: 'Last 4',
        subjects: [
          car(3, 'BMW E30 M3', seed: 3),
          car(4, 'Nissan S15', seed: 4),
        ],
      ),
      VoteStanding(
        label: 'Last 8',
        subjects: [
          car(5, 'Honda Civic Type R', seed: 5),
          car(6, 'Ford Focus RS', seed: 6),
          car(7, 'Subaru Impreza', seed: 7),
          car(8, 'Mitsubishi Evo', seed: 8),
        ],
      ),
    ];
  }

  testWidgets('a finished season places the whole field', (tester) async {
    await draw(
      tester,
      state: VoteToday(
        season: season(
          status: 'finished',
          winner: car(1, 'Toyota Supra', seed: 1),
        ),
        matchups: const [],
      ),
      results: standings(),
    );

    expect(find.text('HOW IT FINISHED'), findsOneWidget);

    // Every band, and every car in every band. Thirty-one people lose
    // a 32-car season and a table that stops at the podium is a table
    // for the three who did not.
    expect(find.text('RUNNER-UP'), findsOneWidget);
    expect(find.text('LAST 4'), findsOneWidget);
    expect(find.text('LAST 8'), findsOneWidget);

    for (final name in const [
      'Mazda RX-7',
      'BMW E30 M3',
      'Nissan S15',
      'Honda Civic Type R',
      'Ford Focus RS',
      'Subaru Impreza',
      'Mitsubishi Evo',
    ]) {
      expect(find.text(name), findsOneWidget, reason: '$name is missing');
    }
  });

  testWidgets('the winner is named once, not twice', (tester) async {
    // The card at the top of the screen already has their photograph
    // on it. The table repeating the name immediately underneath reads
    // as a rendering fault rather than a result.
    await draw(
      tester,
      state: VoteToday(
        season: season(
          status: 'finished',
          winner: car(1, 'Toyota Supra', seed: 1),
        ),
        matchups: const [],
      ),
      results: standings(),
    );

    expect(find.text('Toyota Supra'), findsOneWidget);
    expect(find.text('WINNER'), findsNothing);
  });

  testWidgets('a joint band says it is joint', (tester) async {
    await draw(
      tester,
      state: VoteToday(
        season: season(
          status: 'finished',
          winner: car(1, 'Toyota Supra', seed: 1),
        ),
        matchups: const [],
      ),
      results: standings(),
    );

    // Two cars that went out in the same round never played each
    // other, so there is no honest order between them. Said out loud,
    // because somebody finding their car in a list of four would
    // otherwise read the bottom of it as last place.
    expect(find.text('2 cars, joint'), findsOneWidget);
    expect(find.text('4 cars, joint'), findsOneWidget);
  });

  testWidgets('no standings while the season is still running', (tester) async {
    await draw(tester);

    expect(find.text('HOW IT FINISHED'), findsNothing);
  });

  for (final size in const [Size(320, 568), Size(430, 932)]) {
    testWidgets('the table fits at ${size.width.toInt()}pt, big text', (
      tester,
    ) async {
      await draw(
        tester,
        size: size,
        textScale: 1.6,
        state: VoteToday(
          season: season(
            status: 'finished',
            winner: car(1, 'Toyota Supra', seed: 1),
          ),
          matchups: const [],
        ),
        results: standings(),
      );

      expect(tester.takeException(), isNull);

      // A row is a seed, a name, an owner and a chevron on one line at
      // 320 points. Measured rather than trusted: nothing may hang off
      // the side.
      for (final row in tester.widgetList<Text>(find.text('Subaru Impreza'))) {
        final rect = tester.getRect(find.byWidget(row));

        expect(rect.left, greaterThanOrEqualTo(0.0));
        expect(rect.right, lessThanOrEqualTo(size.width));
      }
    });
  }

  testWidgets('the final tab carries the full result', (tester) async {
    final base = fullBracket(settledRounds: 4);

    await drawBracket(
      tester,
      state: VoteBracket(
        season: base.season,
        subjects: base.subjects,
        matchups: base.matchups,
        standings: standings(),
      ),
    );

    await tester.tap(find.text('Final'));
    await tester.pumpAndSettle();

    expect(find.text('HOW IT FINISHED'), findsOneWidget);

    // Here there is no winner card above, so the winner does get a
    // row of their own.
    expect(find.text('WINNER'), findsOneWidget);
  });

  testWidgets('an unfinished bracket draws no table at all', (tester) async {
    await drawBracket(tester, state: fullBracket());

    await tester.tap(find.text('Final'));
    await tester.pumpAndSettle();

    expect(find.text('HOW IT FINISHED'), findsNothing);
  });

  // ── The numbers, once a matchup is done ───────────────────────────

  testWidgets('a finished matchup shows what each car got', (tester) async {
    await drawBracket(tester, state: bracket());

    // The two counts, and the turnout that says what they are. A bare
    // 30 and 11 beside two car names could be anything.
    expect(find.text('30'), findsOneWidget);
    expect(find.text('11'), findsOneWidget);
    expect(find.text('41 votes'), findsOneWidget);
  });

  testWidgets('one that has not been revealed shows nothing', (tester) async {
    final base = bracket();

    await drawBracket(
      tester,
      state: VoteBracket(
        season: base.season,
        subjects: base.subjects,
        matchups: [
          matchup(
            id: 1,
            half: 1,
            round: 1,
            slot: 1,
            a: supra,
            b: rx7,
            votesA: 30,
            votesB: 11,
          ),
        ],
      ),
    );

    // Not a zero and not a dash. A count during an open window is the
    // bandwagon this whole feature is arranged to avoid.
    expect(find.textContaining(RegExp(r'\d+ votes?')), findsNothing);
    expect(find.text('30'), findsNothing);
  });

  // ── When the home tile goes away ──────────────────────────────────

  group('the two tiles line up', () {
    // The tiles are forced to the same height, but their contents used
    // to stack from the top - so a car whose name wrapped to two lines
    // pushed its Vote button a line below the one beside it, and the
    // pair read as a mistake rather than a choice.

    testWidgets('both Vote buttons sit on the same line', (tester) async {
      await draw(
        tester,
        state: today(
          matchups: [
            matchup(
              // One name long enough to wrap in a half-width tile, one
              // short enough not to. That difference is the whole bug.
              a: car(1, 'Mercedes-Benz C63 S AMG Edition 1 Coupe'),
              b: car(2, 'Mini'),
            ),
          ],
        ),
      );

      final buttons = tester.widgetList<FilledButton>(
        find.byType(FilledButton),
      );
      expect(buttons.length, 2, reason: 'one Vote button per tile');

      final rects = find
          .byType(FilledButton)
          .evaluate()
          .map((e) => tester.getRect(find.byWidget(e.widget as Widget)))
          .toList();

      expect(rects[0].bottom, closeTo(rects[1].bottom, 0.5));
      expect(rects[0].top, closeTo(rects[1].top, 0.5));
    });

    testWidgets('they line up at a large text size too', (tester) async {
      // The size at which the wrap gets worse, on the narrowest phone.
      await draw(
        tester,
        size: const Size(320, 640),
        textScale: 1.6,
        state: today(
          matchups: [
            matchup(
              a: car(1, 'Mercedes-Benz C63 S AMG Edition 1 Coupe'),
              b: car(2, 'Mini'),
            ),
          ],
        ),
      );

      final rects = find
          .byType(FilledButton)
          .evaluate()
          .map((e) => tester.getRect(find.byWidget(e.widget as Widget)))
          .toList();

      expect(rects.length, 2);
      expect(rects[0].bottom, closeTo(rects[1].bottom, 0.5));
    });

    testWidgets('an owner on one side only does not shift it', (tester) async {
      // The other way the two sides differ: one car has an owner line
      // under its name and the other does not.
      await draw(
        tester,
        state: today(
          matchups: [
            matchup(
              a: car(1, 'Alpine', owner: 'Sam'),
              b: car(2, 'Alpine', owner: ''),
            ),
          ],
        ),
      );

      final rects = find
          .byType(FilledButton)
          .evaluate()
          .map((e) => tester.getRect(find.byWidget(e.widget as Widget)))
          .toList();

      expect(rects.length, 2);
      expect(rects[0].bottom, closeTo(rects[1].bottom, 0.5));
    });
  });

  group('a finished season stops being news', () {
    final ended = DateTime(2026, 12, 27);

    test('the week after the final it is still worth a line', () {
      final done = season(status: 'finished', endsOn: '2026-12-27');

      expect(done.staleOn(ended), isFalse);
      expect(done.staleOn(ended.add(const Duration(days: 7))), isFalse);
    });

    test('after that it is last year\'s news', () {
      final done = season(status: 'finished', endsOn: '2026-12-27');

      expect(done.staleOn(ended.add(const Duration(days: 8))), isTrue);

      // The case this exists for: a season runs about three weeks a
      // year, so without a cut-off the home screen carries the same
      // winner for the other forty-nine.
      expect(done.staleOn(DateTime(2027, 11, 1)), isTrue);
    });

    test('a live season is never stale, however long it runs', () {
      expect(
        season(status: 'running', endsOn: '2026-01-01').staleOn(ended),
        isFalse,
      );
      expect(season(status: 'entries', endsOn: null).staleOn(ended), isFalse);
    });

    test('a finished season with no date at all is stale', () {
      // Nothing to measure and nothing to say. Showing it forever is
      // the worse of the two guesses.
      expect(season(status: 'finished').staleOn(ended), isTrue);
    });

    test('the end date is read off the payload', () {
      final parsed = VoteSeason.fromMap(const {
        'id': 1,
        'title': 'x',
        'status': 'finished',
        'size': 32,
        'starts_on': '2026-12-10',
        'ends_on': '2026-12-27',
      });

      expect(parsed.endsOn, '2026-12-27');
    });
  });

  // ── The rules ─────────────────────────────────────────────────────

  testWidgets('the question mark explains the game', (tester) async {
    await draw(tester);

    await tester.tap(find.byTooltip('How it works'));
    await tester.pumpAndSettle();

    expect(find.text('HOW THE CAR VOTE WORKS'), findsOneWidget);

    // The three things nobody can guess from two cars and a button.
    expect(find.text('A vote cannot be changed'), findsOneWidget);
    expect(find.text('The count is hidden until 8pm'), findsOneWidget);
    expect(find.text('Two votes a day'), findsOneWidget);

    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();

    expect(find.text('HOW THE CAR VOTE WORKS'), findsNothing);
  });

  testWidgets('and it is offered once, unasked, on a first visit', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});

    await draw(tester, showRules: true);
    await tester.pumpAndSettle();

    expect(find.text('HOW THE CAR VOTE WORKS'), findsOneWidget);
  });

  testWidgets('but not to somebody who has already read it', (tester) async {
    SharedPreferences.setMockInitialValues({
      'dl_coach_car_vote_rules_v1': true,
    });

    await draw(tester, showRules: true);
    await tester.pumpAndSettle();

    expect(find.text('HOW THE CAR VOTE WORKS'), findsNothing);
  });

  // ── Haptics ───────────────────────────────────────────────────────

  testWidgets('voting is felt as well as seen', (tester) async {
    final felt = <String>[];

    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          felt.add('${call.arguments}');
        }

        return null;
      },
    );

    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await draw(
      tester,
      state: today(
        matchups: [matchup(id: 1, a: supra, b: rx7)],
      ),
    );

    await tester.tap(find.widgetWithText(FilledButton, 'Vote').first);
    await tester.pumpAndSettle();

    // The sheet opening is the first thing anybody feels on this
    // screen, and it is the moment the tap registered.
    expect(felt, isNotEmpty);
  });

  // ── The model ─────────────────────────────────────────────────────

  test('a car with no year or variant has no subtitle junk', () {
    const bare = VoteSubject(
      id: 1,
      garageId: 2,
      name: 'Mini',
      variant: '',
      year: '',
      photo: '',
      owner: '',
    );

    expect(bare.subtitle, '');
  });

  test('share is a half when nobody has voted', () {
    final m = matchup(a: supra, b: rx7, revealed: true);

    // Not zero, and not a divide by zero. The bar sits in the middle,
    // which is the honest picture of nothing having happened.
    expect(m.shareA, 0.5);
  });

  test('a tie is only a tie once it is revealed', () {
    expect(matchup(a: supra, b: rx7, votesA: 0, votesB: 0).isTie, isFalse);
    expect(
      matchup(a: supra, b: rx7, revealed: true, votesA: 3, votesB: 3).isTie,
      isTrue,
    );
  });

  test(
    'a season taking entries from somebody already in cannot be entered',
    () {
      final entered = season(
        status: 'entries',
        entriesOpen: true,
        mine: const VoteEntry(id: 1, garageId: 2, status: 'pending'),
      );

      expect(entered.canEnter, isFalse);

      final out = season(
        status: 'entries',
        entriesOpen: true,
        mine: const VoteEntry(id: 1, garageId: 2, status: 'withdrawn'),
      );

      expect(out.canEnter, isTrue);
    },
  );

  test('open counts only matchups still to be voted on', () {
    final state = VoteToday(
      season: season(),
      matchups: [
        matchup(id: 1, a: supra, b: rx7),
        matchup(id: 2, a: e30, b: gti, myVote: e30.id),
        matchup(id: 3, a: supra, b: gti, status: 'closed'),
      ],
    );

    expect(state.open.length, 1);
    expect(state.needsAttention, isTrue);
  });

  test('rounds come back in order, grouped', () {
    final rounds = bracket().rounds(1);

    expect(rounds.length, 4);
    expect(rounds.first.first.round, 1);
    expect(rounds.last.first.round, 4);
  });

  test('the bracket finds its final', () {
    expect(bracket().finalMatchup?.id, 31);
  });

  // ── Photo seasons ─────────────────────────────────────────────────
  //
  // The same bracket, voted on the same way, with photographs in it
  // instead of cars. So almost everything below is about WORDING and
  // about where a tap goes, because nothing else is meant to differ -
  // and a difference anywhere else is the mess this was built to
  // avoid.

  group('photo seasons', () {
    test('the nouns come from one place', () {
      expect(VoteWords.cars.one, 'car');
      expect(VoteWords.cars.many, 'cars');
      expect(VoteWords.photos.one, 'photo');
      expect(VoteWords.photos.many, 'photos');
      expect(VoteWords.photos.oneUpper, 'Photo');
      expect(VoteWords.photos.which, 'Which photo?');
      expect(VoteWords.photos.joint(3), '3 photos, joint');
      expect(VoteWords.cars.joint(3), '3 cars, joint');
    });

    test('an unknown kind is a car season', () {
      expect(VoteWords.of(null).isPhotos, isFalse);
      expect(VoteWords.of('').isPhotos, isFalse);
      expect(VoteWords.of('banana').isPhotos, isFalse);
      expect(VoteWords.of('post').isPhotos, isTrue);
    });

    test('a season carries its kind through', () {
      final s = VoteSeason.fromMap(const {
        'id': 1,
        'title': 'Photo of the Year',
        'kind': 'post',
        'status': 'running',
        'size': 32,
      });

      expect(s.isPhotoSeason, isTrue);
      expect(s.words.one, 'photo');
    });

    test('a season from before the column is a car season', () {
      final s = VoteSeason.fromMap(const {
        'id': 1,
        'title': 'Car of the Year',
        'status': 'running',
        'size': 32,
      });

      expect(s.isPhotoSeason, isFalse);
      expect(s.words.one, 'car');
    });

    test('an entry says which it is, and where it goes', () {
      final subject = VoteSubject.fromMap(const {
        'id': 11,
        'kind': 'post',
        'garage_id': 0,
        'post_id': 701,
        'media_id': 801,
        'name': 'Golden hour at Goodwood',
        'variant': '',
        'year': '',
        'photo': '',
        'owner': 'Dana',
        'seed': 3,
      });

      expect(subject.isPhoto, isTrue);
      expect(subject.postId, 701);
      expect(subject.mediaId, 801);
      expect(subject.opens, isTrue);

      // The card is a photograph, so there is nothing for a car's
      // subtitle to say.
      expect(subject.subtitle, '');
    });

    test('a car entry is unchanged by any of it', () {
      final subject = VoteSubject.fromMap(const {
        'id': 12,
        'garage_id': 900,
        'name': 'Toyota Supra',
        'variant': 'GR',
        'year': '2019',
        'photo': '',
        'owner': 'Sam',
      });

      expect(subject.isPhoto, isFalse);
      expect(subject.garageId, 900);
      expect(subject.opens, isTrue);
      expect(subject.subtitle, '2019 · GR');
    });

    test('an entry whose target has gone is not tappable', () {
      const orphanPhoto = VoteSubject(
        id: 1,
        kind: 'post',
        name: 'A photo',
        variant: '',
        year: '',
        photo: '',
        owner: '',
      );

      const orphanCar = VoteSubject(
        id: 2,
        name: 'A car',
        variant: '',
        year: '',
        photo: '',
        owner: '',
      );

      expect(orphanPhoto.opens, isFalse);
      expect(orphanCar.opens, isFalse);
    });

    test('only a complete option can be entered', () {
      expect(
        const VoteOption(kind: 'post', postId: 701, mediaId: 801).isEnterable,
        isTrue,
      );

      // A post with no still image on it: the server will not take it
      // and the sheet should not offer it.
      expect(const VoteOption(kind: 'post', postId: 701).isEnterable, isFalse);

      expect(const VoteOption(kind: 'car', garageId: 9).isEnterable, isTrue);
      expect(const VoteOption(kind: 'car').isEnterable, isFalse);
    });

    testWidgets('the screen calls them photos', (tester) async {
      await draw(
        tester,
        state: today(
          with_: season(kind: 'post'),
          matchups: [
            matchup(
              id: 1,
              half: 1,
              a: photo(101, 'Golden hour', seed: 1),
              b: photo(102, 'Paddock', seed: 32),
            ),
          ],
        ),
      );

      expect(find.text('Photo vote'), findsOneWidget);
      expect(find.text('Car vote'), findsNothing);
      expect(
        find.textContaining('Tap a photo to see it properly'),
        findsOneWidget,
      );
    });

    testWidgets('and a car season still calls them cars', (tester) async {
      await draw(tester);

      expect(find.text('Car vote'), findsOneWidget);
      expect(find.text('Photo vote'), findsNothing);
      expect(find.textContaining('Tap a car to look round it'), findsWidgets);
    });

    testWidgets('the entry card asks for a photo', (tester) async {
      await draw(
        tester,
        state: today(
          with_: season(
            kind: 'post',
            status: 'entries',
            entriesOpen: true,
            entries: 12,
          ),
          matchups: const [],
        ),
      );

      // DlHeading renders uppercase.
      expect(find.text('ENTER YOUR PHOTO'), findsOneWidget);
      expect(find.text('Enter a photo'), findsOneWidget);
      expect(find.textContaining('One photo each'), findsOneWidget);
      expect(find.textContaining('One car each'), findsNothing);
    });

    testWidgets('the rules are about photos', (tester) async {
      SharedPreferences.setMockInitialValues({});

      await draw(
        tester,
        state: today(
          with_: season(kind: 'post'),
          matchups: [
            matchup(
              id: 1,
              a: photo(101, 'Golden hour', seed: 1),
              b: photo(102, 'Paddock', seed: 32),
            ),
          ],
        ),
      );

      await tester.tap(find.byIcon(Icons.help_outline));
      await tester.pumpAndSettle();

      // DlHeading renders uppercase.
      expect(find.text('HOW THE PHOTO VOTE WORKS'), findsOneWidget);
      expect(find.text('One photo each'), findsOneWidget);
      expect(find.text('Last photo standing'), findsOneWidget);
      expect(find.text('One car each'), findsNothing);
    });

    testWidgets('the standings say photos, joint', (tester) async {
      await draw(
        tester,
        state: today(
          with_: season(status: 'finished', kind: 'post'),
        ),
        results: [
          VoteStanding(label: 'Winner', subjects: [photo(101, 'Golden hour')]),
          VoteStanding(label: 'Runner-up', subjects: [photo(102, 'Paddock')]),
          VoteStanding(
            label: 'Last 4',
            subjects: [photo(103, 'Dusk'), photo(104, 'Pit lane')],
          ),
        ],
      );

      expect(find.text('2 photos, joint'), findsOneWidget);
      expect(find.text('2 cars, joint'), findsNothing);
    });

    testWidgets('tapping a photo opens its post, not a vehicle page', (
      tester,
    ) async {
      final pushed = <String>[];

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          onGenerateRoute: (settings) {
            pushed.add(settings.name ?? '');

            return MaterialPageRoute(
              builder: (_) => CarVoteScreen(
                initialToday: today(
                  with_: season(kind: 'post'),
                  matchups: [
                    matchup(
                      id: 1,
                      a: photo(101, 'Golden hour', seed: 1),
                      b: photo(102, 'Paddock', seed: 32),
                      status: 'closed',
                    ),
                  ],
                ),
                showRules: false,
              ),
              settings: settings,
            );
          },
        ),
      );

      await tester.pumpAndSettle();

      await tester.tap(find.text('Golden hour'));
      await tester.pumpAndSettle();

      expect(pushed.contains('/post-detail'), isTrue);
    });
  });
}
