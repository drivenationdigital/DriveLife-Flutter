import 'package:drivelife/screens/garage/add_reminders.dart';
import 'package:drivelife/utils/reminder_terms.dart';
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
  /// A type tile, found by its label.
  ///
  /// The tiles break a two-word label at the space - a FittedBox hands
  /// its child unbounded width, so "Registration renewal" on one line
  /// would shrink to about six points rather than wrap - which means
  /// the rendered string is not the label. The tile's Semantics label
  /// is, so a screen reader is unaffected.
  Finder tile(String label) => find.text(label.replaceAll(' ', '\n'));

  Future<void> drawAt(
    WidgetTester tester,
    Size size, {
    double textScale = 1.0,
    ReminderTerms terms = ReminderTerms.britain,
    Map<String, dynamic>? editing,
    String? initialType,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;

    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: AddReminderScreen(
            garageId: '1',
            terms: terms,
            reminder: editing,
            initialType: initialType,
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
      expect(tile('MOT'), findsOneWidget);
      expect(tile('Breakdown'), findsOneWidget);
      expect(tile('Custom'), findsOneWidget);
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

    await tester.tap(tile('Custom'));
    await tester.pumpAndSettle();

    expect(find.text(hint), findsOneWidget);

    // And goes away again, rather than sitting there holding a value
    // that is no longer what gets saved.
    await tester.tap(tile('MOT'));
    await tester.pumpAndSettle();

    expect(find.text(hint), findsNothing);
  });

  /// Is the tile carrying [label] the chosen one?
  bool chosen(WidgetTester tester, String label) {
    final box = tester.widget<AnimatedContainer>(
      find
          .ancestor(of: tile(label), matching: find.byType(AnimatedContainer))
          .first,
    );

    return (box.decoration as BoxDecoration).color == const Color(0xFF101010);
  }

  testWidgets('opening on a type preselects it', (tester) async {
    // Tapped from an empty Road tax slot in The Essentials, so the
    // question has already been answered once.
    await drawAt(tester, const Size(390, 844), initialType: 'Road tax');

    expect(chosen(tester, 'Road tax'), isTrue);
  });

  // ── The words that change with the country ────────────────────────

  testWidgets('outside Britain two of the tiles are named differently', (
    tester,
  ) async {
    await drawAt(
      tester,
      const Size(390, 844),
      terms: ReminderTerms.elsewhere,
    );

    expect(tile('MOT'), findsNothing);
    expect(tile('Road tax'), findsNothing);
    expect(tile('Inspection'), findsOneWidget);
    expect(tile('Registration renewal'), findsOneWidget);
  });

  for (final size in const [Size(320, 568), Size(360, 640)]) {
    for (final scale in const [1.0, 1.6]) {
      testWidgets(
        'the international words fit at ${size.width.toInt()}pt, scale $scale',
        (tester) async {
          await drawAt(
            tester,
            size,
            textScale: scale,
            terms: ReminderTerms.elsewhere,
          );

          expect(tester.takeException(), isNull);

          // Built AND laid out: a tile squeezed to nothing passes an
          // overflow check and cannot be tapped.
          expect(
            tester.getSize(tile('Registration renewal')).width,
            greaterThan(0),
          );
        },
      );
    }
  }

  testWidgets('a reminder stored as MOT opens on the inspection tile', (
    tester,
  ) async {
    await drawAt(
      tester,
      const Size(390, 844),
      terms: ReminderTerms.elsewhere,
      editing: const {
        'id': 1,
        'reminder_type': 'MOT',
        'reminder_date': '2027-03-04',
        'notes': '',
        'lead_days': '14,0',
      },
    );

    // Not Custom with "MOT" typed into a box, which is what matching
    // on the visible word would do the moment its owner left Britain.
    expect(chosen(tester, 'Inspection'), isTrue);
    expect(find.text('What is it? e.g. Cambelt, Ferry booking'), findsNothing);
  });

  testWidgets('an old free-text tax reminder still lands on its tile', (
    tester,
  ) async {
    await drawAt(
      tester,
      const Size(390, 844),
      editing: const {
        'id': 1,
        'reminder_type': 'Car tax',
        'reminder_date': '2027-03-04',
        'notes': '',
        'lead_days': '14,0',
      },
    );

    expect(chosen(tester, 'Road tax'), isTrue);
  });
}
