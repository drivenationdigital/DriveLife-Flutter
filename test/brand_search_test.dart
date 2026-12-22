import 'package:drivelife/api/brands_api.dart';
import 'package:drivelife/data/vehicle_makes.dart';
import 'package:drivelife/widgets/interests/brand_picker.dart';
import 'package:flutter_test/flutter_test.dart';

/// Finding a marque in a list that is now nearly three hundred long.
///
/// The list used to be short enough to scroll. Adding the motorbike
/// marques roughly doubled it, which is what the search box is for -
/// and an unranked "contains" match would make it worse than no search
/// at all, because the thing you typed two letters of would be buried
/// under whatever else happens to contain them.
void main() {
  Brand b(String name) => Brand(id: name.hashCode, name: name, slug: name);

  final brands = [
    b('Lamborghini'),
    b('Morgan'),
    b('Moto Guzzi'),
    b('BMW'),
    b('Harley-Davidson'),
    b('Royal Enfield'),
    b('Marcos'),
    b('Aston Martin'),
  ];

  List<String> names(String query) =>
      brandSearch(brands, query).map((x) => x.name).toList();

  test('an empty search shows everything, in its own order', () {
    expect(brandSearch(brands, ''), same(brands));
  });

  test('whitespace alone is still empty', () {
    expect(brandSearch(brands, '   '), same(brands));
  });

  test('what you typed the start of comes first', () {
    // Aston Martin contains "mar"; Marcos begins with it, so Marcos
    // leads even though Aston Martin is the better known name.
    expect(names('mar'), ['Marcos', 'Aston Martin']);
  });

  test('a match in the middle is still offered', () {
    expect(names('guzzi'), ['Moto Guzzi']);
  });

  test('case does not matter', () {
    expect(names('bmw'), ['BMW']);
    expect(names('BMW'), ['BMW']);
  });

  test('a hyphenated name is found by its second half', () {
    expect(names('davidson'), ['Harley-Davidson']);
  });

  test('nothing matching is an empty list, not everything', () {
    // Falling back to the whole list would read as the search being
    // broken rather than as there being no such marque.
    expect(names('zzzz'), isEmpty);
  });

  test('every match is kept, none dropped', () {
    // Everything but BMW has an "o" in it somewhere.
    expect(names('o').length, 7);
  });

  group('which kind a marque is', () {
    test('a car-only marque is a car', () {
      expect(brandKinds('Vauxhall'), {VehicleType.car});
    });

    test('a bike-only marque is a bike', () {
      expect(brandKinds('Ducati'), {VehicleType.bike});
    });

    test('a marque that builds both is both', () {
      // Hiding Triumph under either toggle would be wrong half the
      // time, and there is nothing in a marque group to say which.
      expect(brandKinds('Triumph'), {VehicleType.car, VehicleType.bike});
      expect(brandKinds('BMW'), {VehicleType.car, VehicleType.bike});
    });

    test('a name on neither list is both, not neither', () {
      // A group somebody created by hand, or a make seeded but never
      // added to the app. The filter must never be the reason a brand
      // cannot be found.
      expect(brandKinds('Scuderia Whatever'), {
        VehicleType.car,
        VehicleType.bike,
      });
    });

    test('case and padding do not matter', () {
      expect(brandKinds('  ducati '), {VehicleType.bike});
      expect(brandKinds('VAUXHALL'), {VehicleType.car});
    });
  });

  group('the kind toggles', () {
    final mixed = [
      b('Vauxhall'),
      b('Ducati'),
      b('Triumph'),
      b('Scuderia Whatever'),
    ];

    List<String> kept(Set<VehicleType> kinds) =>
        brandsOfKind(mixed, kinds).map((x) => x.name).toList();

    test('both on is everything, untouched', () {
      expect(brandsOfKind(mixed, {...VehicleType.values}), same(mixed));
    });

    test('both off is everything too', () {
      // Two controls that between them can empty the panel is a state
      // somebody can get stuck in.
      expect(brandsOfKind(mixed, const {}), same(mixed));
    });

    test('cars only keeps the cars, the shared and the unknown', () {
      expect(kept({VehicleType.car}), [
        'Vauxhall',
        'Triumph',
        'Scuderia Whatever',
      ]);
    });

    test('bikes only keeps the bikes, the shared and the unknown', () {
      expect(kept({VehicleType.bike}), [
        'Ducati',
        'Triumph',
        'Scuderia Whatever',
      ]);
    });

    test('nothing can be hidden by both toggles at once', () {
      // Whatever a brand is, one of the two single-kind views shows it.
      for (final brand in mixed) {
        final inCars = kept({VehicleType.car}).contains(brand.name);
        final inBikes = kept({VehicleType.bike}).contains(brand.name);

        expect(inCars || inBikes, isTrue, reason: brand.name);
      }
    });
  });
}
