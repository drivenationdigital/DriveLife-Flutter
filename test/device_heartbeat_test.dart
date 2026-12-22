import 'package:drivelife/services/device_heartbeat.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Keeping ce_app_devices.last_active warm.
///
/// This is the column that decides whether anybody is in the broadcast
/// audience at all, and nothing anywhere reports that it has gone
/// stale: the row still says is_active = 1, the person still uses the
/// app, and every broadcast simply passes them by. 168 people were in
/// that state when it was measured. So the assertions here are about
/// the check-in happening at all, and about never recording a token the
/// server did not take.
void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  /// An endpoint that says yes, recording what it was asked.
  _Server accepting() => _Server();

  group('remembering the token', () {
    test('nothing is remembered before the first check-in', () async {
      expect(await DeviceHeartbeat.remembered(), isNull);
    });

    test('a token the server took is remembered', () async {
      final server = accepting();

      final ok = await DeviceHeartbeat.checkIn(
        userId: 17245,
        token: 'tok-abc',
        associate: server.send,
      );

      expect(ok, isTrue);
      expect(await DeviceHeartbeat.remembered(), 'tok-abc');
    });

    test('a token the server REFUSED is not remembered', () async {
      // The endpoint answers 200 with success:false for a refusal, so
      // a body is not a yes. Remembering one would mean every later
      // launch re-sending a string that has never worked.
      final ok = await DeviceHeartbeat.checkIn(
        userId: 17245,
        token: 'tok-bad',
        associate: ({required int userId, required String deviceToken}) async =>
            <String, dynamic>{'success': false, 'message': 'nope'},
      );

      expect(ok, isFalse);
      expect(await DeviceHeartbeat.remembered(), isNull);
    });

    test('a check-in that threw is not remembered either', () async {
      final ok = await DeviceHeartbeat.checkIn(
        userId: 17245,
        token: 'tok-abc',
        associate: ({required int userId, required String deviceToken}) async =>
            throw Exception('offline'),
      );

      expect(ok, isFalse);
      expect(await DeviceHeartbeat.remembered(), isNull);
    });

    test('an earlier good token survives a later failure', () async {
      final server = accepting();

      await DeviceHeartbeat.checkIn(
        userId: 17245,
        token: 'tok-abc',
        associate: server.send,
      );

      await DeviceHeartbeat.checkIn(
        userId: 17245,
        token: 'tok-xyz',
        associate: ({required int userId, required String deviceToken}) async =>
            null,
      );

      // Still the one that worked. The alternative -- clearing it on a
      // failure -- would turn one bad network at launch into a device
      // with nothing to check in with for the next sixty days.
      expect(await DeviceHeartbeat.remembered(), 'tok-abc');
    });

    test('an earlier good token survives a check-in that THREW', () async {
      // Separate from the refusal above on purpose: that one returns
      // from the body, this one lands in the catch, and a catch that
      // tidied up after itself by forgetting the token would leave a
      // device with nothing to check in with the next time it was
      // offline at launch.
      final server = accepting();

      await DeviceHeartbeat.checkIn(
        userId: 17245,
        token: 'tok-abc',
        associate: server.send,
      );

      await DeviceHeartbeat.checkIn(
        userId: 17245,
        token: 'tok-xyz',
        associate: ({required int userId, required String deviceToken}) async =>
            throw Exception('offline'),
      );

      expect(await DeviceHeartbeat.remembered(), 'tok-abc');
    });

    test('signing out forgets it', () async {
      final server = accepting();

      await DeviceHeartbeat.checkIn(
        userId: 17245,
        token: 'tok-abc',
        associate: server.send,
      );

      await DeviceHeartbeat.forget();

      expect(await DeviceHeartbeat.remembered(), isNull);
    });
  });

  group('what will not be sent', () {
    test(
      'no token means no call, rather than a call with an empty one',
      () async {
        var called = false;

        for (final nothing in <String?>[null, '']) {
          final ok = await DeviceHeartbeat.checkIn(
            userId: 17245,
            token: nothing,
            associate:
                ({required int userId, required String deviceToken}) async {
                  called = true;
                  return <String, dynamic>{'success': true};
                },
          );

          expect(ok, isFalse);
        }

        expect(called, isFalse);
      },
    );

    test('no user means no call', () async {
      var called = false;

      final ok = await DeviceHeartbeat.checkIn(
        userId: 0,
        token: 'tok-abc',
        associate: ({required int userId, required String deviceToken}) async {
          called = true;
          return <String, dynamic>{'success': true};
        },
      );

      expect(ok, isFalse);
      expect(called, isFalse);
    });
  });

  group('the launch that used to go silent', () {
    test(
      'a remembered token checks in even when no fresh one arrives',
      () async {
        // The whole bug. getToken() returning null -- the iOS APNs poll
        // giving up after ten seconds -- used to mean last_active was
        // never written, on every launch, forever. The remembered token
        // is one the server has already accepted, so re-sending it is
        // exactly the no-op update the row needs.
        final first = accepting();

        await DeviceHeartbeat.checkIn(
          userId: 17245,
          token: 'tok-abc',
          associate: first.send,
        );

        final later = accepting();
        final known = await DeviceHeartbeat.remembered();

        expect(known, isNotNull, reason: 'there is something to send');

        final ok = await DeviceHeartbeat.checkIn(
          userId: 17245,
          token: known,
          associate: later.send,
        );

        expect(ok, isTrue);
        expect(later.calls.single.token, 'tok-abc');
        expect(later.calls.single.userId, 17245);
      },
    );

    test('a rotated token replaces the remembered one', () async {
      final server = accepting();

      await DeviceHeartbeat.checkIn(
        userId: 17245,
        token: 'tok-old',
        associate: server.send,
      );

      await DeviceHeartbeat.checkIn(
        userId: 17245,
        token: 'tok-new',
        associate: server.send,
      );

      expect(await DeviceHeartbeat.remembered(), 'tok-new');
      expect(server.calls.map((c) => c.token), ['tok-old', 'tok-new']);
    });

    test('a check-in after an account switch names the new account', () async {
      final server = accepting();

      await DeviceHeartbeat.checkIn(
        userId: 17245,
        token: 'tok-abc',
        associate: server.send,
      );

      await DeviceHeartbeat.checkIn(
        userId: 91,
        token: 'tok-abc',
        associate: server.send,
      );

      expect(server.calls.map((c) => c.userId), [17245, 91]);
    });
  });
}

/// Stands in for ProfileAPI.associateDeviceWithUser, and remembers what
/// it was asked so a test can assert the id as well as the token.
class _Server {
  final List<({int userId, String token})> calls =
      <({int userId, String token})>[];

  Future<Map<String, dynamic>?> send({
    required int userId,
    required String deviceToken,
  }) async {
    calls.add((userId: userId, token: deviceToken));

    return <String, dynamic>{'success': true, 'message': 'Device updated'};
  }
}
