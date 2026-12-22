import 'package:drivelife/widgets/rate_prompt.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// When the rating question is allowed to appear.
///
/// All of the behaviour anybody will complain about is in the dates:
/// asked too early it reaches people who have not used the app, and
/// got wrong in the other direction it becomes a popup on every
/// launch that no answer gets rid of. The dialog itself is two
/// buttons.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  final day1 = DateTime(2026, 3, 1, 9);

  test('a new install is not asked - the first run starts the clock', () async {
    expect(await RatePrompt.isDue(now: day1), isFalse);

    // Still not due the same day, now that the clock is running.
    expect(
      await RatePrompt.isDue(now: day1.add(const Duration(hours: 6))),
      isFalse,
    );
  });

  test('the day before it is due, it stays quiet', () async {
    await RatePrompt.isDue(now: day1);

    expect(
      await RatePrompt.isDue(now: day1.add(const Duration(days: 1))),
      isFalse,
    );
  });

  test('two days after the first run, it asks', () async {
    await RatePrompt.isDue(now: day1);

    expect(
      await RatePrompt.isDue(now: day1.add(const Duration(days: 2))),
      isTrue,
    );
  });

  test('not now puts it two days out, not away', () async {
    await RatePrompt.isDue(now: day1);

    final asked = day1.add(const Duration(days: 2));
    expect(await RatePrompt.isDue(now: asked), isTrue);

    await RatePrompt.snooze(now: asked);

    expect(
      await RatePrompt.isDue(now: asked.add(const Duration(days: 1))),
      isFalse,
    );
    expect(
      await RatePrompt.isDue(now: asked.add(const Duration(days: 2))),
      isTrue,
    );
  });

  test('not now can be answered over and over', () async {
    await RatePrompt.isDue(now: day1);

    var when = day1;

    for (var i = 0; i < 5; i++) {
      when = when.add(const Duration(days: 2));

      expect(
        await RatePrompt.isDue(now: when),
        isTrue,
        reason: 'snooze ${i + 1} should come back around',
      );

      await RatePrompt.snooze(now: when);
    }
  });

  test('a rating ends it, however long it has been', () async {
    await RatePrompt.isDue(now: day1);
    await RatePrompt.rated();

    expect(
      await RatePrompt.isDue(now: day1.add(const Duration(days: 365))),
      isFalse,
    );
  });
}
