import 'dart:convert';

import 'package:drivelife/config/app_environment.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Whether to offer the recap, and in what words.
///
/// ── WHY THIS IS NOT A FLAG IN THE APP ──────────────────────────────
///
/// It was: FeatureFlags.recap, a compile-time constant. Turning the
/// recap off therefore meant a release, and the moment you want it off
/// is usually the moment something is wrong with somebody's numbers -
/// which is the worst possible time to be waiting on App Store review.
///
/// It is also seasonal. On in December, off in February, every year,
/// and neither of those is worth a build.
@immutable
class RecapConfig {
  const RecapConfig({
    required this.enabled,
    required this.title,
    required this.subtitle,
    required this.year,
  });

  final bool enabled;
  final String title;
  final String subtitle;
  final int year;

  /// What to show before the server has answered, and what to fall
  /// back to when it cannot be reached.
  ///
  /// Off. A tile that appears because a request failed is a tile
  /// nobody chose to show, and the recap is a thing you launch rather
  /// than a thing that happens.
  static const RecapConfig hidden = RecapConfig(
    enabled: false,
    title: '',
    subtitle: '',
    year: 0,
  );

  factory RecapConfig.fromMap(Map<String, dynamic> map) {
    final year = map['year'];

    return RecapConfig(
      enabled: map['enabled'] == true,
      title: '${map['title'] ?? ''}'.trim(),
      subtitle: '${map['subtitle'] ?? ''}'.trim(),
      year: year is int ? year : int.tryParse('${year ?? ''}') ?? 0,
    );
  }

  /// Everything needed to draw the tile.
  bool get usable => enabled && title.isNotEmpty;
}

class RecapConfigAPI {
  static String get _base => AppEnvironment.wordpressBase;

  /// Asks whether there is a recap to offer.
  ///
  /// Cheap on purpose - the home screen asks on every launch to decide
  /// whether to draw a tile, and it must not pay for a year of
  /// aggregates to find out the answer is no.
  ///
  /// Never throws. Anything other than a clear yes is a no.
  static Future<RecapConfig> get() async {
    try {
      final response = await http
          .get(
            Uri.parse('$_base/wp-json/app/v2/recap/config'),
            headers: {'Content-Type': 'application/json'},
          )
          .timeout(const Duration(seconds: 8));

      if (response.statusCode != 200) return RecapConfig.hidden;

      final body = jsonDecode(response.body);

      if (body is! Map) return RecapConfig.hidden;

      return RecapConfig.fromMap(Map<String, dynamic>.from(body));
    } catch (e) {
      debugPrint('[recap] config failed: $e');

      return RecapConfig.hidden;
    }
  }
}
