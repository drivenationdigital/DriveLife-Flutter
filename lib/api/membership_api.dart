import 'dart:convert';

import 'package:drivelife/config/api_config.dart';
import 'package:drivelife/models/membership_details.dart';
import 'package:drivelife/models/partner_discount.dart';
import 'package:drivelife/models/plus_event.dart';
import 'package:drivelife/services/auth_service.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// GET app/v2/membership/me - what the SERVER says this person is.
///
/// The server holds a row per member, written from a receipt it
/// validated with Apple itself over TLS. That makes it the only
/// answer worth trusting the day a benefit is worth money, so it
/// outranks anything this handset's store reports. See
/// [MembershipProvider] for the ordering.
class MembershipApi {
  static final AuthService _auth = AuthService();

  /// What the server holds for the signed-in person, or null.
  ///
  /// Null is "the server granted nothing", and covers every way that
  /// can happen: signed out, unreachable, a malformed answer, and a
  /// server that says 'none'. Null leaves the store's word standing,
  /// which is the important half: a flat API or a dropped connection
  /// can never take somebody's membership away mid-flight.
  ///
  /// shortcut: a server 'none' is read as "nothing to say" rather
  /// than "not a member", because the app does not call
  /// membership/link yet - so the server has never been told about an
  /// on-device purchase and would deny every real subscriber. Make
  /// 'none' authoritative the same day link is wired, or a rooted
  /// handset keeps a free membership for good.
  static Future<MembershipDetails?> fetchMembership({
    @visibleForTesting http.Client? client,
    @visibleForTesting String? token,
  }) async {
    final transport = client ?? http.Client();

    try {
      // Inside the try, not before it: this runs unprompted at launch
      // on a background path, and secure storage throwing there would
      // be an unhandled async error rather than a free membership.
      final bearer = token ?? await _auth.getToken();

      if (bearer == null || bearer.isEmpty) return null;

      final response = await transport.get(
        Uri.parse('${ApiConfig.baseUrl}/wp-json/app/v2/membership/me'),
        headers: {
          'Accept': 'application/json',
          'Authorization': 'Bearer $bearer',
        },
      );

      if (response.statusCode != 200) {
        // 401 is the ordinary answer for a stale token and not worth
        // logging; anything else is worth seeing while this is new.
        if (response.statusCode != 401) {
          debugPrint(
            'MembershipApi.fetchMembership: '
            '${response.statusCode} ${response.body}',
          );
        }

        return null;
      }

      final body = jsonDecode(response.body);

      if (body is! Map) return null;

      // Which tier a name grants, and which grant nothing, lives in
      // MembershipDetails.fromJson - one place, so the paywall and the
      // card cannot come to different conclusions about the same
      // answer.
      return MembershipDetails.fromJson(Map<String, dynamic>.from(body));
    } catch (e) {
      debugPrint('MembershipApi.fetchMembership: $e');

      return null;
    }
  }

  /// GET app/v2/membership/events - the events worth a member's
  /// attention, nearest first where we know where they are.
  ///
  /// The token is sent when there is one, and only adds `going` to the
  /// answer. Without it the list is identical and still public: the
  /// Plus screen is also the sales pitch, so somebody who has not
  /// joined still sees what they would get.
  ///
  /// An empty list is a real answer - there may genuinely be no member
  /// events on - so failure is reported as null and the caller keeps
  /// whatever it had rather than drawing "nothing on".
  static Future<List<PlusEvent>?> fetchEvents({
    http.Client? client,
    String? site,
  }) async {
    final transport = client ?? http.Client();

    try {
      final query = <String, String>{};

      if (site != null && site.isNotEmpty) query['site'] = site;

      // Where this person last was, as every other events call reads
      // it. Absent or malformed means no distance and date order,
      // which is the right answer rather than a failure.
      final user = await _auth.getUser();
      final place = user?['last_location'];

      if (place is Map) {
        final lat = double.tryParse('${place['latitude']}');
        final lng = double.tryParse('${place['longitude']}');

        if (lat != null && lng != null) {
          query['lat'] = '$lat';
          query['lng'] = '$lng';
        }
      }

      final headers = {'Accept': 'application/json'};
      final bearer = await _auth.getToken();

      if (bearer != null && bearer.isNotEmpty) {
        headers['Authorization'] = 'Bearer $bearer';
      }

      // Timed out, because the tab holds a skeleton up until this
      // answers. Without it a stalled connection is a screen that
      // shimmers for ever rather than one that gives up and shows
      // what it has.
      final response = await transport
          .get(
            Uri.parse(
              '${ApiConfig.baseUrl}/wp-json/app/v2/membership/events',
            ).replace(queryParameters: query.isEmpty ? null : query),
            headers: headers,
          )
          .timeout(const Duration(seconds: 15));

      if (response.statusCode != 200) {
        debugPrint('MembershipApi.fetchEvents: ${response.statusCode}');

        return null;
      }

      final body = jsonDecode(response.body);

      if (body is! Map || body['success'] != true) return null;

      final rows = body['events'];

      if (rows is! List) return null;

      // Each row is parsed on its own and a broken one is dropped: one
      // event missing its title should cost that row, not the tab.
      return rows
          .whereType<Map<String, dynamic>>()
          .map(PlusEvent.fromJson)
          .nonNulls
          .toList();
    } catch (e) {
      debugPrint('MembershipApi.fetchEvents: $e');

      return null;
    }
  }

  /// GET app/v2/membership/offers - the partner discounts.
  ///
  /// ── WHY THE TOKEN MATTERS MORE HERE THAN ON EVENTS ────────────────
  ///
  /// The list itself is public, same as events: the headline values for
  /// all three tiers come back signed out, because that is the sales
  /// pitch. What the token buys is the redemption field. The server
  /// reads the caller's own membership row and puts exactly that tier's
  /// discount code in the answer - no token, no codes, and never
  /// another tier's.
  ///
  /// So an offer parsed from a signed-out answer has a redemption of
  /// all nulls. That is correct, not a parse failure: there is no
  /// account to redeem it against. RedeemScreen is only reachable from
  /// a signed-in session.
  ///
  /// Null is failure and an empty list is a real answer, as with
  /// [fetchEvents] - a caller that cannot tell them apart would replace
  /// a good list with "no offers" the moment the wifi drops.
  static Future<List<PartnerDiscount>?> fetchOffers({
    http.Client? client,
  }) async {
    final transport = client ?? http.Client();

    try {
      final headers = {'Accept': 'application/json'};
      final bearer = await _auth.getToken();

      if (bearer != null && bearer.isNotEmpty) {
        headers['Authorization'] = 'Bearer $bearer';
      }

      // Timed out for the same reason events is: the tab holds a
      // skeleton up until this answers.
      final response = await transport
          .get(
            Uri.parse('${ApiConfig.baseUrl}/wp-json/app/v2/membership/offers'),
            headers: headers,
          )
          .timeout(const Duration(seconds: 15));

      if (response.statusCode != 200) {
        debugPrint('MembershipApi.fetchOffers: ${response.statusCode}');

        return null;
      }

      final body = jsonDecode(response.body);

      if (body is! Map || body['success'] != true) return null;

      final rows = body['offers'];

      if (rows is! List) return null;

      return rows
          .whereType<Map<String, dynamic>>()
          .map(PartnerDiscount.fromJson)
          .nonNulls
          .toList();
    } catch (e) {
      debugPrint('MembershipApi.fetchOffers: $e');

      return null;
    }
  }
}
