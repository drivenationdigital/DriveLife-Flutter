import 'package:drivelife/models/user_model.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/providers/upload_post_provider.dart';
import 'package:drivelife/providers/user_provider.dart';
import 'package:drivelife/screens/garage/vehicle_detail_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// The mileage line under a vehicle's name.
///
/// ── WHAT THIS GUARDS ────────────────────────────────────────────────
///
/// A mileage is only a fact on the day it was read. "45,000 miles" is
/// true the week somebody types it and a guess two years later, and
/// this page is where it would be quoted from - by the owner selling
/// the car, and before long by a valuation. So the rule these pin down
/// is that an OLD reading never appears without saying how old, and a
/// reading nobody has taken never appears at all.
void main() {
  Map<String, dynamic> vehicle({
    Object? mileage,
    String? mileageDate,
    String? ownedSince,
  }) => {
    'id': 1,
    'make': 'Ford',
    'model': 'Fiesta',
    'variant': 'ST-3',
    'owner_id': 42,
    'owner': const {'username': 'driver', 'name': 'Driver'},
    'registration': 'AB12CDE',
    'primary_car': '1',
    'cover_photo': '',
    'gallery': const [],
    'likes': 0,
    'is_liked': false,
    'vehicle_bhp': 197,
    'vehicle_top_speed': 144,
    if (mileage != null) 'mileage': mileage,
    if (mileageDate != null) 'mileage_date': mileageDate,
    if (ownedSince != null) 'owned_since': ownedSince,
  };

  User owner() => User.fromJson({'id': 42, 'username': 'me'});

  /// The owner's own view of a cached vehicle, in a tall window so the
  /// hero is actually built.
  Future<void> open(WidgetTester tester, Map<String, dynamic> car) async {
    tester.view.physicalSize = const Size(420, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final users = UserProvider();
    users.updateUser(owner());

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
          home: VehicleDetailScreen(garageId: '1', initialReminders: const []),
        ),
      ),
    );

    await tester.pump();
    await tester.pump();
  }

  /// Anything on screen whose text contains [part].
  Finder containing(String part) =>
      find.byWidgetPredicate((w) => w is Text && (w.data ?? '').contains(part));

  group('when there is a reading', () {
    testWidgets('it is shown, with thousands separated', (tester) async {
      await open(
        tester,
        vehicle(mileage: 45000, mileageDate: '${DateTime.now().year}-03-05'),
      );

      expect(containing('45,000 miles'), findsOneWidget);
    });

    testWidgets('a reading from this year does not labour the date', (
      tester,
    ) async {
      // The date is noise on a figure somebody entered last week.
      await open(
        tester,
        vehicle(mileage: 45000, mileageDate: '${DateTime.now().year}-01-09'),
      );

      expect(containing('45,000 miles'), findsOneWidget);
      expect(containing('45,000 miles in'), findsNothing);
    });

    testWidgets('an older reading says when it was taken', (tester) async {
      await open(tester, vehicle(mileage: 45000, mileageDate: '2024-03-05'));

      expect(containing('45,000 miles in Mar 2024'), findsOneWidget);
    });

    testWidgets('a reading with no date still shows the figure', (
      tester,
    ) async {
      // Rows written before mileage_date existed. Dropping the number
      // because its date is missing would be worse than showing it.
      await open(tester, vehicle(mileage: 45000));

      expect(containing('45,000 miles'), findsOneWidget);
    });

    testWidgets('an unreadable date is treated as no date', (tester) async {
      await open(tester, vehicle(mileage: 45000, mileageDate: 'soon'));

      expect(containing('45,000 miles'), findsOneWidget);
    });

    testWidgets('a figure stored as text is read', (tester) async {
      // The column comes back as a string from some of the endpoints.
      await open(tester, vehicle(mileage: '45000'));

      expect(containing('45,000 miles'), findsOneWidget);
    });

    testWidgets('it sits beside how long they have had it', (tester) async {
      await open(tester, vehicle(mileage: 45000, ownedSince: '2020-06-01'));

      expect(containing('45,000 miles'), findsOneWidget);
      expect(containing('·'), findsOneWidget);
    });
  });

  group('when there is not', () {
    testWidgets('nothing is said', (tester) async {
      await open(tester, vehicle());

      expect(containing('miles'), findsNothing);
    });

    testWidgets('a zero is nothing, not "0 miles"', (tester) async {
      // Zero is how an empty column arrives, and "0 miles" is a claim.
      await open(tester, vehicle(mileage: 0));

      expect(containing('miles'), findsNothing);
    });

    testWidgets('and an empty string is nothing either', (tester) async {
      await open(tester, vehicle(mileage: ''));

      expect(containing('miles'), findsNothing);
    });
  });
}
