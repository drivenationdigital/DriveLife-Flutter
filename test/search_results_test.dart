import 'package:drivelife/api/search_api.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/screens/search/ask_results_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// That the results screen explains itself, correctly and without
/// overflowing.
///
/// The explanation is the point of this screen: a search box taking a
/// whole sentence answers a narrower question than the one asked, and
/// saying which words it used is what makes an unexpected result
/// actionable. A wrong or missing explanation is worse than none,
/// because it sends somebody looking for a bug that is not there.
void main() {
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
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: child,
            ),
          ),
        ),
      ),
    );
  }

  SearchIntent intent({
    List<String> keywords = const ['gt3'],
    String joiner = 'AND',
    String source = 'ai',
    DateTime? from,
    DateTime? to,
    String terms = 'GT3',
    String place = '',
    double radius = 0,
  }) => SearchIntent(
    kinds: const ['vehicles'],
    terms: terms,
    timeframe: from != null ? 'this_weekend' : '',
    source: source,
    keywords: keywords,
    joiner: joiner,
    from: from,
    to: to,
    place: place,
    radius: radius,
  );

  SearchGroup someGroup({
    String kind = 'vehicles',
    String label = 'Vehicles',
    int count = 2,
    bool relaxed = false,
    bool further = false,
  }) => SearchGroup(
    kind: kind,
    label: label,
    relaxed: relaxed,
    further: further,
    items: [
      for (var i = 0; i < count; i++)
        SearchHit.fromMap({'id': i + 1, 'title': 'Thing ${i + 1}'}),
    ],
  );

  group('the date range', () {
    test('one day is named once', () {
      expect(
        searchDateRange(DateTime(2026, 12, 5), DateTime(2026, 12, 5)),
        'Sat 5 Dec',
      );
    });

    test('a weekend names the month once', () {
      // "Sat 5 - Sun 6 Dec", not "Sat 5 Dec - Sun 6 Dec". The month
      // repeated reads as two separate dates rather than a range.
      expect(
        searchDateRange(DateTime(2026, 12, 5), DateTime(2026, 12, 6)),
        'Sat 5 - Sun 6 Dec',
      );
    });

    test('a range crossing a month names both', () {
      expect(
        searchDateRange(DateTime(2026, 11, 30), DateTime(2026, 12, 6)),
        'Mon 30 Nov - Sun 6 Dec',
      );
    });
  });

  group('what was dropped', () {
    test('filler words are reported as dropped', () {
      final i = intent(keywords: ['gt3']);

      expect(i.droppedAnything('photos of GT3s'), isTrue);
    });

    test('a plural is NOT reported as dropped', () {
      // The server trims a trailing "s", so "GT3s" arrives back as
      // "gt3". Calling that a dropped word would be a lie that sends
      // somebody hunting for a bug.
      final i = intent(keywords: ['gt3']);

      expect(i.droppedAnything('GT3s'), isFalse);
      expect(i.droppedAnything('gt3'), isFalse);
    });

    test('nothing dropped when every word survived', () {
      final i = intent(keywords: ['golf', 'gti']);

      expect(i.droppedAnything('golf gti'), isFalse);
    });
  });

  group('the searched-for chips', () {
    testWidgets('names the words it used', (tester) async {
      await tester.pumpWidget(harness(SearchedFor(intent: intent())));

      expect(find.text('Searched for'), findsOneWidget);
      expect(find.text('gt3'), findsOneWidget);
    });

    testWidgets('says "any of" when the words were ORed', (tester) async {
      // OR means nothing distinctive survived. Saying "searched for"
      // would imply all of them were required, which is the opposite
      // of what happened.
      await tester.pumpWidget(
        harness(
          SearchedFor(
            intent: intent(keywords: ['car', 'event'], joiner: 'OR'),
          ),
        ),
      );

      expect(find.text('Matching any of'), findsOneWidget);
      expect(find.text('Searched for'), findsNothing);
    });

    testWidgets('a single ORed word still reads as searched for', (
      tester,
    ) async {
      // "Matching any of" one thing is nonsense.
      await tester.pumpWidget(
        harness(SearchedFor(intent: intent(keywords: ['car'], joiner: 'OR'))),
      );

      expect(find.text('Searched for'), findsOneWidget);
    });
  });

  group('the explainer', () {
    SearchOutcome outcome({
      SearchIntent? withIntent,
      List<SearchGroup>? groups,
      String query = 'photos of GT3s',
    }) => SearchOutcome.ok(
      query: query,
      groups: groups ?? [someGroup()],
      intent: withIntent ?? intent(),
    );

    testWidgets('counts the results and pluralises', (tester) async {
      await tester.pumpWidget(
        harness(SearchExplainer(outcome: outcome())),
      );

      expect(find.text('2 results'), findsOneWidget);
    });

    testWidgets('one result is not "1 results"', (tester) async {
      await tester.pumpWidget(
        harness(
          SearchExplainer(outcome: outcome(groups: [someGroup(count: 1)])),
        ),
      );

      expect(find.text('1 result'), findsOneWidget);
    });

    testWidgets('says a word was ignored when one was', (tester) async {
      await tester.pumpWidget(
        harness(SearchExplainer(outcome: outcome())),
      );

      expect(find.textContaining('Common words were ignored'), findsOneWidget);
    });

    testWidgets('stays quiet when nothing was ignored', (tester) async {
      // "Nothing ignored" is not news, and a screen that explains
      // itself when there is nothing to explain is just noise.
      await tester.pumpWidget(
        harness(
          SearchExplainer(
            outcome: outcome(
              query: 'golf gti',
              withIntent: intent(keywords: ['golf', 'gti']),
            ),
          ),
        ),
      );

      expect(find.textContaining('Common words were ignored'), findsNothing);
    });

    testWidgets('names the dates when the question had any', (tester) async {
      await tester.pumpWidget(
        harness(
          SearchExplainer(
            outcome: outcome(
              withIntent: intent(
                from: DateTime(2026, 12, 5),
                to: DateTime(2026, 12, 6),
              ),
            ),
          ),
        ),
      );

      expect(find.text('Sat 5 - Sun 6 Dec'), findsOneWidget);
    });

    testWidgets('no dates means no date line', (tester) async {
      await tester.pumpWidget(
        harness(SearchExplainer(outcome: outcome())),
      );

      expect(find.byIcon(Icons.event_rounded), findsNothing);
    });

    testWidgets('admits when it searched everything', (tester) async {
      // The fallback has no idea which kind was meant, so it searches
      // all five. Unexplained, a question about a car coming back with
      // a heading for roads reads as a bug.
      await tester.pumpWidget(
        harness(
          SearchExplainer(
            outcome: outcome(withIntent: intent(source: 'fallback')),
          ),
        ),
      );

      expect(find.textContaining('looked everywhere'), findsOneWidget);
    });

    testWidgets('a routed search does not claim to have searched everything', (
      tester,
    ) async {
      await tester.pumpWidget(
        harness(SearchExplainer(outcome: outcome())),
      );

      expect(find.textContaining('looked everywhere'), findsNothing);
    });

    testWidgets('a word-routed search does not claim everything', (
      tester,
    ) async {
      // The common case: "events this weekend" searched events only.
      await tester.pumpWidget(
        harness(
          SearchExplainer(
            outcome: outcome(withIntent: intent(source: 'words')),
          ),
        ),
      );

      expect(find.textContaining('looked everywhere'), findsNothing);
    });

    testWidgets('a throttled search counts as not routed', (tester) async {
      // Throttled means the keyword path answered, same as fallback.
      await tester.pumpWidget(
        harness(
          SearchExplainer(
            outcome: outcome(withIntent: intent(source: 'throttled')),
          ),
        ),
      );

      expect(find.textContaining('looked everywhere'), findsOneWidget);
    });
  });

  group('where it looked', () {
    // ── WHY A RADIUS HAS TO BE ON SCREEN ────────────────────────────
    //
    // It silently removes results. An answer that left out the meet
    // 30 miles away looks identical to there being no meet, and this
    // line is the only thing that tells them apart.
    //
    // It is also the model's guess whenever the question gave no
    // number, so somebody has to be able to see that 25 was chosen
    // for them before they can disagree with it.
    SearchOutcome outcome(SearchIntent withIntent) => SearchOutcome.ok(
      query: 'car events near york',
      groups: [someGroup()],
      intent: withIntent,
    );

    testWidgets('a located search says where and how far', (tester) async {
      await tester.pumpWidget(
        harness(
          SearchExplainer(
            outcome: outcome(intent(place: 'York', radius: 25)),
          ),
        ),
      );

      expect(find.text('Looked within 25 miles of York.'), findsOneWidget);
    });

    testWidgets('and an unlocated one says nothing about place', (
      tester,
    ) async {
      await tester.pumpWidget(
        harness(SearchExplainer(outcome: outcome(intent()))),
      );

      expect(find.textContaining('Looked within'), findsNothing);
      expect(find.textContaining('miles of'), findsNothing);
    });

    testWidgets('a radius with no place is not claimed', (tester) async {
      // "within 25 miles of " is the sentence this prevents.
      await tester.pumpWidget(
        harness(
          SearchExplainer(outcome: outcome(intent(radius: 25))),
        ),
      );

      expect(find.textContaining('miles of'), findsNothing);
    });
  });

  group('the group outside the radius', () {
    testWidgets('names its distance and says it is outside', (tester) async {
      await tester.pumpWidget(
        harness(
          SearchGroupHeading(
            group: someGroup(
              kind: 'events',
              label: 'A bit further than 25 miles',
              further: true,
            ),
          ),
        ),
      );

      expect(find.text('A BIT FURTHER THAN 25 MILES'), findsOneWidget);
      // Said once, under the heading that needs it. Without this the
      // rows read as results inside the radius.
      expect(
        find.text('Outside what you asked for, but the nearest there is'),
        findsOneWidget,
      );
    });

    testWidgets('and does not also claim to be the kind itself', (
      tester,
    ) async {
      await tester.pumpWidget(
        harness(
          SearchGroupHeading(
            group: someGroup(kind: 'events', further: true),
          ),
        ),
      );

      // The kind's blurb under a heading about distance reads as a
      // second, unrelated group.
      expect(find.text('Meets, shows and track days'), findsNothing);
    });

    testWidgets('an ordinary group still carries its blurb', (tester) async {
      await tester.pumpWidget(
        harness(SearchGroupHeading(group: someGroup(kind: 'events'))),
      );

      expect(find.text('Meets, shows and track days'), findsOneWidget);
      expect(
        find.text('Outside what you asked for, but the nearest there is'),
        findsNothing,
      );
    });

    testWidgets('it draws without overflowing on a small phone', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320 * 3, 568 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        harness(
          SearchGroupHeading(
            group: someGroup(
              kind: 'events',
              label: 'A bit further than 25 miles',
              further: true,
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
    });
  });

  group('a group heading', () {
    testWidgets('names the kind, counts it and says what it holds', (
      tester,
    ) async {
      await tester.pumpWidget(harness(SearchGroupHeading(group: someGroup())));

      expect(find.text('VEHICLES'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      expect(find.text("Cars in members' garages"), findsOneWidget);
    });

    testWidgets('every kind has a blurb', (tester) async {
      // The fallback shows every kind, so any one of them can appear
      // under a question that did not ask for it. A heading with no
      // explanation is the case this guards. Keep this list in step
      // with dl_search_kinds() in php-api/endpoints/search.php.
      for (final kind in [
        'vehicles',
        'users',
        'events',
        'venues',
        'tracks',
        'clubs',
        'roads',
        'photos',
      ]) {
        expect(
          SearchGroup(kind: kind, label: kind, items: const []).blurb,
          isNotEmpty,
          reason: '$kind needs a blurb',
        );
      }
    });

    testWidgets('every kind has its own icon', (tester) async {
      // Falling through to the magnifying glass is how a new kind
      // ships looking like a search box instead of a thing.
      for (final kind in [
        'vehicles',
        'users',
        'events',
        'venues',
        'tracks',
        'clubs',
        'roads',
        'photos',
      ]) {
        expect(
          searchKindIcon(kind),
          isNot(Icons.search_rounded),
          reason: '$kind needs an icon',
        );
      }
    });

    testWidgets('an unknown kind has no blurb rather than a bad one', (
      tester,
    ) async {
      expect(
        SearchGroup(kind: 'spaceships', label: 'x', items: const []).blurb,
        isEmpty,
      );
    });

    testWidgets('says so when the dates were widened', (tester) async {
      // The server drops the date filter when nothing falls inside it.
      // Silence here shows next March's show under a question about
      // this weekend, which reads as a broken filter.
      await tester.pumpWidget(
        harness(
          SearchGroupHeading(
            group: someGroup(kind: 'events', label: 'Events', relaxed: true),
          ),
        ),
      );

      expect(find.textContaining('Nothing on those dates'), findsOneWidget);
    });

    testWidgets('and stays quiet when they were not', (tester) async {
      await tester.pumpWidget(
        harness(SearchGroupHeading(group: someGroup(kind: 'events'))),
      );

      expect(find.textContaining('Nothing on those dates'), findsNothing);
    });
  });

  group('it fits on a small phone', () {
    testWidgets('the explainer with every note and four chips', (tester) async {
      // The worst case: a 22pt headline, a wrapping row of chips and
      // three stacked notes, on the narrowest screen the app supports.
      tester.view.physicalSize = const Size(640, 1136);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        harness(
          SearchExplainer(
            outcome: SearchOutcome.ok(
              query: 'photos of supercar events this weekend near me',
              groups: [someGroup(count: 8)],
              intent: intent(
                keywords: ['supercar', 'porsche', 'lamborghini', 'ferrari'],
                source: 'fallback',
                from: DateTime(2026, 11, 30),
                to: DateTime(2026, 12, 6),
              ),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
    });

    testWidgets('a widened heading with a long label', (tester) async {
      tester.view.physicalSize = const Size(640, 1136);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        harness(
          SearchGroupHeading(
            group: someGroup(kind: 'events', label: 'Events', relaxed: true),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
    });

    testWidgets('and in dark mode', (tester) async {
      await tester.pumpWidget(
        harness(
          SearchExplainer(
            outcome: SearchOutcome.ok(
              query: 'photos of GT3s',
              groups: [someGroup()],
              intent: intent(from: DateTime(2026, 12, 5), to: DateTime(2026, 12, 6)),
            ),
          ),
          dark: true,
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.text('gt3'), findsOneWidget);
    });
  });
}
