import 'package:drivelife/widgets/nav/dl_bottom_nav.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// How much room a page leaves for the floating bottom bar.
///
/// ── WHAT THIS GUARDS ────────────────────────────────────────────────
///
/// The bar is drawn OVER the page, not above it, so every scroll view
/// has to end short of it. Screens used to do that with a number typed
/// by eye - the note on DlBottomNav.height says so - and the shop was
/// one that had not: the Basket tab ended with the Proceed to Checkout
/// button, which landed underneath the bar and could not be tapped. You
/// could read your total and not pay it.
///
/// Now three shop tabs read [DlBottomNav.clearance]. These tests are
/// here because that one expression is what stands between them and
/// the same bug returning the next time the bar changes height.
void main() {
  Future<double> measure(WidgetTester tester, EdgeInsets padding) async {
    late double answer;

    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(padding: padding),
        child: Builder(
          builder: (context) {
            answer = DlBottomNav.clearance(context);
            return const SizedBox();
          },
        ),
      ),
    );

    return answer;
  }

  testWidgets('leaves room for the whole bar, not part of it', (tester) async {
    // Anything less and the bar covers the last row, which is the bug
    // this exists to stop.
    final room = await measure(tester, EdgeInsets.zero);

    expect(room, greaterThan(DlBottomNav.height));
  });

  testWidgets('follows the bar when it changes height', (tester) async {
    // The point of reading it rather than typing it. A taller bar used
    // to quietly start covering things, because no screen outside the
    // nav file knew the number had moved.
    final room = await measure(tester, EdgeInsets.zero);

    expect(room - DlBottomNav.height, 24);
  });

  testWidgets('adds the home indicator on a phone that has one', (
    tester,
  ) async {
    // The bar floats above the indicator rather than over it, so a
    // phone with a 34pt inset needs 34 more than one without - measured
    // from the same constant either way.
    final flat = await measure(tester, EdgeInsets.zero);
    final notched = await measure(
      tester,
      const EdgeInsets.only(bottom: 34),
    );

    expect(notched - flat, 34);
  });
}
