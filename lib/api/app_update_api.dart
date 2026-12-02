import 'dart:convert';
import 'dart:io';

import 'package:drivelife/config/app_environment.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

/// Something the server wants to say about updating.
///
/// Every word of it comes from the server - see endpoints/app-update.php
/// and the admin page behind it. Nothing here is written into the app,
/// deliberately: the moment you want to say "update to see your Recap"
/// is the moment the Recap is already live, and a release is the last
/// thing anybody wants to be doing.
@immutable
class AppUpdatePrompt {
  const AppUpdatePrompt({
    required this.id,
    required this.title,
    required this.message,
    required this.cta,
    required this.storeUrl,
    required this.required_,
  });

  /// Which message this is.
  ///
  /// The app remembers the id it last dismissed, so changing the
  /// wording reaches somebody who dismissed the previous one. The
  /// admin bumps it automatically when the text changes.
  final int id;

  final String title;
  final String message;
  final String cta;
  final String storeUrl;

  /// Whether it may be dismissed.
  ///
  /// Trailing underscore because `required` is a Dart keyword.
  final bool required_;

  static int _int(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();

    return int.tryParse('${value ?? ''}') ?? 0;
  }

  factory AppUpdatePrompt.fromMap(Map<String, dynamic> map) => AppUpdatePrompt(
    id: _int(map['id']),
    title: '${map['title'] ?? ''}'.trim(),
    message: '${map['message'] ?? ''}'.trim(),
    cta: '${map['cta'] ?? ''}'.trim().isEmpty
        ? 'Update now'
        : '${map['cta']}'.trim(),
    storeUrl: '${map['store_url'] ?? ''}'.trim(),
    required_: map['required'] == true,
  );

  /// Everything needed to draw it and somewhere to send them.
  bool get usable =>
      title.isNotEmpty && message.isNotEmpty && storeUrl.isNotEmpty;
}

/// "Is there a new version, and what should we say about it?"
class AppUpdateAPI {
  static String get _base => AppEnvironment.wordpressBase;

  /// Asks the server, sending this build's version.
  ///
  /// ── WHY THE COMPARISON IS NOT DONE HERE ────────────────────────
  ///
  /// Because the rule has to be changeable without a release, and a
  /// mechanism that exists to ask people to take releases cannot
  /// itself need one. The app says what it is; the server decides
  /// whether that is old.
  ///
  /// Null means "nothing to say", which is the answer nearly every
  /// time and is never worth reporting as a failure. A prompt that
  /// cannot be fetched is simply not shown.
  ///
  /// Public on purpose: there is nothing personal in the answer, and
  /// an app too old to sign in is exactly the one most likely to need
  /// updating.
  static Future<AppUpdatePrompt?> check() async {
    try {
      final info = await PackageInfo.fromPlatform();

      final uri = Uri.parse('$_base/wp-json/app/v2/app-update').replace(
        queryParameters: {
          'platform': Platform.isAndroid ? 'android' : 'ios',
          'version': info.version,
          'build': info.buildNumber,
        },
      );

      final response = await http
          .get(uri, headers: {'Content-Type': 'application/json'})
          .timeout(const Duration(seconds: 8));

      if (response.statusCode != 200) return null;

      final body = jsonDecode(response.body);

      if (body is! Map || body['should_prompt'] != true) return null;

      final prompt = AppUpdatePrompt.fromMap(Map<String, dynamic>.from(body));

      // A prompt with nowhere to send anybody is worse than silence:
      // they tap it, nothing happens, and the next one gets ignored.
      // The server guards this too; this is the belt to its braces.
      return prompt.usable ? prompt : null;
    } catch (e) {
      debugPrint('[update] check failed: $e');

      return null;
    }
  }
}
