import 'package:drivelife/api/app_update_api.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the app will and will not put on somebody's home screen.
///
/// The whole point of this mechanism is that the wording lives on the
/// server, which means the app is parsing something an admin typed
/// into a box. These are about the cases where what comes back is not
/// usable - because the failure mode is a tile that says nothing, or
/// goes nowhere, sitting at the top of the home screen.
void main() {
  AppUpdatePrompt parse(Map<String, dynamic> extra) =>
      AppUpdatePrompt.fromMap({
        'id': 3,
        'title': 'Your 2026 Recap is here',
        'message': 'Update the app to see your year on DriveLife.',
        'cta': 'Update now',
        'store_url': 'https://apps.apple.com/app/id123',
        'required': false,
        ...extra,
      });

  group('what is usable', () {
    test('a complete message is', () {
      expect(parse({}).usable, isTrue);
    });

    test('one with nowhere to go is not', () {
      // Worse than silence: they tap it, nothing happens, and the
      // next one gets ignored too.
      expect(parse({'store_url': ''}).usable, isFalse);
    });

    test('one with no words is not', () {
      expect(parse({'title': '', 'message': ''}).usable, isFalse);
      expect(parse({'message': '   '}).usable, isFalse);
    });
  });

  group('the button always says something', () {
    test('an empty one falls back rather than drawing a blank pill', () {
      expect(parse({'cta': ''}).cta, 'Update now');
      expect(parse({'cta': '   '}).cta, 'Update now');
    });

    test('a given one is used', () {
      expect(parse({'cta': 'Get the update'}).cta, 'Get the update');
    });
  });

  group('dismissal turns on the id', () {
    // The app stores the id it dismissed and compares. An id that
    // parsed as zero would be dismissed by every previous dismissal
    // for ever, which is the quiet version of this whole feature not
    // working.
    test('a string id is still a number', () {
      expect(parse({'id': '7'}).id, 7);
    });

    test('a missing id is zero, which no message should rely on', () {
      // Recorded here because it is the one value that silences
      // itself: dismissed >= 0 is true for anybody who has ever
      // dismissed anything. The server always sends one; this is what
      // it means if it ever stops.
      expect(parse({'id': null}).id, 0);
    });
  });

  group('required', () {
    test('is false unless the server says otherwise', () {
      expect(parse({}).required_, isFalse);
      expect(parse({'required': null}).required_, isFalse);

      // Not truthy-parsed on purpose. Only a real boolean true takes
      // somebody's "Not now" away.
      expect(parse({'required': 'yes'}).required_, isFalse);
      expect(parse({'required': 1}).required_, isFalse);
    });

    test('is true when it is true', () {
      expect(parse({'required': true}).required_, isTrue);
    });
  });
}
