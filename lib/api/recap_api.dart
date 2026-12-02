import 'dart:convert';

import 'package:drivelife/config/app_environment.dart';
import 'package:drivelife/screens/recap/recap_stats.dart';
import 'package:drivelife/services/auth_service.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Why a recap could not be shown.
///
/// Three outcomes, because the screen has to say something different
/// for each and "something went wrong" covers none of them well.
enum RecapFailure {
  /// No token. Nothing personal is served to somebody who is not
  /// signed in, and a year is about as personal as this app gets.
  signedOut,

  /// The server answered, but not with a recap - usually because
  /// endpoints/recap.php is not deployed yet.
  unavailable,

  /// The request itself failed. Worth offering a retry, unlike the
  /// other two.
  offline,
}

/// The result of asking for a year.
@immutable
class RecapResult {
  const RecapResult.ok(this.stats) : failure = null;

  const RecapResult.failed(this.failure) : stats = null;

  final RecapStats? stats;
  final RecapFailure? failure;

  bool get ok => stats != null;
}

/// One person's year, counted by the server.
class RecapAPI {
  static final AuthService _auth = AuthService();

  static String get _base => AppEnvironment.wordpressBase;

  /// Ask for a year.
  ///
  /// [year] omitted means the current one. The server clamps anything
  /// outside its range rather than refusing, so a device with a wrong
  /// clock gets a real answer about a real year.
  ///
  /// [fresh] skips the server's cache. For the admin and for testing -
  /// the cache is an hour on the current year and a month on a
  /// finished one, and the ordinary path should always take it.
  static Future<RecapResult> mine({int? year, bool fresh = false}) async {
    final token = await _auth.getToken();

    if (token == null) {
      return const RecapResult.failed(RecapFailure.signedOut);
    }

    try {
      final uri = Uri.parse('$_base/wp-json/app/v2/recap').replace(
        queryParameters: {
          if (year != null) 'year': '$year',
          if (fresh) 'fresh': '1',
        },
      );

      final response = await http.get(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
      );

      if (response.statusCode == 401) {
        return const RecapResult.failed(RecapFailure.signedOut);
      }

      if (response.statusCode != 200) {
        debugPrint('[recap] HTTP ${response.statusCode}');

        return const RecapResult.failed(RecapFailure.unavailable);
      }

      final body = jsonDecode(response.body);

      if (body is! Map || body['recap'] is! Map) {
        return const RecapResult.failed(RecapFailure.unavailable);
      }

      return RecapResult.ok(
        RecapStats.fromMap(Map<String, dynamic>.from(body['recap'])),
      );
    } catch (e) {
      debugPrint('[recap] failed: $e');

      return const RecapResult.failed(RecapFailure.offline);
    }
  }
}
