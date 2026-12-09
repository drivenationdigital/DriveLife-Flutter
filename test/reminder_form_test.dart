import 'package:drivelife/screens/garage/add_reminders.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The Add reminder form, drawn at the sizes real phones come in.
///
/// ── WHAT THIS GUARDS ────────────────────────────────────────────────
///
/// This screen is two grids and four rows of chips, and the first way
/// it was written sized both grids with childAspectRatio - which ties a
/// tile's HEIGHT to the SCREEN's width. That is fine on the phone you
/// happen to be looking at and an overflow stripe on a narrower one:
/// the icon and label inside a tile are the same height everywhere, but
/// the tile holding them is not.
///
/// Both grids now state a mainAxisExtent instead. These tests are what
/// stops somebody changing that back, because the failure only appears
/// on hardware nobody tests on.
///
/// 320 is the narrowest phone Flutter still runs on (an old iPhone SE);
/// 360 is most Androids; 430 is a current large iPhone. A chip row that
/// fits 430 and not 360 is the common mistake, so 360 matters most.
void main() {
  Future<void> drawAt(
    WidgetTester tester,
    Size size, {
    double textScale = 1.0,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;

    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: const AddReminderScreen(garageId: '1'),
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
    testWidgets('lays out without overflowing at ${size.width.toInt()}pt', (
      tester,
    ) async {
      await drawAt(tester, size);

      // An overflow is reported as an exception in a test, not as the
      // yellow stripe you see on a device.
      expect(tester.takeException(), isNull);

      // Every type is reachable, not just the ones that happened to
      // fit. A tile that renders at zero width would pass the overflow
      // check and still be untappable.
      expect(find.text('MOT'), findsOneWidget);
      expect(find.text('Breakdown'), findsOneWidget);
      expect(find.text('Custom'), findsOneWidget);
    });
  }

  for (final scale in const [1.3, 1.6]) {
    testWidgets('lays out without overflowing at text scale $scale', (
      tester,
    ) async {
      await drawAt(tester, const Size(360, 640), textScale: scale);

      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a new reminder starts with lead times already chosen', (
    tester,
  ) async {
    await drawAt(tester, const Size(390, 844));

    // The defaults are a real decision: a reminder saved without
    // touching this section still notifies. Left empty, the screen
    // would quietly save a date nobody is ever told about.
    expect(find.text('2 weeks before'), findsOneWidget);
    expect(find.text('On the day'), findsOneWidget);
    expect(find.text('Pick as many as you like.'), findsOneWidget);
  });

  testWidgets('unticking every lead time says so rather than going quiet', (
    tester,
  ) async {
    await drawAt(tester, const Size(390, 844));

    // Scrolled into view first. The chips sit below the fold on a
    // phone-sized window, and a tap on a finder that is built but not
    // laid out goes nowhere without saying so.
    await tester.ensureVisible(find.text('2 weeks before'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('2 weeks before'));
    await tester.pump();
    await tester.tap(find.text('On the day'));
    await tester.pump();

    expect(find.text('Pick as many as you like.'), findsNothing);
    expect(
      find.text('No notifications. The reminder still shows here.'),
      findsOneWidget,
    );
  });

  testWidgets('the name box appears only for Custom', (tester) async {
    await drawAt(tester, const Size(390, 844));

    const hint = 'What is it? e.g. Cambelt, Ferry booking';

    expect(find.text(hint), findsNothing);

    await tester.tap(find.text('Custom'));
    await tester.pumpAndSettle();

    expect(find.text(hint), findsOneWidget);

    // And goes away again, rather than sitting there holding a value
    // that is no longer what gets saved.
    await tester.tap(find.text('MOT'));
    await tester.pumpAndSettle();

    expect(find.text(hint), findsNothing);
  });

  testWidgets('opening on a type preselects it', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const MaterialApp(
        home: AddReminderScreen(garageId: '1', initialType: 'Road tax'),
      ),
    );

    await tester.pumpAndSettle();

    // Tapped from an empty Road tax slot in The Essentials, so the
    // question has already been answered once.
    final tile = tester.widget<AnimatedContainer>(
      find
          .ancestor(
            of: find.text('Road tax'),
            matching: find.byType(AnimatedContainer),
          )
          .first,
    );

    expect((tile.decoration as BoxDecoration).color, const Color(0xFF101010));
  });
}
