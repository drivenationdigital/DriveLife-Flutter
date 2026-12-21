import 'package:drivelife/models/user_model.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/providers/upload_post_provider.dart';
import 'package:drivelife/providers/user_provider.dart';
import 'package:drivelife/screens/garage/vehicle_detail_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// The box that offers to fill in a British car's MOT and tax dates.
///
/// ── WHAT THESE GUARD ────────────────────────────────────────────────
///
/// Nobody types these two dates. They are on a government website
/// against the registration we already hold, so the app offers to go
/// and read them - but only where that is true, and the four gates on
/// "where that is true" are the whole of what can go wrong here:
///
///   no registration  - there is nothing to look up
///   not British      - DVLA has never heard of the car
///   a dream car      - the plate is somebody else's
///   already filled   - a second MOT reminder beside the first is the
///                      worst outcome this feature has, and the one
///                      the owner would have to clean up by hand
///
/// The last is matched on words rather than on a type column, because
/// reminder_type is free text: a car whose MOT is stored as the word
/// "Inspection" has one. So these check the gates, not the lookup.
void main() {
  /// A loaded British car with a plate and no reminders.
  Map<String, dynamic> vehicle({
    String registration = 'AB12CDE',
    String primaryCar = '1',
  }) => {
    'id': 1,
    'make': 'Ford',
    'model': 'Mustang',
    'variant': '',
    'owner_id': 42,
    'owner': const {'username': 'driver', 'name': 'Driver'},
    'registration': registration,
    'primary_car': primaryCar,
    'cover_photo': '',
    'gallery': const [],
    'likes': 0,
    'is_liked': false,
    'vehicle_bhp': 480,
    'vehicle_top_speed': 155,
  };

  /// The owner, somewhere. An empty country is Britain - see
  /// ReminderTerms.forCountry, which is what the screen asks.
  User owner({String? country}) => User.fromJson({
    'id': 42,
    'username': 'me',
    if (country != null)
      'last_location': {'country': country, 'latitude': 0, 'longitude': 0},
  });

  /// Opens the owner's own view of a cached vehicle.
  ///
  /// Tall, because the prompt sits below the hero and the reminder
  /// card: in an 800x600 window the panel it lives in is never built,
  /// and a finder would report it missing when it is only off screen.
  Future<void> open(
    WidgetTester tester, {
    required User me,
    Map<String, dynamic>? car,
    List<Map<String, dynamic>> reminders = const [],
  }) async {
    tester.view.physicalSize = const Size(420, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final users = UserProvider();
    users.updateUser(me);

    VehicleCache.clearAll();
    VehicleCache.put('1', car ?? vehicle());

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
          home: VehicleDetailScreen(
            garageId: '1',
            // The page's own test seam: supplied reminders are drawn
            // instead of fetched, because a fetch here has no server
            // and its failure would clear them.
            initialReminders: reminders,
          ),
        ),
      ),
    );

    await tester.pump();
    await tester.pump();
  }

  final prompt = find.byKey(const ValueKey('dvla-prompt'));

  group('when the box is offered', () {
    testWidgets('a British car with neither date gets it', (tester) async {
      await open(tester, me: owner());

      expect(prompt, findsOneWidget);
      expect(find.text('Add your MOT and tax dates'), findsOneWidget);
    });

    testWidgets('a car with only its MOT in still gets it', (tester) async {
      // One of the two is not both. The offer stands for the tax date
      // and the lookup leaves the MOT alone.
      await open(
        tester,
        me: owner(),
        reminders: [
          {'id': 9, 'reminder_type': 'MOT', 'reminder_date': '2027-03-14'},
        ],
      );

      expect(prompt, findsOneWidget);
    });
  });

  group('when it is not', () {
    testWidgets('both dates are already in', (tester) async {
      await open(
        tester,
        me: owner(),
        reminders: [
          {'id': 9, 'reminder_type': 'MOT', 'reminder_date': '2027-03-14'},
          {'id': 10, 'reminder_type': 'Road tax', 'reminder_date': '2027-01-01'},
        ],
      );

      expect(prompt, findsNothing);
    });

    testWidgets('they are in under the older words', (tester) async {
      // reminder_type is free text and has held all of these. A car
      // whose MOT is filed as "Inspection" and whose tax is filed as
      // "Vehicle tax" has both, and must not be offered a second pair.
      await open(
        tester,
        me: owner(),
        reminders: [
          {
            'id': 9,
            'reminder_type': 'Inspection',
            'reminder_date': '2027-03-14',
          },
          {
            'id': 10,
            'reminder_type': 'Vehicle tax',
            'reminder_date': '2027-01-01',
          },
        ],
      );

      expect(prompt, findsNothing);
    });

    testWidgets('an insurance reminder is not one of the two', (tester) async {
      // Having a reminder is not having these reminders.
      await open(
        tester,
        me: owner(),
        reminders: [
          {'id': 9, 'reminder_type': 'Insurance', 'reminder_date': '2027-06-01'},
        ],
      );

      expect(prompt, findsOneWidget);
    });

    testWidgets('there is no registration to look up', (tester) async {
      await open(tester, me: owner(), car: vehicle(registration: ''));

      expect(prompt, findsNothing);
    });

    testWidgets('the owner is not in Britain', (tester) async {
      // DVLA holds British records only, so an American owner is
      // offered nothing rather than offered a lookup that answers 404.
      await open(tester, me: owner(country: 'US'));

      expect(prompt, findsNothing);
    });

    testWidgets('it is a dream car', (tester) async {
      // Somebody else's plate, or none at all, and not their MOT.
      await open(tester, me: owner(), car: vehicle(primaryCar: '2'));

      expect(prompt, findsNothing);
    });
  });

  group('tapping it', () {
    testWidgets('the button cannot be tapped twice', (tester) async {
      await open(tester, me: owner());

      await tester.tap(find.text('Add'));
      await tester.pump();

      // In flight: a spinner where the word was, and nothing to tap.
      expect(find.text('Add'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      // There is no network here, so the call fails - and a failure is
      // a sentence rather than an exception, because every way this
      // can be refused is something for the owner to read.
      // What happens when it comes back is not checked here. The
      // request is real http against a host that does not exist in a
      // test, and it neither completes nor settles inside pumped
      // time; the answer's own handling - a sentence for every way it
      // can be refused - is the server's, and is checked there in
      // php-api/tools/garage-dvla-test.php.
    });
  });
}
