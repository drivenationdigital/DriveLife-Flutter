import 'package:drivelife/models/user_model.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/providers/upload_post_provider.dart';
import 'package:drivelife/providers/user_provider.dart';
import 'package:drivelife/screens/garage/vehicle_detail_screen.dart';
import 'package:drivelife/screens/garage/vehicle_gallery.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// The owner's own view of their vehicle.
///
/// ── WHAT THESE GUARD ────────────────────────────────────────────────
///
/// The owner used to get the public page with three extra buttons on
/// it. They get their own page now: what is due, the four places the
/// car's record lives, their three tools, and what is still missing -
/// and Public to see the other one.
///
/// Two things here go quietly wrong.
///
/// The checklist. Its denominator is fixed at six and its rows are
/// computed from the same list as its count, so the two have to agree
/// or the page says "5 of 6 done" with four things still on it. The
/// numbers inside the labels come off that data again, which is the
/// other way it can lie: "Add 3 more cover photos" on a vehicle that
/// has three already.
///
/// And the four tiles. Each says what is in it, and a count of zero is
/// a claim - "0 saved" against somebody's paperwork is this page
/// telling them their documents are gone when all that happened is a
/// request that did not land.
///
/// Reminders and documents are deliberately absent from every vehicle
/// here. Both are fetched separately and there is no server in a test,
/// so both fail - which is the empty state these tests want anyway,
/// and is why the counts below are what they are.
void main() {
  /// A vehicle with nothing filled in: no photographs, no upgrades, no
  /// power, no top speed, no owned-since. All six outstanding.
  Map<String, dynamic> bare() => {
    'id': 1,
    'make': 'Ford',
    'model': 'Mustang',
    'variant': '',
    'owner_id': 42,
    'owner': const {'username': 'driver', 'name': 'Driver'},
    'cover_photo': '',
    'gallery': const [],
    'likes': 0,
    'is_liked': false,
  };

  /// [bare], with the named things filled in.
  Map<String, dynamic> vehicle({
    int photos = 0,
    Object? bhp,
    Object? topSpeed,
    String ownedSince = '',
  }) {
    final car = bare();

    car['gallery'] = List.generate(
      photos,
      (i) => {'url': 'https://example.test/$i.jpg', 'image': 'tok$i'},
    );
    if (bhp != null) car['vehicle_bhp'] = bhp;
    if (topSpeed != null) car['vehicle_top_speed'] = topSpeed;
    if (ownedSince.isNotEmpty) car['owned_since'] = ownedSince;

    return car;
  }

  /// Opens the page as the owner, on a cached vehicle so nothing waits
  /// on a network.
  /// A reminder due [inDays] from today, as the server sends them.
  Map<String, dynamic> due(int inDays) {
    final day = DateTime.now().add(Duration(days: inDays));

    return {
      'id': 9,
      'reminder_type': 'MOT',
      'reminder_date':
          '${day.year.toString().padLeft(4, '0')}-'
          '${day.month.toString().padLeft(2, '0')}-'
          '${day.day.toString().padLeft(2, '0')}',
      'completed_at': null,
    };
  }

  Future<void> open(
    WidgetTester tester,
    Map<String, dynamic> car, {
    Size size = const Size(390, 844),
    double textScale = 1.0,
    List<Map<String, dynamic>>? reminders,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final users = UserProvider();
    users.updateUser(User.fromJson({'id': 42, 'username': 'me'}));

    VehicleCache.clearAll();
    VehicleCache.put('1', car);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ThemeProvider>(create: (_) => ThemeProvider()),
          ChangeNotifierProvider<UserProvider>.value(value: users),
          ChangeNotifierProvider<UploadPostProvider>(
            create: (_) => UploadPostProvider(),
          ),
        ],
        child: MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
            child: VehicleDetailScreen(
              garageId: '1',
              initialReminders: reminders,
            ),
          ),
        ),
      ),
    );

    await tester.pump();
    await tester.pump();
  }

  /// Opens the Finish your profile list, which is shut on arrival.
  ///
  /// Scrolled to first: the card is below the fold on a test viewport,
  /// and a tap at a point off screen lands on nothing without failing.
  Future<void> openChecklist(WidgetTester tester) async {
    final header = find.text('Finish your profile');

    await tester.ensureVisible(header);
    await tester.pump();
    await tester.tap(header);
    await tester.pump();
  }

  group('the checklist counts', () {
    testWidgets('an empty vehicle has all six outstanding', (tester) async {
      await open(tester, bare());

      expect(find.text('Finish your profile'), findsOneWidget);
      expect(find.text('0 of 6 done'), findsOneWidget);
    });

    testWidgets('the done count and the rows agree', (tester) async {
      // Power, top speed and the date filled in: three done, and
      // exactly three rows left to do.
      await open(
        tester,
        vehicle(bhp: 480, topSpeed: 160, ownedSince: '2023-07-01'),
      );

      expect(find.text('3 of 6 done'), findsOneWidget);

      await openChecklist(tester);

      expect(find.text('Add your power figure'), findsNothing);
      expect(find.text('Add your top speed'), findsNothing);
      expect(find.text('Add when you got it'), findsNothing);
      expect(find.text('Add a reminder'), findsWidgets);
    });

    testWidgets('the photo row counts down to four', (tester) async {
      await open(tester, vehicle(photos: 1));
      await openChecklist(tester);

      expect(find.text('Add 3 more cover photos'), findsOneWidget);
    });

    testWidgets('one photo short reads as one, not 1 photos', (tester) async {
      await open(tester, vehicle(photos: 3));
      await openChecklist(tester);

      expect(find.text('Add 1 more cover photo'), findsOneWidget);
    });

    testWidgets('four photographs retire the row', (tester) async {
      await open(tester, vehicle(photos: 4));

      expect(find.text('1 of 6 done'), findsOneWidget);

      await openChecklist(tester);

      expect(find.text('Add 4 more cover photos'), findsNothing);
      expect(find.text('Add 1 more cover photo'), findsNothing);
    });

    testWidgets('a zero power figure is not a power figure', (tester) async {
      // Zero means "not recorded" on these fields - the hero prints a
      // dash for it - so the checklist must not count it as filled in.
      await open(tester, vehicle(bhp: 0, topSpeed: 0));

      expect(find.text('0 of 6 done'), findsOneWidget);

      await openChecklist(tester);

      expect(find.text('Add your power figure'), findsOneWidget);
      expect(find.text('Add your top speed'), findsOneWidget);
    });
  });

  group('the checklist opens', () {
    testWidgets('the rows are put away until they are asked for', (
      tester,
    ) async {
      // Shut, the card is a heading, a count and a bar. That is the
      // whole of what somebody wants on a visit where they are not
      // going to do any of it.
      await open(tester, vehicle(bhp: 480));

      expect(find.text('1 of 6 done'), findsOneWidget);
      expect(find.text('480 bhp'), findsNothing);
      expect(find.text('Add your top speed'), findsNothing);
    });

    testWidgets('the header opens and closes it', (tester) async {
      await open(tester, vehicle(bhp: 480));

      await openChecklist(tester);
      expect(find.text('Add your top speed'), findsOneWidget);

      await openChecklist(tester);
      expect(find.text('Add your top speed'), findsNothing);
    });

    testWidgets('a finished item is there, ticked, once opened', (
      tester,
    ) async {
      await open(tester, vehicle(bhp: 480));
      await openChecklist(tester);

      // Not the call to action any more, and not a stale one either:
      // "Add your power figure" with a tick against it would be a
      // line contradicting itself.
      expect(find.text('Add your power figure'), findsNothing);
      expect(find.text('480 bhp'), findsOneWidget);
    });

    testWidgets('a done row reads as what it is, not what to do', (
      tester,
    ) async {
      await open(
        tester,
        vehicle(photos: 4, topSpeed: 160, ownedSince: '2023-07-01'),
      );
      await openChecklist(tester);

      expect(find.text('4 cover photos'), findsOneWidget);
      expect(find.text('160 mph'), findsOneWidget);
      expect(find.textContaining('Owned'), findsWidgets);
    });

    testWidgets('outstanding rows come before done ones', (tester) async {
      // The section is called Finish your profile, so what is left
      // belongs at the top - a ticked line at the top pushes the next
      // job down the card.
      await open(tester, vehicle(bhp: 480));
      await openChecklist(tester);

      final donePos = tester.getTopLeft(find.text('480 bhp')).dy;
      final todoPos = tester.getTopLeft(find.text('Add your top speed')).dy;

      expect(todoPos, lessThan(donePos));
    });

    testWidgets('a tick for each done item', (tester) async {
      await open(tester, vehicle(bhp: 480, topSpeed: 160));
      await openChecklist(tester);

      expect(find.byIcon(Icons.check_rounded), findsNWidgets(2));
    });
  });

  group('the owner header', () {
    testWidgets('names the car and when they got it', (tester) async {
      await open(tester, vehicle(ownedSince: '2023-07-01'));

      // Through DlHeading, which upper-cases.
      expect(find.text('FORD MUSTANG'), findsOneWidget);
      expect(find.textContaining('Owned since'), findsOneWidget);
    });

    testWidgets('is not the gallery', (tester) async {
      // The swiped photographs are the public page's opening. The
      // owner gets a thumbnail and the 300 points back.
      await open(tester, vehicle(photos: 4));

      expect(find.byType(VehicleGallery), findsNothing);
      expect(find.byIcon(Icons.photo_camera_rounded), findsOneWidget);
    });

    testWidgets('does not link the owner to their own profile', (tester) async {
      await open(tester, bare());

      expect(find.textContaining('@driver'), findsNothing);
    });

    testWidgets('the three figures are still there', (tester) async {
      await open(tester, vehicle(bhp: 480, topSpeed: 160));

      expect(find.text('POWER'), findsOneWidget);
      expect(find.text('480'), findsOneWidget);
      expect(find.text('TOP SPEED'), findsOneWidget);
      expect(find.text('UPGRADES'), findsOneWidget);
    });
  });

  group('the reminder card', () {
    testWidgets('is laid across the seam, not stacked under the header', (
      tester,
    ) async {
      // The design has the card hanging off the bottom of the black
      // header and onto the white panel. It gets that from a strip
      // behind it that is black for its top third and white for the
      // rest - and the first version of that strip collapsed to zero
      // width and painted nothing, which put the whole card on the
      // page's own white and read as two blocks stacked.
      await open(tester, bare());

      final card = tester.getRect(
        find.byKey(const ValueKey('owner-reminder-card')),
      );
      final black = tester.getRect(
        find.byKey(const ValueKey('owner-seam-black')),
      );

      expect(black.width, closeTo(390, 0.5), reason: 'full width or nothing');

      // Starts where the card starts, and stops inside it: the part
      // of the card below this line is over the white.
      expect(black.top, closeTo(card.top, 0.5));
      expect(black.bottom, greaterThan(card.top + 10));
      expect(black.bottom, lessThan(card.bottom - 10));
    });
  });

  group('a reminder that is due', () {
    testWidgets('says what, when, and how long is left', (tester) async {
      await open(tester, bare(), reminders: [due(24)]);

      expect(find.text('NEXT REMINDER'), findsOneWidget);
      // Through ReminderTerms, so the word itself depends on where
      // the owner is - but it is always "<something> due".
      expect(find.textContaining('DUE'), findsOneWidget);
      expect(find.text('24'), findsOneWidget);
      expect(find.text('days'), findsOneWidget);
      expect(find.text('Mark as done'), findsOneWidget);
      expect(find.text('Details'), findsOneWidget);
    });

    testWidgets('the count is flush with the card, not halfway across it', (
      tester,
    ) async {
      // Two flex children in a Row share the free space by their flex
      // factors, so a Flexible beside an Expanded took half the card
      // and left the count sitting in the middle of its own half.
      await open(tester, bare(), reminders: [due(24)]);

      final card = tester.getRect(
        find.byKey(const ValueKey('owner-reminder-card')),
      );
      final count = tester.getRect(find.text('24'));

      // 18 is the card's own padding, and nothing else should be
      // between the number and the edge.
      expect(count.right, closeTo(card.right - 18, 1.5));
    });

    testWidgets('overdue is said as overdue, in days late', (tester) async {
      await open(tester, bare(), reminders: [due(-3)]);

      expect(find.text('OVERDUE'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      expect(find.text('days late'), findsOneWidget);
    });

    testWidgets('the glyph on a black button is gold, not white', (
      tester,
    ) async {
      // The card is gold, the button on it is black. A white tick
      // belongs to the word beside it; a gold one belongs to the card
      // it is sitting on, which is the one the design asks for.
      await open(tester, bare(), reminders: [due(24)]);

      final tick = tester.widget<Icon>(
        find.descendant(
          of: find.byKey(const ValueKey('owner-reminder-card')),
          matching: find.byIcon(Icons.check_rounded),
        ),
      );

      expect(tick.color, const Color(ThemeProvider.PRIMARY_COLOR_CODE));
    });

    testWidgets('and so is the plus on Add a reminder', (tester) async {
      await open(tester, bare());

      final plus = tester.widget<Icon>(
        find.descendant(
          of: find.byKey(const ValueKey('owner-reminder-card')),
          matching: find.byIcon(Icons.add_rounded),
        ),
      );

      expect(plus.color, const Color(ThemeProvider.PRIMARY_COLOR_CODE));
    });

    testWidgets('it fits beside a four-figure count', (tester) async {
      // A reminder three years out, on the narrowest phone at the
      // largest text size: the one shape that can push the title and
      // the number into each other.
      await open(
        tester,
        bare(),
        reminders: [due(1095)],
        size: const Size(320, 720),
        textScale: 1.6,
      );

      expect(tester.takeException(), isNull);
    });
  });

  group('pulling the page down', () {
    testWidgets('refreshes the owner view', (tester) async {
      // Three endpoints feed this page and a pull is somebody saying
      // it is wrong, not saying which third of it is.
      await open(tester, bare());

      expect(find.byType(RefreshIndicator), findsOneWidget);
    });
  });

  group('the four tiles', () {
    testWidgets('each one is there and says what is in it', (tester) async {
      await open(tester, bare());

      expect(find.text('Reminders'), findsOneWidget);
      expect(find.text('Upgrades'), findsOneWidget);
      expect(find.text('Documents'), findsOneWidget);
      expect(find.text('Photos'), findsOneWidget);

      // Reminders, upgrades and photos: all three genuinely empty.
      expect(find.text('None yet'), findsNWidgets(3));
    });

    testWidgets('documents say nothing rather than none when unfetched', (
      tester,
    ) async {
      // There is no server here, so the count never arrives. "0 saved"
      // against somebody's insurance certificate is this page telling
      // them their paperwork is gone.
      await open(tester, bare());

      expect(find.text('Private to you'), findsOneWidget);
      expect(find.text('0 saved'), findsNothing);
    });

    testWidgets('the photo tile counts what the gallery has', (tester) async {
      await open(tester, vehicle(photos: 4));

      expect(find.text('4 added'), findsOneWidget);
    });

    testWidgets('one photo is added, not 1 added photos', (tester) async {
      await open(tester, vehicle(photos: 1));

      expect(find.text('1 added'), findsOneWidget);
    });

    testWidgets('the number is bold and the word is not', (tester) async {
      // "4 added" is read as a figure with a unit after it. Both in
      // the same grey makes the part somebody is looking for the
      // hardest thing on the tile to find.
      await open(tester, vehicle(photos: 4));

      final value = tester.widget<Text>(find.text('4 added'));
      final parts = (value.textSpan! as TextSpan).children!;

      expect((parts[0] as TextSpan).text, '4');
      expect((parts[0] as TextSpan).style?.fontWeight, FontWeight.w800);
      expect((parts[1] as TextSpan).text, ' added');
      expect((parts[1] as TextSpan).style?.fontWeight, isNull);
    });

    testWidgets('a tile with no number is left alone', (tester) async {
      // "None yet" has no count in it, and emboldening "None" for the
      // sake of the rule would be the rule showing through.
      await open(tester, bare());

      final value = tester.widget<Text>(find.text('Private to you'));

      expect((value.textSpan! as TextSpan).children, isNull);
    });
  });

  group('the reminder card', () {
    testWidgets('nothing due invites a first one', (tester) async {
      await open(tester, bare());

      expect(find.text('NO REMINDERS YET'), findsOneWidget);
      expect(find.text('Add a reminder'), findsOneWidget);
      // Not the due state's buttons, which would have nothing to act
      // on.
      expect(find.text('Mark as done'), findsNothing);
      expect(find.text('Details'), findsNothing);
    });
  });

  group('it fits', () {
    // The gold card carries a heading, a date and a count on one row,
    // and the tiles carry a label and a count in half a phone.
    // flutter test has no real fonts and measures every glyph as a
    // square em, so these are stricter than a phone - the slack that
    // buys is roughly what a translation eats.
    for (final size in const [Size(320, 720), Size(390, 844)]) {
      for (final scale in const [1.0, 1.6]) {
        testWidgets('at ${size.width.toInt()}pt and scale $scale', (
          tester,
        ) async {
          await open(
            tester,
            vehicle(photos: 4, bhp: 480, topSpeed: 160),
            size: size,
            textScale: scale,
          );

          expect(tester.takeException(), isNull);
        });
      }
    }
  });
}
