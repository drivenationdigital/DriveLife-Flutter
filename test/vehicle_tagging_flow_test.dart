import 'package:drivelife/models/user_model.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/providers/upload_post_provider.dart';
import 'package:drivelife/providers/user_provider.dart';
import 'package:drivelife/screens/garage/vehicle_detail_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// Photographs of a car that somebody else took.
///
/// ── WHY THIS FILE EXISTS ────────────────────────────────────────────
///
/// Tagging a vehicle ends on this grid. A post tagged to the car, a
/// gallery its registration was recognised in and the owner's own
/// photographs are three different tables and one thing to look at,
/// and the tab that shows them was restructured twice: once to stop a
/// stuck tagged-photos request holding a spinner over photographs
/// already in hand, and once more when the dream page started using
/// the same grid with no tab bar above it.
///
/// Both changes are invisible until a request fails, which is exactly
/// what happens here: nothing in a widget test reaches a server, so
/// every tagged source comes back empty. What must survive that is the
/// owner's own gallery - and the way IN to tagging, which is the Add
/// photos tile under the grid.
void main() {
  /// A loaded vehicle with [photos] of its own in the gallery.
  Map<String, dynamic> car({bool dream = false, int photos = 3}) => {
    'id': 1,
    'make': 'Ford',
    'model': 'Mustang',
    'variant': '',
    'owner_id': 42,
    'owner': const {'username': 'driver', 'name': 'Driver'},
    'cover_photo': '',
    'gallery': [
      for (var i = 0; i < photos; i++)
        {'image': 'img$i', 'url': 'https://example.invalid/$i.jpg'},
    ],
    'likes': 0,
    'is_liked': false,
    'vehicle_bhp': 480,
    'vehicle_top_speed': 155,
    'vehicle_062': 4.3,
    if (dream) 'primary_car': '2',
  };

  User person(int id) => User.fromJson({'id': id, 'username': 'me'});

  /// Opens the page on a cached vehicle, in a window tall enough that
  /// the grid below the hero is actually laid out.
  Future<void> open(
    WidgetTester tester, {
    required User me,
    required Map<String, dynamic> vehicle,
  }) async {
    tester.view.physicalSize = const Size(420, 1800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final users = UserProvider()..updateUser(me);

    VehicleCache.clearAll();
    VehicleCache.put('1', vehicle);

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

  group('the grid tagging ends on', () {
    testWidgets('draws the car\'s own photographs when nothing else lands', (
      tester,
    ) async {
      // The restructure's whole point: the tagged sources failing must
      // leave a shorter grid, never an empty one and never a spinner.
      await open(tester, me: person(7), vehicle: car());

      expect(find.text('No photos yet'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byType(GridView), findsNothing);
      expect(find.text('Photos'), findsWidgets);
    });

    testWidgets('counts them beside the tab', (tester) async {
      await open(tester, me: person(7), vehicle: car());

      // The count on the tab is the grid's total, which is what a
      // tagged photograph adds itself to.
      expect(find.text('3'), findsOneWidget);
    });

    testWidgets('a car with nothing on it says so rather than nothing', (
      tester,
    ) async {
      await open(tester, me: person(7), vehicle: car(photos: 0));

      expect(find.text('No photos yet'), findsOneWidget);
    });

    testWidgets('a visitor is not offered the composer', (tester) async {
      // The grid on somebody else's car is a grid, not a way to post
      // to it. The owner's own way in is on their own page - the
      // owned page has no grid on it at all, which is why the owner
      // case below is the dream one.
      await open(tester, me: person(7), vehicle: car());

      expect(find.text('Add more photos'), findsNothing);
    });
  });

  group('a dream car uses the same grid', () {
    testWidgets('its photographs are counted over the grid', (tester) async {
      await open(tester, me: person(7), vehicle: car(dream: true));

      expect(find.text('3 photos'), findsOneWidget);
      expect(find.text('No photos yet'), findsNothing);
    });

    testWidgets('one photograph is a photo, not 1 photos', (tester) async {
      await open(tester, me: person(7), vehicle: car(dream: true, photos: 1));

      expect(find.text('1 photo'), findsOneWidget);
    });

    testWidgets('the owner is not offered the tile under it', (tester) async {
      await open(tester, me: person(42), vehicle: car(dream: true));

      // Taken away on purpose (2026-12-18): it posts a photograph OF
      // your car, and this is a car you do not own.
      //
      // It is not the only way in. The owner tapping the hero
      // photograph opens PhotosScreen, which carries its own Add
      // photos button, so the composer - and with it the
      // association_type 'garage' tag - is still one tap away.
      expect(find.text('Add more photos'), findsNothing);
    });
  });
}
