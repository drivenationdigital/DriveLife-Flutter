import 'package:drivelife/api/garage_reminders_service.dart';
import 'package:drivelife/screens/garage/view_reminders.dart';
import 'package:drivelife/utils/reminder_terms.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The Reminders screen, drawn at the sizes and text settings real
/// phones come in.
///
/// ── WHAT THIS GUARDS ────────────────────────────────────────────────
///
/// The Essentials tiles overflowed by four points on the first build.
/// Four points is the kind of mistake that survives review - it looks
/// right in a mockup and right in a description - and it reached a
/// real phone because this screen could not be drawn without a server
/// answering, so nothing ever rendered it.
///
/// The tiles no longer state a height; IntrinsicHeight asks them. That
/// is only true for as long as nobody puts a number back, which is
/// what these tests are for. They are run at several widths AND at
/// several text scales, because the two failures are different: width
/// breaks a tile sized by aspect ratio, text size breaks one sized by
/// a typed-in extent.
///
/// ── THESE ARE STRICTER THAN A REAL PHONE ────────────────────────────
///
/// flutter test has no real fonts. Every glyph is a square one em
/// wide, so "Add date" measures 108 points here and about 60 in DM
/// Sans. A row that fits in this harness fits on a phone with room
/// over - and the margin is not wasted, because it is roughly what a
/// translation or a large accessibility text size would eat.
void main() {
  Map<String, dynamic> reminder(
    String type,
    int daysFromNow, {
    String? completedAt,
  }) {
    final due = DateTime.now().add(Duration(days: daysFromNow));

    return {
      'id': type.hashCode,
      'reminder_type': type,
      'reminder_date': due.toIso8601String().split('T').first,
      'notes': '',
      'completed_at': completedAt,
      'repeat_yearly': 1,
      'lead_days': '14,0',
    };
  }

  final feed = ReminderFeed(
    reminders: [
      // Deliberately a mix: one inside the Due soon window so the pill
      // is on screen, one outside it, one overdue, and one that is not
      // an Essential so the Everything else section renders too.
      reminder('MOT', 24),
      reminder('Insurance', 67),
      reminder('Service', -3),
      reminder('Cambelt', 200),
    ],
    vehicle: const ReminderVehicle(
      name: 'Ford Mustang Mach 1',
      registration: 'M88 XRK',
    ),
  );

  Future<void> draw(
    WidgetTester tester, {
    required Size size,
    double textScale = 1.0,
    ReminderFeed? with_,
    ReminderTerms terms = ReminderTerms.britain,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;

    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: RemindersScreen(
            garageId: '1',
            initialFeed: with_ ?? feed,
            terms: terms,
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
    testWidgets('fits at ${size.width.toInt()}pt', (tester) async {
      await draw(tester, size: size);

      expect(tester.takeException(), isNull);
    });
  }

  for (final scale in const [1.0, 1.3, 1.6]) {
    testWidgets('fits at text scale $scale', (tester) async {
      await draw(tester, size: const Size(360, 640), textScale: scale);

      expect(tester.takeException(), isNull);
    });
  }

  // "Registration renewal" is twenty characters where "Road tax" is
  // eight, and half a narrow phone is 126 points. The tiles are the
  // tightest thing on the screen, so the words that are not British
  // are the ones most likely to burst them.
  for (final size in const [Size(320, 568), Size(360, 640)]) {
    for (final scale in const [1.0, 1.6]) {
      testWidgets(
        'the international words fit at ${size.width.toInt()}pt, scale $scale',
        (tester) async {
          await draw(
            tester,
            size: size,
            textScale: scale,
            terms: ReminderTerms.elsewhere,
          );

          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('outside Britain the two are called something else', (
    tester,
  ) async {
    await draw(
      tester,
      size: const Size(390, 844),
      terms: ReminderTerms.elsewhere,
    );

    expect(find.text('MOT'), findsNothing);
    expect(find.text('Road tax'), findsNothing);

    expect(find.text('Inspection'), findsOneWidget);
    expect(find.text('Registration renewal'), findsOneWidget);
  });

  testWidgets('a reminder stored as MOT is still the inspection abroad', (
    tester,
  ) async {
    await draw(
      tester,
      size: const Size(390, 844),
      with_: ReminderFeed(
        reminders: [reminder('MOT', 24)],
        vehicle: feed.vehicle,
      ),
      terms: ReminderTerms.elsewhere,
    );

    // Its slot, not the Custom list, and under the local word. The
    // stored row is untouched - a car MOT'd in Britain has not stopped
    // being due.
    expect(find.text('INSPECTION DUE'), findsOneWidget);
    expect(find.text('EVERYTHING ELSE'), findsNothing);
    expect(find.text('Not set'), findsNWidgets(3));
  });

  testWidgets('the four are in a fixed order', (tester) async {
    await draw(tester, size: const Size(390, 844));

    // Service and insurance first: the two that exist everywhere and
    // the two most people actually diarise.
    final order = ['Service', 'Insurance', 'MOT', 'Road tax']
        .map((label) => tester.getTopLeft(find.text(label).last))
        .toList();

    expect(order[0].dy, lessThan(order[2].dy)); // top row above bottom
    expect(order[0].dx, lessThan(order[1].dx)); // service left of insurance
    expect(order[2].dx, lessThan(order[3].dx)); // inspection left of tax
  });

  testWidgets('an empty slot does not repeat itself', (tester) async {
    await draw(tester, size: const Size(390, 844));

    // "Never miss a renewal" sat under all four empty tiles, saying
    // nothing the word above it had not already said.
    expect(find.textContaining('Never miss'), findsNothing);
  });

  testWidgets('the soonest reminder is the one at the top', (tester) async {
    await draw(tester, size: const Size(390, 844));

    // Service is overdue, so it is sooner than the MOT even though the
    // MOT is the one people expect to see first.
    expect(find.text('SERVICE DUE'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('days late'), findsOneWidget);
  });

  testWidgets('names the car, so a push can open this cold', (tester) async {
    await draw(tester, size: const Size(390, 844));

    expect(find.text('Ford Mustang Mach 1  ·  M88 XRK'), findsOneWidget);
  });

  testWidgets('an essential with no date says so rather than vanishing', (
    tester,
  ) async {
    await draw(tester, size: const Size(390, 844));

    // Road tax is the one slot this vehicle has nothing for. The old
    // screen showed nothing at all, which is the gap worth filling.
    expect(find.text('Road tax'), findsOneWidget);
    expect(find.text('Not set'), findsOneWidget);
    expect(find.text('Add date'), findsOneWidget);
  });

  testWidgets('anything outside the four is still listed', (tester) async {
    await draw(tester, size: const Size(390, 844));

    await tester.scrollUntilVisible(find.text('Cambelt'), 200);

    expect(find.text('EVERYTHING ELSE'), findsOneWidget);
    expect(find.text('Cambelt'), findsOneWidget);
  });

  testWidgets('one that has been ticked off is gone from every count', (
    tester,
  ) async {
    await draw(
      tester,
      size: const Size(390, 844),
      with_: ReminderFeed(
        reminders: [
          reminder('MOT', 24),
          reminder('Service', -3, completedAt: '2026-12-01 10:00:00'),
        ],
        vehicle: feed.vehicle,
      ),
    );

    // Not the hero, even though it is the soonest date in the list.
    expect(find.text('SERVICE DUE'), findsNothing);
    expect(find.text('MOT DUE'), findsOneWidget);

    // And its Essentials tile is back to being an empty slot, which
    // makes three of the four empty: Insurance and Road tax were never
    // set, and Service has just been ticked off.
    expect(find.text('Service'), findsOneWidget);
    expect(find.text('Not set'), findsNWidgets(3));
  });

  testWidgets('no reminders at all is a sentence, not a blank screen', (
    tester,
  ) async {
    await draw(
      tester,
      size: const Size(390, 844),
      with_: const ReminderFeed(reminders: [], vehicle: null),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('NOTHING DUE'), findsOneWidget);
    expect(find.text('Not set'), findsNWidgets(4));
  });
}
