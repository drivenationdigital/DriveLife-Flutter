import 'package:drivelife/api/social_api.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/providers/user_provider.dart';
import 'package:drivelife/services/social_identity.dart';
import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';
import 'package:provider/provider.dart';

/// The lock in front of a vehicle's paperwork.
///
/// ── WHAT IS BEING LOCKED, AND AGAINST WHOM ─────────────────────────
///
/// An insurance certificate carries a name, an address and a
/// registration; a V5C is most of what somebody needs to pretend to be
/// the keeper of a car. The person this guards against is whoever is
/// holding the phone and is not its owner - a borrowed phone, a stolen
/// one, a nosy passenger.
///
/// It is NOT a defence against anybody who has the server or the
/// bucket. The bytes are not encrypted yet and this changes nothing
/// about that.
///
/// ── WHICH QUESTION GETS ASKED ──────────────────────────────────────
///
///   1. The phone's own lock: Face ID, a fingerprint, or failing those
///      the passcode or pattern. `biometricOnly` is false deliberately
///      - a phone with a PIN and no fingerprint reader still has a
///      perfectly good question to ask, and refusing to use it would
///      send those people down the fallback below for no reason.
///   2. Only when the phone has NO lock at all: the account. A
///      password, or Apple's or Google's sheet for an account created
///      with one, which has a random password nobody has ever seen.
///      This is the same proof the delete-account screen asks for.
///
/// There is no app-level PIN and no "remember for 30 days". The phone
/// already solved this and the people who have not set a lock on their
/// phone are not the people who will set one here.
class DocumentLock {
  const DocumentLock._();

  /// Swapped in widget tests, which have no secure enclave and no
  /// server. Returning true is "they proved it".
  @visibleForTesting
  static Future<bool> Function(BuildContext context, String reason)?
  debugUnlock;

  /// Ask. True means proved, now.
  ///
  /// False covers both "could not" and "would not", on purpose: a
  /// cancelled Face ID prompt and a wrong password leave the caller
  /// doing exactly the same thing, which is not showing the documents.
  /// Anything worth saying has already been said in a dialog or a
  /// toast by the time this returns.
  static Future<bool> unlock(
    BuildContext context, {
    String reason = 'Unlock to see your vehicle documents',
  }) async {
    final override = debugUnlock;
    if (override != null) return override(context, reason);

    try {
      return await LocalAuthentication().authenticate(
        localizedReason: reason,
        // Backgrounded mid-prompt is not a refusal: iOS and Android
        // both take the app away to show their own sheet in some
        // configurations.
        persistAcrossBackgrounding: true,
      );
    } on LocalAuthException catch (e) {
      switch (e.code) {
        // Changed their mind, or the system took the prompt away. Not
        // a failure and not worth a message.
        case LocalAuthExceptionCode.userCanceled:
        case LocalAuthExceptionCode.systemCanceled:
        case LocalAuthExceptionCode.timeout:
        case LocalAuthExceptionCode.authInProgress:
          return false;

        // No fingerprint, no passcode, no hardware, or a plugin that
        // is not there at all. Nothing on the phone can answer, so the
        // account is asked instead.
        default:
          if (!context.mounted) return false;
          return _proveWithAccount(context);
      }
    } catch (e) {
      // MissingPluginException on a platform without the plugin, and
      // anything else unforeseen. Falling through to the account keeps
      // the documents reachable rather than locking their owner out.
      debugPrint('[DocumentLock] device auth unavailable: $e');

      if (!context.mounted) return false;
      return _proveWithAccount(context);
    }
  }

  /// The fallback, for a phone with no lock of its own.
  static Future<bool> _proveWithAccount(BuildContext context) async {
    final user = context.read<UserProvider>().user;
    final createdWith = user?.socialCreatedWith;

    // Created with Apple or Google: there is no password its owner has
    // ever seen, so the provider's sheet is the only question that can
    // be answered. Linked-to is not created-with - somebody who has had
    // a password for years and once tapped "Continue with Google" still
    // types their password.
    if (createdWith != null && createdWith.isNotEmpty) {
      return _proveWithProvider(context, createdWith);
    }

    final password = await _askForPassword(context);

    if (password == null || password.isEmpty || !context.mounted) {
      return false;
    }

    final result = await SocialApi.verifyIdentity(password: password);

    if (!result.success && context.mounted) {
      _say(context, result.message);
    }

    return result.success;
  }

  static Future<bool> _proveWithProvider(
    BuildContext context,
    String provider,
  ) async {
    final label = SocialIdentity.label(provider);

    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: Colors.white,
        title: const Text(
          'Confirm it is you',
          style: TextStyle(color: Colors.black),
        ),
        content: Text(
          'This phone has no screen lock, so your documents are behind '
          '$label instead.\n\nSetting a passcode or fingerprint on this '
          'phone is quicker, and it is what we will ask for once it is '
          'there.',
          style: const TextStyle(color: Colors.black87),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text('Continue with $label'),
          ),
        ],
      ),
    );

    if (go != true || !context.mounted) return false;

    try {
      final token = await SocialIdentity.forProvider(provider);

      if (token == null || !context.mounted) return false;

      final result = await SocialApi.verifyIdentity(
        provider: provider,
        idToken: token.idToken,
      );

      if (!result.success && context.mounted) {
        _say(context, result.message);
      }

      return result.success;
    } catch (e) {
      debugPrint('[DocumentLock] $provider re-auth threw: $e');

      // Backing out of Apple's or Google's sheet is not a failure.
      if (SocialIdentity.isCancellation(e) || !context.mounted) return false;

      _say(context, 'Could not confirm that sign-in. Please try again.');

      return false;
    }
  }

  static Future<String?> _askForPassword(BuildContext context) {
    final controller = TextEditingController();

    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: Colors.white,
        title: const Text(
          'Your password',
          style: TextStyle(color: Colors.black),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'This phone has no screen lock, so your documents are '
              'behind your account password instead.',
              style: TextStyle(color: Colors.black87),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: controller,
              obscureText: true,
              autofocus: true,
              style: const TextStyle(color: Colors.black),
              decoration: const InputDecoration(
                labelText: 'Password',
                labelStyle: TextStyle(color: Colors.black54),
              ),
              onSubmitted: (value) => Navigator.pop(context, value),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text(
              'Unlock',
              style: TextStyle(
                color: Color(ThemeProvider.PRIMARY_COLOR_CODE),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  static void _say(BuildContext context, String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }
}
