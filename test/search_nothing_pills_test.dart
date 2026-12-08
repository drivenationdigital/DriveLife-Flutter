import 'package:drivelife/api/search_api.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/screens/search/ask_results_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// The "were you looking for" pills under an empty answer.
///
/// The rule they exist for: a question that named no kind was ROUTED
/// to one, and a wrong route is indistinguishable from nothing
/// existing. The pills are only honest when they point somewhere that
/// was not already looked at.
void main() {
  SearchOutcome outcomeSearching(List<String> kinds) => SearchOutcome.ok(
    query: 'mark james',
    groups: const [],
    intent: SearchIntent(
      kinds: kinds,
      terms: 'mark james',
      timeframe: '',
      source: 'ai',
      keywords: const ['mark', 'james'],
    ),
  );

  Future<void> pump(
    WidgetTester tester,
    SearchOutcome outcome, {
    void Function(String)? onTry,
  }) async {
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeProvider>(
        create: (_) => ThemeProvider(),
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SearchNothing(outcome: outcome, onTry: onTry),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  testWidgets('the kind that was searched is not offered again', (
    tester,
  ) async {
    await pump(tester, outcomeSearching(['events']), onTry: (_) {});

    expect(find.text('Were you looking for'), findsOneWidget);
    expect(find.text('People'), findsOneWidget);
    expect(find.text('Cars'), findsOneWidget);

    // It already looked here and found nothing.
    expect(find.text('Events'), findsNothing);
  });

  testWidgets('a search that looked everywhere offers nothing', (
    tester,
  ) async {
    await pump(
      tester,
      outcomeSearching(['users', 'vehicles', 'events', 'venues', 'roads']),
      onTry: (_) {},
    );

    expect(find.text('Were you looking for'), findsNothing);
    expect(find.text('People'), findsNothing);
  });

  testWidgets('no callback means no pills at all', (tester) async {
    await pump(tester, outcomeSearching(['events']));

    expect(find.text('Were you looking for'), findsNothing);
    expect(find.text('People'), findsNothing);
  });

  testWidgets('tapping hands back the routing word, not the kind id', (
    tester,
  ) async {
    final asked = <String>[];

    await pump(tester, outcomeSearching(['events']), onTry: asked.add);
    await tester.tap(find.text('People'));
    await tester.pump();

    // 'people' is what the server's kind table reads; 'users' is not
    // in it, so sending the id would route nowhere.
    expect(asked, ['people']);
  });

  testWidgets('an unrouted search still offers every kind', (tester) async {
    await pump(tester, outcomeSearching(const []), onTry: (_) {});

    for (final label in ['People', 'Cars', 'Events', 'Venues', 'Roads']) {
      expect(find.text(label), findsOneWidget);
    }
  });
}
