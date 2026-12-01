import 'dart:convert';

import 'package:drivelife/config/api_config.dart';
import 'package:drivelife/models/creator.dart';
import 'package:drivelife/services/auth_service.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// The YouTube channels DriveLife features.
///
/// ── ONE WRITE, AND IT IS NOT AN ADMIN ONE ───────────────────────────
///
/// Adding a creator, featuring one, flagging the podcast and deleting
/// are done in the data admin tool - see
/// tools/dataadmin-app/dl-watch-admin.php. The REST write endpoints
/// for those still exist and are still admin-gated; nothing here calls
/// them.
///
/// Following is the exception, because it belongs to the person using
/// the app rather than to whoever runs it.
///
/// ── NO SAMPLE FALLBACK ──────────────────────────────────────────────
///
/// VideosAPI stands in with sample data when its endpoint is missing,
/// because that screen had to be looked at before the server existed.
/// This one does the opposite: a failure returns an empty list and the
/// Favourite Creators row hides itself.
///
/// The difference is that an empty creators row is a correct and
/// likely state - a fresh installation has none - whereas invented
/// creators would be invented PEOPLE, with names and faces, which is
/// not something to put on a screen and hope somebody notices is fake.
class CreatorsAPI {
  CreatorsAPI._();

  static String get _base => '${ApiConfig.baseUrl}/wp-json/app/v2';
  static final AuthService _auth = AuthService();

  /// Follows or unfollows. Any signed-in person.
  ///
  /// Explicit rather than a toggle, so two taps racing each other
  /// cannot land on the opposite of what was last on screen.
  ///
  /// Returns whether it worked. The caller has already redrawn
  /// optimistically and puts it back if this is false.
  static Future<bool> setFollowing(int creatorId, bool following) async {
    try {
      final response = await http
          .post(
            Uri.parse('$_base/creators/$creatorId/follow'),
            headers: await _headers(),
            body: jsonEncode({'follow': following}),
          )
          .timeout(ApiConfig.requestTimeout);

      final body = jsonDecode(response.body);

      return response.statusCode == 200 &&
          body is Map &&
          body['success'] == true;
    } catch (e) {
      debugPrint('[creators] follow failed: $e');

      return false;
    }
  }

  static Future<Map<String, String>> _headers() async {
    final token = await _auth.getToken();

    return {
      'Content-Type': 'application/json',
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };
  }

  /// The creators, in the order somebody put them in.
  ///
  /// [featured] narrows it to the Favourite Creators row.
  /// [featured] is the editorial list alone. [home] is that list PLUS
  /// whoever this person follows, with the followed ones first - which
  /// is what the Favourite Creators row wants.
  static Future<List<Creator>> list({
    int limit = 20,
    int offset = 0,
    bool featured = false,
    bool home = false,
    String? search,
  }) async {
    final term = search?.trim() ?? '';

    final uri = Uri.parse('$_base/creators').replace(
      queryParameters: {
        'limit': '$limit',
        if (offset > 0) 'offset': '$offset',
        if (featured) 'featured': '1',
        if (home) 'home': '1',
        if (term.isNotEmpty) 'search': term,
      },
    );

    try {
      final response = await http
          .get(uri, headers: await _headers())
          .timeout(ApiConfig.requestTimeout);

      if (response.statusCode != 200) {
        debugPrint('[creators] HTTP ${response.statusCode}');

        return const [];
      }

      final body = jsonDecode(response.body);

      if (body is! Map || body['data'] is! List) return const [];

      return (body['data'] as List)
          .whereType<Map>()
          .map((row) => Creator.fromJson(Map<String, dynamic>.from(row)))
          // A creator with no name is a row nothing can be drawn
          // for. The server already drops these; this is the belt to
          // its braces.
          .where((creator) => creator.name.isNotEmpty)
          .toList();
    } catch (e) {
      debugPrint('[creators] list failed: $e');

      return const [];
    }
  }

  /// Every creator, however many pages that takes.
  ///
  /// ── WHY THIS IS NOT JUST A BIGGER LIMIT ────────────────────────
  ///
  /// The server caps a page at 100 and ignores anything larger, so
  /// asking for more does not get more - it silently gets 100. The
  /// directory asked for exactly that, which meant creator 101 onwards
  /// existed, were enabled, and could not be found except by typing
  /// their name into the search box.
  ///
  /// Raising the cap would move the cliff rather than remove it. This
  /// walks past it.
  ///
  /// ── WHEN IT STOPS, AND WHY NOT ON A SHORT PAGE ─────────────────
  ///
  /// Only on an EMPTY page. "Fewer rows than I asked for means the
  /// end" is the obvious rule and it is wrong here, because the server
  /// clamps the page size and does not say so: ask for 100 and it
  /// returns 50. That looks exactly like the last page, so the first
  /// version of this stopped after fifty creators and the directory
  /// was still missing everybody after them.
  ///
  /// So the offset advances by what ARRIVED rather than by what was
  /// asked for. Overlapping a page costs a duplicate, which the id set
  /// throws away; striding past one loses people silently, which is
  /// the bug this method exists to fix.
  ///
  /// [maxPages] is the backstop - a bounded wrong answer rather than a
  /// request loop that never ends.
  static Future<List<Creator>> listAll({
    int pageSize = 100,
    int maxPages = 20,
  }) async {
    final all = <Creator>[];
    final seen = <int>{};

    var offset = 0;

    for (var page = 0; page < maxPages; page++) {
      final rows = await list(limit: pageSize, offset: offset);

      if (rows.isEmpty) break;

      // Deduped by id. Paging is only as stable as the sort behind
      // it, and a creator added between two requests shifts every
      // later row by one - which shows the row on the boundary twice.
      var fresh = 0;

      for (final creator in rows) {
        if (seen.add(creator.id)) {
          all.add(creator);
          fresh++;
        }
      }

      offset += rows.length;

      // A page that added nobody means the offset was ignored - a
      // server from before it was understood, answering every page
      // with the first one. Without this, that server costs maxPages
      // requests to learn nothing, on a tab somebody is waiting on.
      if (fresh == 0) break;
    }

    return all;
  }
}
