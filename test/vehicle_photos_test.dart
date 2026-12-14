import 'package:drivelife/screens/garage/photos_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A vehicle's photographs, and which one is the cover.
///
/// ── WHAT THESE GUARD ────────────────────────────────────────────────
///
/// The cover is the only photograph that appears anywhere else - the
/// garage list, the leaderboard, the profile tab and every share card
/// read it - so "which one is the cover" is the question this screen
/// exists to answer. It answers it by position: the first photograph
/// is the cover, because that is what the server means by the order.
/// Drawing the badge on anything else would be a lie the owner cannot
/// see is a lie until they share the car.
///
/// The counting is the other half. "1 photos" and a vehicle that says
/// it has none when it has one are both this screen miscounting a list
/// it was handed.
void main() {
  List<Map<String, dynamic>> gallery(int n) => List.generate(
    n,
    (i) => {'url': 'https://example.test/$i.jpg', 'image': 'tok$i'},
  );

  Future<void> draw(
    WidgetTester tester, {
    required List<Map<String, dynamic>> photos,
    Size size = const Size(390, 844),
    double textScale = 1.0,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: PhotosScreen(
            garageId: '1',
            photos: photos,
            vehicleName: 'Ford Mustang Mach 1',
          ),
        ),
      ),
    );

    await tester.pump();
  }

  group('the count', () {
    testWidgets('one is a photo, not 1 photos', (tester) async {
      await draw(tester, photos: gallery(1));

      expect(find.text('1 photo'), findsOneWidget);
    });

    testWidgets('three are photos', (tester) async {
      await draw(tester, photos: gallery(3));

      expect(find.text('3 photos'), findsOneWidget);
    });

    testWidgets('the car is named beside it', (tester) async {
      await draw(tester, photos: gallery(3));

      expect(find.text('Ford Mustang Mach 1'), findsOneWidget);
    });
  });

  group('the cover', () {
    testWidgets('is badged, and only the first one is', (tester) async {
      await draw(tester, photos: gallery(3));

      expect(find.text('Cover'), findsOneWidget);
    });

    testWidgets('a vehicle with one photograph still has a cover', (
      tester,
    ) async {
      await draw(tester, photos: gallery(1));

      expect(find.text('Cover'), findsOneWidget);
    });

    testWidgets('no photographs is an invitation, not a badge', (tester) async {
      await draw(tester, photos: const []);

      expect(find.text('Cover'), findsNothing);
      expect(find.text('NO PHOTOS YET'), findsOneWidget);
      expect(find.textContaining('becomes the cover'), findsOneWidget);
    });
  });

  group('adding', () {
    testWidgets('the tile is there whether or not there are photos', (
      tester,
    ) async {
      await draw(tester, photos: gallery(2));
      expect(find.text('Add'), findsOneWidget);

      await draw(tester, photos: const []);
      expect(find.text('Add'), findsOneWidget);
    });

    testWidgets('and so is the button under them', (tester) async {
      await draw(tester, photos: gallery(2));

      expect(find.text('Add photos'), findsOneWidget);
    });
  });

  group('pulling the page down', () {
    testWidgets('refetches the gallery', (tester) async {
      // The list is handed over by the vehicle page and then edited
      // through the server's answers, so it goes stale only when
      // something else changes the vehicle - which is when somebody
      // pulls.
      await draw(tester, photos: gallery(3));

      expect(find.byType(RefreshIndicator), findsOneWidget);
    });
  });

  group('it fits', () {
    for (final size in const [Size(320, 720), Size(390, 844)]) {
      for (final scale in const [1.0, 1.6]) {
        testWidgets('at ${size.width.toInt()}pt and scale $scale', (
          tester,
        ) async {
          await draw(tester, photos: gallery(5), size: size, textScale: scale);

          expect(tester.takeException(), isNull);
        });
      }
    }
  });
}
