import 'package:drivelife/models/user_model.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/providers/upload_post_provider.dart';
import 'package:drivelife/providers/user_provider.dart';
import 'package:drivelife/screens/garage/vehicle_detail_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// The owner's own view of their vehicle.
///
/// ── WHAT THESE GUARD ────────────────────────────────────────────────
///
/// The owner used to get the public page with three extra buttons on
/// it. They get their own page now: what is due, what is fitted, and
/// what is still missing - and Public to see the other one.
///
/// The piece worth guarding is the checklist. Its denominator is fixed
/// at six and its rows disappear as they are satisfied, so the two have
/// to be computed from the same list or the page says "5 of 6 done"
/// with four things still on it. The counts in the labels come off the
/// same data again, which is the other way it can lie: "Add 3 more
/// cover photos" on a vehicle that has three already.
///
/// Reminders are deliberately absent from every vehicle here. The badge
/// fetch has no server in a test, so it fails and leaves the list
/// empty - which is the state that puts "Add a reminder" on the list,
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
  Future<void> open(WidgetTester tester, Map<String, dynamic> car) async {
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
        child: const MaterialApp(home: VehicleDetailScreen(garageId: '1')),
      ),
    );

    await tester.pump();
    await tester.pump();
  }

  /// Taps the checklist header, which is what opens the ticked rows.
  ///
  /// Scrolled to first: the card is below the fold on an 800pt test
  /// viewport, and a tap at a point off screen lands on nothing
  /// without failing.
  Future<void> showDone(WidgetTester tester) async {
    final header = find.textContaining('of 6 done');

    await tester.ensureVisible(header);
    await tester.pump();
    await tester.tap(header);
    await tester.pump();
  }

  group('the checklist counts', () {
    testWidgets('an empty vehicle has all six outstanding', (tester) async {
      await open(tester, bare());

      expect(find.text('0 of 6 done'), findsOneWidget);
      expect(find.text('Six quick things left'), findsOneWidget);
    });

    testWidgets('the done count and the rows agree', (tester) async {
      // Power, top speed and the date filled in: three done, and
      // exactly three rows should be left.
      await open(
        tester,
        vehicle(bhp: 480, topSpeed: 160, ownedSince: '2023-07-01'),
      );

      expect(find.text('3 of 6 done'), findsOneWidget);
      expect(find.text('Three quick things left'), findsOneWidget);
      expect(find.text('Add your power figure'), findsNothing);
      expect(find.text('Add your top speed'), findsNothing);
      expect(find.text('Add when you got it'), findsNothing);
    });

    testWidgets('the photo row counts down to four', (tester) async {
      await open(tester, vehicle(photos: 1));

      expect(find.text('Add 3 more cover photos'), findsOneWidget);
    });

    testWidgets('one photo short reads as one, not 1 photos', (tester) async {
      await open(tester, vehicle(photos: 3));

      expect(find.text('Add 1 more cover photo'), findsOneWidget);
    });

    testWidgets('four photographs retire the row', (tester) async {
      await open(tester, vehicle(photos: 4));

      expect(find.text('Add 4 more cover photos'), findsNothing);
      expect(find.text('Add 1 more cover photo'), findsNothing);
      expect(find.text('1 of 6 done'), findsOneWidget);
    });

    testWidgets('a zero power figure is not a power figure', (tester) async {
      // Zero means "not recorded" on these fields - the hero prints a
      // dash for it - so the checklist must not count it as filled in.
      await open(tester, vehicle(bhp: 0, topSpeed: 0));

      expect(find.text('Add your power figure'), findsOneWidget);
      expect(find.text('Add your top speed'), findsOneWidget);
      expect(find.text('0 of 6 done'), findsOneWidget);
    });
  });

  group('what is already done', () {
    testWidgets('is put away until it is asked for', (tester) async {
      // The card is there to say what is left. A ticked line is a
      // record somebody opens, not the answer to the heading.
      await open(tester, vehicle(bhp: 480));

      expect(find.text('480 bhp'), findsNothing);
      expect(find.text('1 of 6 done'), findsOneWidget);
      expect(find.text('Five quick things left'), findsOneWidget);
    });

    testWidgets('the header opens and closes it', (tester) async {
      await open(tester, vehicle(bhp: 480));

      await showDone(tester);
      expect(find.text('480 bhp'), findsOneWidget);
      // While they are open the line says how to put them away.
      expect(find.text('Hide done'), findsOneWidget);

      await showDone(tester);
      expect(find.text('480 bhp'), findsNothing);
      expect(find.text('Five quick things left'), findsOneWidget);
    });

    testWidgets('nothing done offers no chevron to tap', (tester) async {
      await open(tester, bare());

      expect(find.byIcon(Icons.keyboard_arrow_down_rounded), findsNothing);
    });

    testWidgets('a finished item is there, ticked, once opened', (
      tester,
    ) async {
      await open(tester, vehicle(bhp: 480));
      await showDone(tester);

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
      await showDone(tester);

      expect(find.text('4 cover photos'), findsOneWidget);
      expect(find.text('160 mph'), findsOneWidget);
      expect(find.textContaining('Owned'), findsWidgets);
    });

    testWidgets('outstanding rows come before done ones', (tester) async {
      // The section is called Finish your profile, so what is left
      // belongs at the top - a ticked line at the top pushes the next
      // job down the card.
      await open(tester, vehicle(bhp: 480));
      await showDone(tester);

      final donePos = tester.getTopLeft(find.text('480 bhp')).dy;
      final todoPos = tester.getTopLeft(find.text('Add your top speed')).dy;

      expect(todoPos, lessThan(donePos));
    });

    testWidgets('a tick for each done item', (tester) async {
      await open(tester, vehicle(bhp: 480, topSpeed: 160));
      await showDone(tester);

      expect(find.byIcon(Icons.check_rounded), findsNWidgets(2));
    });
  });

  group('the upgrades summary', () {
    testWidgets('no upgrades says so rather than showing a 0', (tester) async {
      await open(tester, bare());

      expect(find.textContaining('No upgrades yet'), findsOneWidget);
    });
  });

  group('reminders', () {
    testWidgets('nothing due says so', (tester) async {
      await open(tester, bare());

      expect(find.textContaining('Nothing due'), findsOneWidget);
      expect(find.text('Add a reminder'), findsOneWidget);
    });
  });
}
