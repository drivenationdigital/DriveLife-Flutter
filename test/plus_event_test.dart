import 'package:drivelife/models/membership_tier.dart';
import 'package:drivelife/models/plus_event.dart';
import 'package:flutter_test/flutter_test.dart';

/// PlusEvent is built from the events API's own row, so most of its
/// fields are somebody else's shape. What is worth testing is what this
/// model decides: which tier gets in, what each tier saves, whether a
/// discount is worth saying at all, the "when" line it assembles from a
/// date and a free-text time, and what it does with a row that is
/// broken rather than merely sparse.
void main() {
  const plus = MembershipTier.plus;
  const supercharged = MembershipTier.supercharged;

  Map<String, dynamic> row({
    Object? id = 12,
    Object? name = 'JDM Nights',
    Object? location = 'The Motorist',
    Object? thumbnail = 'https://img/1.jpg',
    Object? startsOn = '2027-01-09',
    Object? startTime = '6:00 pm',
    Object? exclusive = const <String>[],
    Object? discount = const {'plus': 0, 'supercharged': 0},
    Object? hasTickets = true,
    Object? distance,
    Object? going = false,
  }) => {
    'id': id,
    'name': name,
    'location': location,
    'thumbnail': thumbnail,
    'starts_on': startsOn,
    'start_time': startTime,
    'member_exclusive': exclusive,
    'member_discount': discount,
    'has_tickets': hasTickets,
    'distance': distance,
    'going': going,
  };

  group('who gets in', () {
    test('no exclusivity admits everybody', () {
      final event = PlusEvent.fromJson(row())!;

      expect(event.exclusiveTo, isEmpty);
      expect(event.admits(MembershipTier.none), isTrue);
      expect(event.admits(plus), isTrue);
      expect(event.exclusiveLabel, isNull);
    });

    test('one tier named is that tier only', () {
      final event = PlusEvent.fromJson(row(exclusive: ['supercharged']))!;

      expect(event.admits(supercharged), isTrue);
      // The whole point of reading the multi-select literally: ticking
      // supercharged alone does NOT let Plus in.
      expect(event.admits(plus), isFalse);
      expect(event.admits(MembershipTier.none), isFalse);
      expect(event.exclusiveLabel, 'SuperCharged only');
    });

    test('both tiers named reads as members only', () {
      final event = PlusEvent.fromJson(
        row(exclusive: ['plus', 'supercharged']),
      )!;

      expect(event.admits(plus), isTrue);
      expect(event.admits(supercharged), isTrue);
      expect(event.admits(MembershipTier.none), isFalse);
      expect(event.exclusiveLabel, 'Members only');
    });

    test("'no' is not a tier", () {
      // The endpoint strips it, but a raw value must not become a
      // badge reading "no only".
      final event = PlusEvent.fromJson(row(exclusive: ['no']))!;

      expect(event.exclusiveTo, isEmpty);
      expect(event.exclusiveLabel, isNull);
    });

    test('a tier this build has not heard of is ignored', () {
      final event = PlusEvent.fromJson(row(exclusive: ['platinum', 'plus']))!;

      expect(event.exclusiveTo, {plus});
    });
  });

  group('what each tier saves', () {
    test('the two tiers can differ', () {
      final event = PlusEvent.fromJson(
        row(discount: {'plus': 10, 'supercharged': 20}),
      )!;

      expect(event.discountFor(plus), 10);
      expect(event.discountFor(supercharged), 20);
      expect(event.savingFor(plus), 'Members save 10%');
      expect(event.savingFor(supercharged), 'Members save 20%');
    });

    test('a tier with nothing off says nothing', () {
      final event = PlusEvent.fromJson(
        row(discount: {'plus': 0, 'supercharged': 20}),
      )!;

      expect(event.savingFor(plus), isNull);
      expect(event.savingFor(supercharged), 'Members save 20%');
    });

    test('a discount sent as text is still a number', () {
      expect(
        PlusEvent.fromJson(row(discount: {'plus': '15'}))!.discountFor(plus),
        15,
      );
    });

    test('a missing map is nothing off, not a crash', () {
      final json = row()..remove('member_discount');
      final event = PlusEvent.fromJson(json)!;

      expect(event.discountFor(plus), 0);
      expect(event.offersSomethingTo(plus), isFalse);
    });
  });

  group('a discount with nothing to buy', () {
    test('is not shown', () {
      // "20% off" on an event with no ticket is a promise nobody can
      // collect.
      final event = PlusEvent.fromJson(
        row(discount: {'plus': 20}, hasTickets: false),
      )!;

      expect(event.discountFor(plus), 20);
      expect(event.savingFor(plus), isNull);
      expect(event.offersSomethingTo(plus), isFalse);
    });

    test('but exclusivity still counts without tickets', () {
      // Getting in at all is the offer, ticket or no ticket.
      final event = PlusEvent.fromJson(
        row(exclusive: ['plus'], hasTickets: false),
      )!;

      expect(event.offersSomethingTo(plus), isTrue);
    });
  });

  group('distance', () {
    test('under ten miles keeps the decimal', () {
      expect(PlusEvent.fromJson(row(distance: 4.25))!.away, '4.3 mi');
    });

    test('past ten miles rounds', () {
      expect(PlusEvent.fromJson(row(distance: 12.4))!.away, '12 mi');
    });

    test('no distance says nothing', () {
      expect(PlusEvent.fromJson(row())!.away, isNull);
    });

    test('a negative distance is nonsense, not a near miss', () {
      expect(PlusEvent.fromJson(row(distance: -3))!.away, isNull);
    });
  });

  group('an older server', () {
    test('a bare true is read as both tiers', () {
      // What the first version of this endpoint sent, before the field
      // became a multi-select.
      expect(PlusEvent.fromJson(row(exclusive: true))!.exclusiveTo, {
        plus,
        supercharged,
      });
    });

    test('a single number applies to both tiers', () {
      final event = PlusEvent.fromJson(row(discount: 10))!;

      expect(event.discountFor(plus), 10);
      expect(event.discountFor(supercharged), 10);
    });
  });

  group('the when line', () {
    test('reads as a day and a time', () {
      expect(PlusEvent.fromJson(row())!.when, 'Sat 9 Jan · 6pm');
    });

    test('keeps the minutes when there are any', () {
      expect(
        PlusEvent.fromJson(row(startTime: '6:30 pm'))!.when,
        'Sat 9 Jan · 6:30pm',
      );
    });

    test('a 24 hour evening becomes the afternoon', () {
      // ACF's time picker writes 24 hour, so "18:00" with no am/pm is
      // the evening. Read as 6am it would send somebody out twelve
      // hours early.
      expect(
        PlusEvent.fromJson(row(startTime: '18:00'))!.when,
        'Sat 9 Jan · 6pm',
      );
      expect(
        PlusEvent.fromJson(row(startTime: '18:30'))!.when,
        'Sat 9 Jan · 6:30pm',
      );
    });

    test('a 24 hour morning loses its leading zero', () {
      expect(
        PlusEvent.fromJson(row(startTime: '09:00'))!.when,
        'Sat 9 Jan · 9am',
      );
    });

    test('midnight and midday are not 0 and 0', () {
      expect(
        PlusEvent.fromJson(row(startTime: '00:30'))!.when,
        'Sat 9 Jan · 12:30am',
      );
      expect(
        PlusEvent.fromJson(row(startTime: '12:00'))!.when,
        'Sat 9 Jan · 12pm',
      );
    });

    test('an impossible hour is left alone', () {
      expect(
        PlusEvent.fromJson(row(startTime: '25:00'))!.when,
        'Sat 9 Jan · 25:00',
      );
    });

    test('words a venue typed are passed through', () {
      expect(
        PlusEvent.fromJson(row(startTime: 'doors at 6'))!.when,
        'Sat 9 Jan · doors at 6',
      );
    });

    test('no time is just the day', () {
      expect(PlusEvent.fromJson(row(startTime: ''))!.when, 'Sat 9 Jan');
    });

    test("ACF's compact date is read as a date", () {
      final event = PlusEvent.fromJson(
        row(startsOn: '20261223', startTime: '09:00'),
      )!;

      expect(event.when, 'Wed 23 Dec · 9am');
    });

    test('an unreadable date leaves the time standing alone', () {
      expect(PlusEvent.fromJson(row(startsOn: ''))!.when, '6pm');
    });
  });

  group('rows that cannot be drawn', () {
    test('no id is dropped', () {
      expect(PlusEvent.fromJson(row(id: 0)), isNull);
      expect(PlusEvent.fromJson(row(id: null)), isNull);
    });

    test('no name is dropped', () {
      expect(PlusEvent.fromJson(row(name: '')), isNull);
      expect(PlusEvent.fromJson(row(name: '   ')), isNull);
    });

    test('a missing cover is kept, with an empty image', () {
      final event = PlusEvent.fromJson(row(thumbnail: null))!;

      expect(event.image, isEmpty);
      expect(event.title, 'JDM Nights');
    });

    test('the raw row is kept for the detail screen', () {
      // EventDetailScreen reads id and site off it and refetches.
      final json = row()..['site'] = 'GB';
      final event = PlusEvent.fromJson(json)!;

      expect(event.raw['site'], 'GB');
      expect(event.raw['id'], 12);
    });
  });
}
