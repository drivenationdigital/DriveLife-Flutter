import 'package:drivelife/widgets/membership/plus_wordmark.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('the badge sizes to its text, not to the screen', (tester) async {
    // ── THE REGRESSION THIS PINS ──────────────────────────────────
    //
    // The badge is drawn inside an Expanded in the Plus header, so it
    // is offered the full width of the screen. A Container given an
    // `alignment` wraps its child in an Align, and an Align with no
    // width factor takes everything it is offered - so the gold plate
    // stretched from edge to edge instead of hugging "PLUS".
    //
    // Reproduced here by giving it the same unbounded offer the header
    // does.
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Row(
            children: [Expanded(child: Center(child: PlusWordmark()))],
          ),
        ),
      ),
    );

    final badge = tester.getSize(find.byType(PlusWordmark));
    final screen = tester.getSize(find.byType(Scaffold));

    // Generous on purpose: the exact width depends on the font, and
    // pinning it to the pixel would break on a type change. What must
    // never happen again is the badge filling the bar.
    expect(
      badge.width,
      lessThan(screen.width * 0.5),
      reason: 'the badge is hugging the screen, not its text',
    );

    // And it is still a badge rather than a sliver: wider than it is
    // tall, by roughly the proportion the artwork has.
    expect(badge.width, greaterThan(badge.height * 2));
  });

  testWidgets('a taller badge scales rather than clipping', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: Center(child: PlusWordmark(height: 60))),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(PlusWordmark)).height, 60);
  });
}
