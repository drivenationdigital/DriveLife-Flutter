import 'package:drivelife/data/vehicle_makes.dart';
import 'package:drivelife/models/vehicle_guess.dart';
import 'package:flutter_test/flutter_test.dart';

/// Car or motorbike, and which list of makes goes with it.
///
/// ── WHAT THESE GUARD ────────────────────────────────────────────────
///
/// Eight marques build both - BMW, Honda, KTM, Suzuki, Triumph,
/// Yamaha, Peugeot and Ariel - and those eight are where every bug in
/// this feature will be. A shared name must not disappear from either
/// list, must not throw the dropdown when somebody switches type, and
/// must not make the scan overrule itself about what it was looking at.
void main() {
  group('the two lists', () {
    test('a car-only marque is only on the car list', () {
      expect(kCarMakes, contains('Vauxhall'));
      expect(kBikeMakes, isNot(contains('Vauxhall')));
    });

    test('a bike-only marque is only on the bike list', () {
      expect(kBikeMakes, contains('Ducati'));
      expect(kCarMakes, isNot(contains('Ducati')));
    });

    test('a marque that builds both is on both', () {
      for (final shared in const [
        'BMW',
        'Honda',
        'KTM',
        'Suzuki',
        'Triumph',
        'Yamaha',
        'Peugeot',
        'Ariel',
      ]) {
        expect(kCarMakes, contains(shared), reason: '$shared missing (cars)');
        expect(kBikeMakes, contains(shared), reason: '$shared missing (bikes)');
      }
    });

    test('both end with the same way out', () {
      // Two spellings of "Other" would be two marques to the group
      // rules, which match makes as text.
      expect(kCarMakes.last, kOtherMake);
      expect(kBikeMakes.last, kOtherMake);
    });

    test('neither repeats itself', () {
      expect(kCarMakes.toSet().length, kCarMakes.length);
      expect(kBikeMakes.toSet().length, kBikeMakes.length);
    });

    test('scooters and mopeds count as bikes', () {
      // The list is not only motorcycles: a Vespa and a Super Soco are
      // what plenty of people actually keep.
      expect(kBikeMakes, contains('Vespa'));
      expect(kBikeMakes, contains('Super Soco'));
      expect(kBikeMakes, contains('Lambretta'));
    });

    test('historic marques are kept', () {
      // A garage is as much about the shed as the commute.
      expect(kBikeMakes, contains('BSA'));
      expect(kBikeMakes, contains('Brough Superior'));
      expect(kBikeMakes, contains('Velocette'));
    });
  });

  group('makesFor', () {
    test('a car gets the car list', () {
      expect(makesFor(VehicleType.car), same(kCarMakes));
    });

    test('a bike gets the bike list', () {
      expect(makesFor(VehicleType.bike), same(kBikeMakes));
    });
  });

  group('the combined list', () {
    test('it carries both', () {
      expect(kAllMakes, contains('Vauxhall'));
      expect(kAllMakes, contains('Ducati'));
    });

    test('a shared marque appears once', () {
      // Two identical entries in a dropdown's items is a crash, not a
      // cosmetic problem.
      expect(kAllMakes.where((m) => m == 'Triumph').length, 1);
      expect(kAllMakes.toSet().length, kAllMakes.length);
    });

    test('the way out is still last', () {
      expect(kAllMakes.last, kOtherMake);
    });
  });

  group('the stored value', () {
    test('a bike round-trips', () {
      expect(VehicleType.fromStored('bike'), VehicleType.bike);
      expect(VehicleType.bike.stored, 'bike');
    });

    test('a car round-trips', () {
      expect(VehicleType.fromStored('car'), VehicleType.car);
      expect(VehicleType.car.stored, 'car');
    });

    test('a row from before the column existed is a car', () {
      // Not "unknown". Every vehicle added before this went in through
      // a car-only dropdown, so car is what the data already says.
      expect(VehicleType.fromStored(null), VehicleType.car);
      expect(VehicleType.fromStored(''), VehicleType.car);
    });

    test('whitespace and case do not matter', () {
      expect(VehicleType.fromStored(' BIKE '), VehicleType.bike);
    });

    test('anything unrecognised is a car, not a crash', () {
      expect(VehicleType.fromStored('lorry'), VehicleType.car);
      expect(VehicleType.fromStored(7), VehicleType.car);
    });

    test('the label is what a person would call it', () {
      expect(VehicleType.bike.label, 'Motorbike');
      expect(VehicleType.car.label, 'Car');
    });
  });

  group('what the scan says it saw', () {
    test('it carries the type through', () {
      final guess = VehicleGuess.fromMap(const {
        'make': 'Ducati',
        'model': 'Panigale',
        'vehicle_type': 'bike',
      });

      expect(guess.vehicleType, 'bike');
    });

    test('an older server that sends none leaves it empty', () {
      // Empty is a real answer: the screen falls back to which list the
      // make is on, which is better than assuming car.
      final guess = VehicleGuess.fromMap(const {
        'make': 'Ducati',
        'model': 'Panigale',
      });

      expect(guess.vehicleType, '');
    });

    test('it survives the figures arriving later', () {
      // copyWithStats rebuilds the whole guess; a field left out of it
      // is a field silently lost between the two calls.
      final guess = VehicleGuess.fromMap(const {
        'make': 'Ducati',
        'vehicle_type': 'bike',
      }).copyWithStats(powerBhp: '214');

      expect(guess.vehicleType, 'bike');
      expect(guess.powerBhp, '214');
    });
  });

  group('matching a scan against every make', () {
    String? match(String guess) => VehicleGuess.matchMake(guess, kAllMakes);

    test('a bike marque is found', () {
      expect(match('Ducati'), 'Ducati');
    });

    test('so is one with awkward casing', () {
      expect(match('mv agusta'), 'MV Agusta');
    });

    test('and a car marque still is', () {
      expect(match('Mercedes'), 'Mercedes-Benz');
    });
  });
}
