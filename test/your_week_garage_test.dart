import 'package:drivelife/widgets/home/your_week.dart';
import 'package:flutter_test/flutter_test.dart';

/// What a garage card says under the vehicle's name.
///
/// ── WHAT THESE GUARD ────────────────────────────────────────────────
///
/// The line used to be a date — "Upcoming reminder: 21/11/2026" — and
/// the reader did the subtraction. It counts days now, which means the
/// screen is doing arithmetic it did not used to do, and arithmetic
/// that is wrong by one does not throw: it just tells somebody their
/// MOT is a day further off than it is.
///
/// The edges that matter are the ones either side of zero. A reminder
/// due later today is a real state — the loader keeps anything still
/// ahead of now — and "due in 0 days" is not something anybody says.
void main() {
  GarageCar car({DateTime? due, bool isDream = false}) => GarageCar(
    vehicle: const {'id': 1, 'make': 'Ford', 'model': 'Mustang'},
    reminder: due == null
        ? null
        : {'id': 9, 'reminder_date': due.toIso8601String()},
    isDream: isDream,
  );

  DateTime inDays(int days) {
    final now = DateTime.now();
    // Midday, so the comparison cannot be tipped by the hour the test
    // happens to run at.
    return DateTime(now.year, now.month, now.day, 12).add(Duration(days: days));
  }

  group('a car they own', () {
    test('counts the days to the next reminder', () {
      expect(
        YourWeekPanelState.debugCarSubtitle(car(due: inDays(24))),
        'Next reminder due in 24 days',
      );
    });

    test('tomorrow is tomorrow, not "in 1 days"', () {
      expect(
        YourWeekPanelState.debugCarSubtitle(car(due: inDays(1))),
        'Next reminder due tomorrow',
      );
    });

    test('later today is today, not "in 0 days"', () {
      expect(
        YourWeekPanelState.debugCarSubtitle(car(due: inDays(0))),
        'Next reminder due today',
      );
    });

    test('a year out still counts in days', () {
      expect(
        YourWeekPanelState.debugCarSubtitle(car(due: inDays(365))),
        'Next reminder due in 365 days',
      );
    });

    test('nothing due says so rather than nothing at all', () {
      expect(YourWeekPanelState.debugCarSubtitle(car()), 'No reminders set');
    });

    test('an unparseable date is treated as nothing due', () {
      final broken = GarageCar(
        vehicle: const {'id': 1},
        reminder: const {'id': 9, 'reminder_date': 'not a date'},
        isDream: false,
      );

      expect(YourWeekPanelState.debugCarSubtitle(broken), 'No reminders set');
    });
  });

  group('a car they want', () {
    test('says what it is instead of promising a reminder', () {
      // The card must never offer to remind somebody about a car they
      // do not own. The loader never attaches one; this is the second
      // guard, on the words themselves.
      expect(
        YourWeekPanelState.debugCarSubtitle(car(isDream: true)),
        'Dream car',
      );
    });

    test('ignores a reminder even if one somehow arrives', () {
      expect(
        YourWeekPanelState.debugCarSubtitle(
          car(due: inDays(10), isDream: true),
        ),
        'Dream car',
      );
    });
  });
}
