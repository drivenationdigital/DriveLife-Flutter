import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/providers/user_provider.dart';
import 'package:drivelife/screens/search/ask_results_screen.dart';
import 'package:drivelife/screens/search/ask_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// That the search screen draws, and draws on a small phone.
///
/// The risk is the one the recap had: a 46pt headline, a multi-line
/// box and a 2x2 grid of cards all in one column. An overflow would be
/// a yellow-and-black bar across the first screen anybody sees after
/// tapping the new tile.
void main() {
  setUp(() {
    // The screen reads its history on open. Without this the platform
    // channel is unimplemented and the read throws.
    SharedPreferences.setMockInitialValues({});
  });

  Widget harness() => MultiProvider(
    providers: [
      ChangeNotifierProvider(create: (_) => ThemeProvider()),
      // Signed out, which is the harder case: no stored location, so
      // the chip has to settle on "Near me" rather than waiting for a
      // name that is never coming.
      ChangeNotifierProvider(create: (_) => UserProvider()),
    ],
    child: const MaterialApp(home: AskScreen()),
  );

  /// A screen tall enough that the whole page is built at once.
  ///
  /// A ListView builds lazily and DISPOSES what scrolls off the top,
  /// so on a short viewport "is the headline there" and "is the last
  /// card there" cannot both be true at the same moment. Giving the
  /// test room is simpler than choreographing scrolls.
  void tall(WidgetTester tester) {
    tester.view.physicalSize = const Size(800, 2600);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
  }

  testWidgets('a small phone draws the whole page without overflowing', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(640, 1136);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(harness());
    await tester.pump();

    expect(tester.takeException(), isNull);

    // Down the page in steps, which is where an overflow would be
    // thrown: the cards are the tallest thing here and the last to be
    // laid out.
    for (var i = 0; i < 6; i++) {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -180));
      await tester.pump();

      expect(tester.takeException(), isNull, reason: 'overflow at step $i');
    }
  });

  testWidgets('it says what it is and what to ask', (tester) async {
    tall(tester);

    await tester.pumpWidget(harness());
    await tester.pump();

    // DlHeading sets its text in capitals, so that is what renders.
    expect(find.text('SEARCH FOR'), findsOneWidget);
    expect(find.text('ANYTHING'), findsOneWidget);
    expect(find.text('TRY ASKING'), findsOneWidget);

    // All four examples, and all four as questions rather than
    // category names - which is the whole point of them.
    expect(find.textContaining('Supercar events'), findsOneWidget);
    expect(find.textContaining('Car friendly venues'), findsOneWidget);
    expect(find.textContaining('Photos of GT3s'), findsOneWidget);
    expect(find.textContaining('R35'), findsOneWidget);
  });

  testWidgets('an empty question is refused rather than searched', (
    tester,
  ) async {
    tall(tester);

    await tester.pumpWidget(harness());
    await tester.pump();

    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pump();

    // Nothing was pushed: an empty box focuses the field and waits
    // rather than searching for "".
    expect(find.byType(AskResultsScreen), findsNothing);
  });

  testWidgets('tapping an example asks it', (tester) async {
    tall(tester);

    await tester.pumpWidget(harness());
    await tester.pump();

    // Read off the field's own controller BEFORE the tap navigates
    // away: the text of a TextField lives in an EditableText rather
    // than as a child Text, so a widgetWithText finder looks right and
    // matches nothing.
    await tester.tap(find.textContaining('Photos of GT3s'));
    await tester.pump();

    final field = tester.widget<EditableText>(find.byType(EditableText).first);

    // It fills the box AND runs it. An example that only populated the
    // field would be a tap that appears to do nothing.
    expect(field.controller.text, 'Photos of GT3s');

    // Long enough for the push transition to run. One bare pump starts
    // the route animation without the new screen having been built,
    // so asserting straight after the tap finds nothing.
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(AskResultsScreen), findsOneWidget);

    // The results screen asks straight away, and in a test that call
    // fails with no network - which is the point: it must land on a
    // message and a retry rather than spinning forever.
    await tester.pump(const Duration(seconds: 1));

    expect(tester.takeException(), isNull);
  });

  // ── THE CHIP THAT DID NOTHING ───────────────────────────────────────
  //
  // A "Near me" toggle sat above the box, on by default, and nothing
  // read it: the question reached the server identical whether it was
  // on or off. That is worse than having no chip at all, because
  // somebody who turned it off and got the same results learnt
  // something false about the app.
  //
  // Where to look is part of the question now. These pin that the
  // control is gone and that there is an example teaching the shape
  // that replaced it.
  testWidgets('there is no location toggle to get wrong', (tester) async {
    tall(tester);

    await tester.pumpWidget(harness());
    await tester.pump();

    // "Near me" was the chip's whole label, and nothing else on this
    // screen says it. (The location pin itself is still here - the
    // Venues example uses it - so its absence is not the test.)
    expect(find.text('Near me'), findsNothing);
    expect(find.text('Near York'), findsNothing);
  });

  testWidgets('and an example shows how to ask for a place', (tester) async {
    tall(tester);

    await tester.pumpWidget(harness());
    await tester.pump();

    // A place AND a distance. "near me" would read as a setting the
    // app already has, which is the thing the chip used to imply.
    expect(find.textContaining('within 25 miles of'), findsOneWidget);
    // The kind label is drawn uppercase.
    expect(find.text('NEAR A PLACE'), findsOneWidget);
  });

  testWidgets('tapping the place example asks it', (tester) async {
    tall(tester);

    await tester.pumpWidget(harness());
    await tester.pump();

    await tester.tap(find.textContaining('within 25 miles of'));
    await tester.pump();

    final field = tester.widget<EditableText>(find.byType(EditableText).first);

    expect(field.controller.text, contains('within 25 miles of'));
    expect(field.controller.text, startsWith('Car events'));
  });
}
