import 'package:drivelife/routes.dart';
import 'package:drivelife/screens/search/ask_results_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// That tapping a result actually opens something.
///
/// ── WHY THIS GOES THROUGH THE REAL ROUTER ───────────────────────────
///
/// A route's arguments are an untyped Map, so nothing checks them until
/// generateRoute constructs the screen - at which point a wrong type
/// throws, after the tap, on a screen that looked fine. That is exactly
/// how `{'garageId': hit.id}` shipped: VehicleDetailScreen declares its
/// id as a String, the route hands it whatever it was given, and an int
/// threw "type 'int' is not a subtype of type 'String'".
///
/// Asserting the map shape against a hand-written expectation would not
/// have caught it, because the expectation would have been wrong in the
/// same way. Only the real router knows.
void main() {
  /// Every kind the server can return. Keep in step with
  /// dl_search_kinds() in php-api/endpoints/search.php.
  const kinds = [
    'vehicles',
    'users',
    'events',
    'venues',
    'tracks',
    'clubs',
    'roads',
    'photos',
  ];

  /// The kinds that open with a plain id. Roads take a model object;
  /// photos need their gallery as well.
  final simple = kinds.where((k) => k != 'roads' && k != 'photos');

  group('the route a result opens', () {
    test('every kind but roads has one', () {
      for (final kind in simple) {
        expect(
          searchRouteFor(kind, 11),
          isNotNull,
          reason: '$kind needs a route',
        );
      }

      // Roads are pushed with a MaterialPageRoute instead: their
      // screen takes a DrivingRoad, not a map.
      expect(searchRouteFor('roads', 11), isNull);
    });

    test('an unknown kind opens nothing rather than crashing', () {
      // A kind added server-side before the app ships should do
      // nothing on tap, not throw.
      expect(searchRouteFor('spaceships', 11), isNull);
    });

    test('the route name is one the router knows', () {
      for (final kind in simple) {
        final route = searchRouteFor(kind, 11)!;

        expect(
          AppRoutes.generateRoute(
            RouteSettings(name: route.name, arguments: route.arguments),
          ),
          isNotNull,
          reason: '$kind routed to ${route.name}',
        );
      }
    });
  });

  group('the screen on the other end accepts the arguments', () {
    // ── THE REGRESSION ──────────────────────────────────────────────
    //
    // This is the test that fails if an id goes across as the wrong
    // type for its screen. It builds the widget, which is where the
    // cast happens, without pumping it - so no network, no providers.
    for (final kind in simple) {
      test(kind, () {
        final route = searchRouteFor(kind, 11)!;

        expect(
          () => AppRoutes.generateRoute(
            RouteSettings(name: route.name, arguments: route.arguments),
          ),
          returnsNormally,
        );
      });
    }
  });

  group('a photo needs its gallery too', () {
    test('with a gallery it opens the gallery at that photo', () {
      final route = searchRouteFor('photos', 904, parentId: 31);

      expect(route, isNotNull);
      expect(route!.name, AppRoutes.galleryDetail);
      expect(route.arguments, {'galleryId': 31, 'photoId': 904});
    });

    test('the real router accepts that', () {
      final route = searchRouteFor('photos', 904, parentId: 31)!;

      expect(
        () => AppRoutes.generateRoute(
          RouteSettings(name: route.name, arguments: route.arguments),
        ),
        returnsNormally,
      );
    });

    test('without one it opens nothing', () {
      // Guessing a gallery would open the WRONG gallery, which is
      // worse than the tap doing nothing.
      expect(searchRouteFor('photos', 904), isNull);
      expect(searchRouteFor('photos', 904, parentId: null), isNull);
    });
  });

  group('ids that arrived as something odd', () {
    // SearchHit coerces a missing or unreadable id to 0. Tapping that
    // row should still not throw: the screen will fetch nothing and
    // say so, which is a far better outcome than an exception.
    test('zero still routes', () {
      for (final kind in simple) {
        final route = searchRouteFor(kind, 0)!;

        expect(
          () => AppRoutes.generateRoute(
            RouteSettings(name: route.name, arguments: route.arguments),
          ),
          returnsNormally,
          reason: '$kind with id 0',
        );
      }
    });
  });
}
