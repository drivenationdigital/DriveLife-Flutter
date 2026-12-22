import 'package:drivelife/models/game_boosts.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/widgets/games/boost_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The pill that spends points.
///
/// ── WHAT THESE GUARD ────────────────────────────────────────────────
///
/// One tap on this takes 25 or 50 points off somebody's balance and
/// cannot be undone - a hint's struck pair cannot be un-seen. So the
/// things worth testing are not the colours: they are that the price is
/// always on the face of it, that a spent allowance cannot be tapped,
/// and that a purchase already in flight cannot be fired again.
///
/// The price is never hardcoded in the widget. It comes from the
/// allowance the server sent, which is why a 50 here renders as 50
/// without the widget knowing what it is selling.
void main() {
  const spare = BoostAllowance(
    cost: 25,
    perWeek: 1,
    usedThisWeek: 0,
    leftThisWeek: 1,
  );

  const spent = BoostAllowance(
    cost: 25,
    perWeek: 1,
    usedThisWeek: 1,
    leftThisWeek: 0,
  );

  Widget harness(
    BoostAllowance allowance, {
    required VoidCallback? onPressed,
    bool busy = false,
    String label = 'Use a hint',
  }) => MaterialApp(
    home: Scaffold(
      body: Center(
        child: BoostButton(
          theme: ThemeProvider(),
          label: label,
          allowance: allowance,
          icon: Icons.lightbulb_outline_rounded,
          busy: busy,
          onPressed: onPressed,
        ),
      ),
    ),
  );

  testWidgets('says what it costs on its face', (tester) async {
    await tester.pumpWidget(harness(spare, onPressed: () {}));

    // On the button, not in a tooltip or a following dialog. Points
    // are spent here, and a tap that silently costs something is the
    // one thing this must not be.
    expect(find.text('Use a hint - 25 pts'), findsOneWidget);
    expect(find.text('1 left this week'), findsOneWidget);
  });

  testWidgets('says the price the server sent, whatever it is', (tester) async {
    // 50 rather than 25, and no second code path for it: the cost is
    // one line of PHP in dl_boost_rules() and changing it must not
    // need an app release.
    await tester.pumpWidget(
      harness(
        const BoostAllowance(
          cost: 50,
          perWeek: 1,
          usedThisWeek: 0,
          leftThisWeek: 1,
        ),
        label: 'Buy back 3 Dec',
        onPressed: () {},
      ),
    );

    expect(find.text('Buy back 3 Dec - 50 pts'), findsOneWidget);
  });

  testWidgets('spends the points when tapped', (tester) async {
    var taps = 0;

    await tester.pumpWidget(harness(spare, onPressed: () => taps++));
    await tester.tap(find.byType(BoostButton));

    expect(taps, 1);
  });

  testWidgets('cannot be tapped once the week is spent', (tester) async {
    var taps = 0;

    await tester.pumpWidget(harness(spent, onPressed: () => taps++));
    await tester.tap(find.byType(BoostButton));

    expect(taps, 0);
  });

  testWidgets('stays on screen when the week is spent, and says why', (
    tester,
  ) async {
    // Deliberately not hidden. Somebody who used their hint on Monday
    // should be able to see why there is no hint on Tuesday - a button
    // that vanished would read as a feature that had been removed.
    await tester.pumpWidget(harness(spent, onPressed: () {}));

    expect(find.byType(BoostButton), findsOneWidget);
    expect(find.text('Used this week'), findsOneWidget);
  });

  testWidgets('cannot be tapped while a purchase is in flight', (tester) async {
    // The server refuses the second one anyway - the unique key on
    // ce_game_boosts is the lock - but double-charging is the one
    // thing worth being careful about on both sides.
    var taps = 0;

    await tester.pumpWidget(
      harness(spare, busy: true, onPressed: () => taps++),
    );

    await tester.tap(find.byType(BoostButton));

    expect(taps, 0);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('cannot be tapped when the caller disables it', (tester) async {
    // The second gate. A hint can be unavailable because the week is
    // spent OR because the question has already been answered, and
    // only the caller knows the second one.
    await tester.pumpWidget(harness(spare, onPressed: null));

    await tester.tap(find.byType(BoostButton));

    expect(find.text('Use a hint - 25 pts'), findsOneWidget);
  });

  testWidgets('shows the label alone when the server sent no price', (
    tester,
  ) async {
    // A zero cost is a misconfigured rule, not a giveaway. The button
    // is disabled by BoostAllowance.available, and a label reading
    // "Use a hint - 0 pts" would advertise the mistake.
    await tester.pumpWidget(harness(BoostAllowance.none, onPressed: () {}));

    expect(find.text('Use a hint'), findsOneWidget);
  });

  group('The confirmation', () {
    Future<bool?> ask(WidgetTester tester, {int? balance}) async {
      bool? answer;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  answer = await confirmBoost(
                    context,
                    theme: ThemeProvider(),
                    title: 'Use a hint?',
                    body: 'Two wrong options are crossed out.',
                    confirmLabel: 'Use 25 points',
                    balance: balance,
                  );
                },
                child: const Text('go'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();

      return answer;
    }

    testWidgets('asks before anything is spent', (tester) async {
      await ask(tester);

      // There IS one, and it names the price. A mis-tap in the middle
      // of a ten second question would otherwise take 25 points and
      // spoil the question it charged for - the struck pair cannot be
      // un-seen, so there is no undo to fall back on.
      expect(find.text('Use a hint?'), findsOneWidget);
      expect(find.text('Use 25 points'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);
    });

    testWidgets('spends when confirmed', (tester) async {
      await ask(tester);
      await tester.tap(find.text('Use 25 points'));
      await tester.pumpAndSettle();

      expect(find.text('Use a hint?'), findsNothing);
    });

    testWidgets('shows the balance when it is known', (tester) async {
      await ask(tester, balance: 180);

      expect(find.text('You have 180 points.'), findsOneWidget);
    });

    testWidgets('says nothing about a balance that has not loaded', (
      tester,
    ) async {
      // Nought is a real balance somebody can have, so an unloaded
      // one must not render as "You have 0 points." - that would talk
      // somebody out of a purchase they could afford.
      await ask(tester);

      expect(find.textContaining('You have'), findsNothing);
    });
  });
}
