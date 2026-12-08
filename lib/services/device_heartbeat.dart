import 'package:drivelife/api/profile_api.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Registers a device token, and remembers the last one that worked.
///
/// ── WHY THIS EXISTS ───────────────────────────────────────────────
///
/// `ce_app_devices.last_active` is the only thing keeping anybody in
/// the broadcast audience: `dl_notify_audience()` takes rows active in
/// the last sixty days and nothing else. And that column is written in
/// exactly one place -- `associate_user_with_device()` -- so if the app
/// fails to call it, the row goes stale and the person silently leaves
/// every broadcast while looking perfectly healthy in the database.
///
/// Which is what happened. The call sat at the end of a chain that had
/// to get through a permission request and then `getToken()`, and on
/// iOS `getToken()` polls for an APNs token ten times with a second
/// between each. On a handset where that token is slow or absent --
/// restored from a backup, background refresh off, a bad network at
/// launch -- the chain failed on EVERY launch, silently, forever.
/// Sixty days later the person could play Guess the Car daily and
/// never be sent it: 168 of them, when this was finally measured.
///
/// So the check-in no longer waits for a NEW token. It sends the last
/// one that worked, immediately, and lets the hunt for a fresher one
/// happen afterwards. A token this install has already registered is a
/// far better thing to send than nothing at all, and it is the same
/// token the server already has -- the point of the call is the
/// timestamp, not the string.
class DeviceHeartbeat {
  const DeviceHeartbeat._();

  @visibleForTesting
  static const String tokenSlot = 'dl_device_token_registered';

  /// The last token the server accepted from this install.
  ///
  /// Null before the first successful registration, which is the only
  /// state where a launch genuinely has nothing to send.
  static Future<String?> remembered() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString(tokenSlot);

      return (token == null || token.isEmpty) ? null : token;
    } catch (e) {
      debugPrint('[Heartbeat] could not read the remembered token: $e');

      return null;
    }
  }

  /// Forgets it. For sign-out, so the next account does not check in
  /// against a token the server has since moved.
  static Future<void> forget() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(tokenSlot);
    } catch (e) {
      debugPrint('[Heartbeat] could not forget the token: $e');
    }
  }

  /// Tells the server this device is alive, and whose it is.
  ///
  /// Returns true when the server took it. Only then is the token
  /// remembered: remembering one the server refused would mean every
  /// later launch cheerfully re-sending a string that has never worked.
  ///
  /// Never throws. A check-in that fails is the status quo, not an
  /// error worth taking a launch down for.
  static Future<bool> checkIn({
    required int userId,
    required String? token,
    @visibleForTesting
    Future<Map<String, dynamic>?> Function({
      required int userId,
      required String deviceToken,
    })? associate,
  }) async {
    if (userId <= 0 || token == null || token.isEmpty) return false;

    try {
      final send = associate ?? ProfileAPI.associateDeviceWithUser;

      final result = await send(userId: userId, deviceToken: token);

      // The endpoint answers 200 with success:false for a refusal, so
      // a non-null body is not by itself a yes.
      if (result == null || result['success'] != true) {
        debugPrint('[Heartbeat] the server did not take the device token');

        return false;
      }

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(tokenSlot, token);

      return true;
    } catch (e) {
      debugPrint('[Heartbeat] check-in failed: $e');

      return false;
    }
  }
}
