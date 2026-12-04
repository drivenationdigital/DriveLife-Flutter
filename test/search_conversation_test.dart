import 'package:drivelife/api/search_api.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/screens/search/ask_results_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// That the conversation says only true things while it waits.
///
/// ── THE RISK THIS GUARDS ────────────────────────────────────────────
///
/// A progress line is the easiest thing in an app to fake and the
/// hardest to notice is fake. "Searching events" on a question that
/// never touched events looks identical to the honest version until
/// somebody checks - and once one line is theatre, nothing else the
/// screen says can be trusted either. So the wording is a pure
/// function of what has actually come back, and it is pinned here.
void main() {
  // flutter_secure_storage has no implementation under flutter test, and
  // both the theme and the search client read from it on startup. Left
  // alone the channel throws MissingPluginException out of a future
  // nobody in the test is awaiting, which lands on whichever test
  // happens to be pumping at the time. Answering null is what a signed
  // out device looks like, which is the case worth testing anyway.
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (call) async => null,
        );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          null,
        );
  });

  /// Waits for the turn in flight to finish, then returns.
  ///
  /// pump(Duration) moves the test clock, which is enough for a timer
  /// but not for a platform channel or an http response - those need a
  /// real event loop, and runAsync is the only thing that gives one. A
  /// loop of plain pumps leaves the first turn mid-flight forever, and
  /// a follow-up test built on that passes while asserting nothing,
  /// because a composer disabled mid-search swallows enterText.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();

      final fields = find.byType(TextField).evaluate();

      if (fields.isNotEmpty &&
          (tester.widget<TextField>(find.byType(TextField)).enabled ?? true)) {
        return;
      }
    }

    fail('the turn never finished, so the composer never came back');
  }

  Widget harness(Widget child, {bool dark = false}) {
    final theme = ThemeProvider();

    if (dark) {
      theme.toggleTheme();
    }

    return ChangeNotifierProvider<ThemeProvider>.value(
      value: theme,
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: Padding(padding: const EdgeInsets.all(20), child: child),
          ),
        ),
      ),
    );
  }

  SearchIntent intent({
    List<String> kinds = const ['events'],
    List<String> labels = const ['Events'],
    String source = 'words',
    bool inherited = false,
    DateTime? from,
    DateTime? to,
  }) => SearchIntent(
    kinds: kinds,
    terms: 'anything',
    timeframe: '',
    source: source,
    labels: labels,
    inherited: inherited,
    from: from,
    to: to,
  );

  group('what it says while it waits', () {
    test('before the parse lands it claims nothing', () {
      // The honest line for "I do not know yet". Naming a kind here
      // would be inventing one.
      const turn = SearchTurn(question: 'events this weekend');

      expect(SearchThinking.lineFor(turn), 'Reading your question');
    });

    test('once the parse lands it names the real kinds', () {
      final turn = const SearchTurn(question: 'x').copyWith(
        stage: SearchStage.searching,
        reading: intent(),
      );

      expect(SearchThinking.lineFor(turn), 'Searching events');
    });

    test('two kinds read as a sentence', () {
      final turn = const SearchTurn(question: 'x').copyWith(
        stage: SearchStage.searching,
        reading: intent(
          kinds: ['vehicles', 'photos'],
          labels: ['Vehicles', 'Photos'],
        ),
      );

      expect(SearchThinking.lineFor(turn), 'Searching vehicles and photos');
    });

    test('three use commas and an and', () {
      final turn = const SearchTurn(question: 'x').copyWith(
        stage: SearchStage.searching,
        reading: intent(
          kinds: ['vehicles', 'users', 'clubs'],
          labels: ['Vehicles', 'People', 'Clubs'],
        ),
      );

      expect(
        SearchThinking.lineFor(turn),
        'Searching vehicles, people and clubs',
      );
    });

    test('a question the words could not route stays generic', () {
      // Parse returned null. It is still searching, it just cannot
      // say what for - and saying nothing is the only honest option.
      final turn = const SearchTurn(question: 'x').copyWith(
        stage: SearchStage.searching,
      );

      expect(SearchThinking.lineFor(turn), 'Reading your question');
    });

    testWidgets('and it shows the dates as soon as it knows them', (
      tester,
    ) async {
      // The most useful thing to surface early: a question about "the
      // 28th" that resolved to the wrong year is obvious here and
      // invisible in a list of results.
      final turn = const SearchTurn(question: 'events 28th december')
          .copyWith(
            stage: SearchStage.searching,
            reading: intent(
              from: DateTime(2026, 12, 28),
              to: DateTime(2026, 12, 28),
            ),
          );

      await tester.pumpWidget(harness(SearchThinking(turn: turn)));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Searching events'), findsOneWidget);
      expect(find.text('Mon 28 Dec'), findsOneWidget);
    });

    testWidgets('the waiting state does not overflow or throw', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(640, 1136);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        harness(
          SearchThinking(
            turn: const SearchTurn(question: 'x').copyWith(
              stage: SearchStage.searching,
              reading: intent(
                kinds: ['vehicles', 'users', 'events', 'venues'],
                labels: ['Vehicles', 'People', 'Events', 'Venues'],
                from: DateTime(2026, 12, 5),
                to: DateTime(2026, 12, 6),
              ),
            ),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 600));

      expect(tester.takeException(), isNull);
    });
  });

  group('what a follow-up carries forward', () {
    SearchTurn answered(SearchIntent i) => const SearchTurn(question: 'x')
        .copyWith(
          stage: SearchStage.done,
          outcome: SearchOutcome.ok(query: 'x', groups: [], intent: i),
        );

    test('a narrow answer passes its kinds on', () {
      expect(answered(intent()).contextKinds, ['events']);
    });

    test('a turn still loading passes on what it has read', () {
      final turn = const SearchTurn(question: 'x').copyWith(
        stage: SearchStage.searching,
        reading: intent(kinds: ['venues'], labels: ['Venues']),
      );

      expect(turn.contextKinds, ['venues']);
    });

    // ── A SEARCH THAT LOOKED EVERYWHERE TEACHES NOTHING ─────────────
    //
    // Inheriting it would make every follow-up look everywhere too,
    // which is how a conversation gets slower the longer it runs.
    test('a fallback passes nothing on', () {
      expect(answered(intent(source: 'fallback')).contextKinds, isEmpty);
    });

    test('nor does a search across many kinds', () {
      expect(
        answered(
          intent(kinds: ['vehicles', 'users', 'events', 'venues']),
        ).contextKinds,
        isEmpty,
      );
    });

    test('a turn with nothing back yet passes nothing on', () {
      expect(const SearchTurn(question: 'x').contextKinds, isEmpty);
    });
  });

  group('the intent reports an inherited reading', () {
    test('read from the server', () {
      final i = SearchIntent.fromMap({
        'kinds': ['events'],
        'labels': ['Events'],
        'inherited': true,
        'source': 'words',
      });

      expect(i.inherited, isTrue);
      expect(i.labels, ['Events']);
    });

    test('and defaults to false rather than true', () {
      // Claiming a question carried on when it did not would explain
      // a result by something that never happened.
      expect(SearchIntent.fromMap({}).inherited, isFalse);
      expect(SearchIntent.fromMap({'inherited': 'yes'}).inherited, isFalse);
    });
  });

  group('it says when a follow-up carried something forward', () {
    testWidgets('naming what it stayed in', (tester) async {
      await tester.pumpWidget(
        harness(
          SearchExplainer(
            outcome: SearchOutcome.ok(
              query: 'what about in scotland',
              groups: [
                SearchGroup(
                  kind: 'events',
                  label: 'Events',
                  items: [SearchHit.fromMap(const {'id': 1})],
                ),
              ],
              intent: intent(inherited: true),
            ),
          ),
        ),
      );

      expect(
        find.textContaining('Carried on from your last question'),
        findsOneWidget,
      );
      expect(find.textContaining('still in events'), findsOneWidget);
    });

    testWidgets('and stays quiet when it did not', (tester) async {
      await tester.pumpWidget(
        harness(
          SearchExplainer(
            outcome: SearchOutcome.ok(
              query: 'events this weekend',
              groups: [
                SearchGroup(
                  kind: 'events',
                  label: 'Events',
                  items: [SearchHit.fromMap(const {'id': 1})],
                ),
              ],
              intent: intent(),
            ),
          ),
        ),
      );

      expect(find.textContaining('Carried on from'), findsNothing);
    });
  });

  group('every answer state survives being a list item', () {
    // ── THE CRASH THIS GUARDS ───────────────────────────────────────
    //
    // The thread is a ListView, so each turn is laid out with
    // UNBOUNDED height. Anything scrollable in there has no bounded
    // axis to scroll along, which is not a layout quirk - it is
    // "Vertical viewport was given unbounded height" and the screen
    // is gone.
    //
    // These states were written as whole pages, where a ListView was
    // the right answer. Moving them into a thread made it a crash on
    // any search that found nothing or failed. Pumping them in the
    // real nesting is the only way this shows up.
    Widget inThread(Widget child) {
      final theme = ThemeProvider();

      return ChangeNotifierProvider<ThemeProvider>.value(
        value: theme,
        child: MaterialApp(
          home: Scaffold(
            body: ListView(
              padding: const EdgeInsets.all(20),
              children: [child],
            ),
          ),
        ),
      );
    }

    testWidgets('found nothing', (tester) async {
      await tester.pumpWidget(
        inThread(
          SearchNothing(
            outcome: SearchOutcome.ok(
              query: 'kesh something',
              groups: const [],
              intent: intent(),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.text('Nothing found'), findsOneWidget);
    });

    testWidgets('found nothing, with no words to report', (tester) async {
      await tester.pumpWidget(
        inThread(
          const SearchNothing(
            outcome: SearchOutcome.ok(
              query: 'the and of',
              groups: [],
              intent: null,
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.textContaining('all common words'), findsOneWidget);
    });

    testWidgets('found nothing on a date', (tester) async {
      await tester.pumpWidget(
        inThread(
          SearchNothing(
            outcome: SearchOutcome.ok(
              query: 'events 28th december',
              groups: const [],
              intent: intent(
                from: DateTime(2026, 12, 28),
                to: DateTime(2026, 12, 28),
              ),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.textContaining('Mon 28 Dec'), findsOneWidget);
    });

    for (final failure in SearchFailure.values) {
      testWidgets('failed: ${failure.name}', (tester) async {
        var retried = false;

        await tester.pumpWidget(
          inThread(
            SearchProblem(
              failure: failure,
              onRetry: () => retried = true,
            ),
          ),
        );

        expect(tester.takeException(), isNull);

        await tester.tap(find.text('Try again'));

        expect(retried, isTrue, reason: 'retry must re-run the question');
      });
    }

    testWidgets('a thinking turn', (tester) async {
      await tester.pumpWidget(
        inThread(
          SearchThinking(
            turn: const SearchTurn(question: 'x').copyWith(
              stage: SearchStage.searching,
              reading: intent(),
            ),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 300));

      expect(tester.takeException(), isNull);
    });

    testWidgets('and a full answer with results', (tester) async {
      await tester.pumpWidget(
        inThread(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SearchExplainer(
                outcome: SearchOutcome.ok(
                  query: 'golf gti',
                  groups: [
                    SearchGroup(
                      kind: 'vehicles',
                      label: 'Vehicles',
                      items: [
                        SearchHit.fromMap(const {'id': 1, 'title': 'A'}),
                        SearchHit.fromMap(const {'id': 2, 'title': 'B'}),
                      ],
                    ),
                  ],
                  intent: intent(),
                ),
              ),
              SearchGroupHeading(
                group: SearchGroup(
                  kind: 'vehicles',
                  label: 'Vehicles',
                  items: const [],
                ),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: SearchResultTile(
                      kind: 'vehicles',
                      hit: SearchHit.fromMap(const {'id': 1, 'title': 'A'}),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SearchResultTile(
                      kind: 'vehicles',
                      hit: SearchHit.fromMap(const {'id': 2, 'title': 'B'}),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );

      expect(tester.takeException(), isNull);
    });
  });

  group('the real screen, end to end', () {
    // ── THE ONE TEST THAT PUMPS THE WHOLE THING ─────────────────────
    //
    // Everything above checks a piece in isolation, which is how a
    // crash in the ASSEMBLY of those pieces got through. There is no
    // network here, so SearchAPI fails and the screen takes its
    // offline path - which exercises the thread, a turn, the failure
    // state and the composer together.
    testWidgets('asks on open and survives having no network', (
      tester,
    ) async {
      await tester.pumpWidget(
        ChangeNotifierProvider<ThemeProvider>.value(
          value: ThemeProvider(),
          child: const MaterialApp(
            home: AskResultsScreen(question: 'events this weekend'),
          ),
        ),
      );

      // The question is on screen before any answer is.
      expect(find.text('events this weekend'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Let both calls fail and the turn settle.
      await settle(tester);

      expect(tester.takeException(), isNull);

      // Still there, with somewhere to type the next one.
      expect(find.text('events this weekend'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
    });

    testWidgets('the composer invites another question, not a follow-up', (
      tester,
    ) async {
      await tester.pumpWidget(
        ChangeNotifierProvider<ThemeProvider>.value(
          value: ThemeProvider(),
          child: const MaterialApp(
            home: AskResultsScreen(question: 'golf gti'),
          ),
        ),
      );

      // "Ask a follow-up" reads as a rule: that the next thing you
      // type has to be about the last answer. It does not - the box
      // takes any question, and carrying context forward is something
      // the screen does quietly when it helps.
      expect(find.text('Searching...'), findsOneWidget);

      await settle(tester);

      expect(find.text('Ask another question'), findsOneWidget);
      expect(find.textContaining('follow-up'), findsNothing);
    });

    testWidgets('the composer will not send an empty question', (
      tester,
    ) async {
      await tester.pumpWidget(
        ChangeNotifierProvider<ThemeProvider>.value(
          value: ThemeProvider(),
          child: const MaterialApp(
            home: AskResultsScreen(question: 'golf gti'),
          ),
        ),
      );

      await settle(tester);

      // One turn so far, and a composer that is actually accepting
      // input - a disabled field would pass every assertion below
      // without the screen doing anything.
      expect(find.byType(SearchQuestionBubble), findsOneWidget);
      expect(tester.widget<TextField>(find.byType(TextField)).enabled, isTrue);

      await tester.enterText(find.byType(TextField), '   ');
      await tester.pump();

      // A send button that does nothing teaches people not to trust
      // buttons, so it is not live for whitespace.
      final send = tester.widget<InkWell>(
        find.descendant(
          of: find.byType(ValueListenableBuilder<TextEditingValue>),
          matching: find.byType(InkWell),
        ),
      );

      expect(send.onTap, isNull);
      expect(find.byType(SearchQuestionBubble), findsOneWidget);

      // The same button with real words in the field does have a tap,
      // which is what makes the null above mean "whitespace".
      await tester.enterText(find.byType(TextField), 'golf gti in kent');
      await tester.pump();

      expect(
        tester
            .widget<InkWell>(
              find.descendant(
                of: find.byType(ValueListenableBuilder<TextEditingValue>),
                matching: find.byType(InkWell),
              ),
            )
            .onTap,
        isNotNull,
      );
    });

    testWidgets('the answer landing does not scroll the thread away', (
      tester,
    ) async {
      // ── WHY THIS MATTERS MORE THAN IT LOOKS ───────────────────────
      //
      // The moment results appear is the one moment somebody is
      // definitely reading. Jumping to the bottom then takes the
      // screen away from them - and with twenty-four results per
      // kind, "the bottom" is the last tile of the last group, a long
      // way past the answer they asked for.
      //
      // A short viewport so two turns are more than fits: on a full
      // 800pt screen the thread does not scroll at all and this would
      // pass without testing anything.
      tester.view.physicalSize = const Size(380 * 3, 420 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ChangeNotifierProvider<ThemeProvider>.value(
          value: ThemeProvider(),
          child: const MaterialApp(
            home: AskResultsScreen(question: 'events this weekend'),
          ),
        ),
      );

      await settle(tester);

      await tester.enterText(find.byType(TextField), 'what about in scotland');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
      await tester.pump();

      // The scroll that brings a newly asked question into view is
      // still wanted - it runs while the turn is loading.
      await tester.pump(const Duration(milliseconds: 400));

      final list = find.byType(Scrollable).first;
      final before = tester.state<ScrollableState>(list).position.pixels;

      // Now let the answer arrive, and then give any scroll animation
      // the time it would need to run. pump() with no duration does
      // not advance the clock, so without this the offset is read
      // before an animate-to-bottom has moved at all - and the test
      // passes whether the scroll is there or not.
      await settle(tester);
      await tester.pump(const Duration(milliseconds: 600));

      expect(
        tester.state<ScrollableState>(list).position.pixels,
        before,
        reason: 'the answer landing moved the thread under the reader',
      );

      // And the question it answers is still on screen, which is the
      // thing the offset is a proxy for.
      expect(find.text('what about in scotland'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a follow-up adds a turn rather than replacing one', (
      tester,
    ) async {
      await tester.pumpWidget(
        ChangeNotifierProvider<ThemeProvider>.value(
          value: ThemeProvider(),
          child: const MaterialApp(
            home: AskResultsScreen(question: 'events this weekend'),
          ),
        ),
      );

      await settle(tester);

      await tester.enterText(find.byType(TextField), 'what about in scotland');
      await tester.pump();
      await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
      await tester.pump();

      expect(find.byType(SearchQuestionBubble), findsNWidgets(2));
      expect(find.text('what about in scotland'), findsOneWidget);

      await settle(tester);

      expect(tester.takeException(), isNull);

      // Both questions stay on screen. Losing the first one is losing
      // the thread.
      expect(find.text('events this weekend'), findsOneWidget);
      expect(find.text('what about in scotland'), findsOneWidget);
    });
  });

  group('the question bubble', () {
    testWidgets('shows what was asked', (tester) async {
      await tester.pumpWidget(
        harness(
          const SearchQuestionBubble(question: 'events happening 28th dec'),
        ),
      );

      expect(find.text('events happening 28th dec'), findsOneWidget);
    });

    testWidgets('a very long question wraps rather than overflowing', (
      tester,
    ) async {
      await tester.pumpWidget(
        harness(
          const SearchQuestionBubble(
            question:
                'are there any supercar events or track days happening '
                'anywhere near manchester on the 28th of december this '
                'year or the weekend after',
          ),
        ),
      );

      expect(tester.takeException(), isNull);
    });
  });

  group('the reveal', () {
    testWidgets('ends fully visible', (tester) async {
      await tester.pumpWidget(
        harness(const SearchReveal(step: 0, child: Text('here'))),
      );

      await tester.pumpAndSettle();

      final opacity = tester.widget<Opacity>(find.byType(Opacity).first);

      expect(opacity.opacity, 1.0);
      expect(find.text('here'), findsOneWidget);
    });

    testWidgets('a late step still arrives', (tester) async {
      // Capped at half a second: the tenth group arriving two seconds
      // late is not drama, it is a slow app.
      await tester.pumpWidget(
        harness(const SearchReveal(step: 40, child: Text('late'))),
      );

      await tester.pump(const Duration(milliseconds: 900));
      await tester.pumpAndSettle();

      expect(
        tester.widget<Opacity>(find.byType(Opacity).first).opacity,
        1.0,
      );
    });
  });

  group('the skeleton', () {
    testWidgets('draws without throwing, light and dark', (tester) async {
      for (final dark in [false, true]) {
        await tester.pumpWidget(
          harness(const SearchSkeleton(), dark: dark),
        );

        await tester.pump(const Duration(milliseconds: 500));

        expect(tester.takeException(), isNull);
      }
    });
  });
}
