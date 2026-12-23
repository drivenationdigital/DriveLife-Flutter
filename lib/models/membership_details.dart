import 'package:drivelife/models/membership_tier.dart';
import 'package:intl/intl.dart';

/// What the server holds about one person's membership.
///
/// From GET app/v2/membership/me, which reads the `ce_memberships` row
/// written from a receipt the server validated with the store itself.
///
/// ── WHY THIS IS NULL MORE OFTEN THAN YOU WOULD THINK ────────────────
///
/// Only a server that names a real paid tier produces one of these. A
/// signed-out reader, an unreachable API, a malformed answer and a
/// server that says 'none' all come back null, and null means "the
/// server granted nothing" rather than "not a member" - the store's
/// word still stands. See [MembershipProvider].
///
/// So a member whose subscription this server has not been told about
/// yet is a member with no details: they have a tier from the store
/// and no join date anywhere. [PlusMemberCard] draws a dash for each
/// fact rather than inventing one.
class MembershipDetails {
  final MembershipTier tier;

  /// The membership row's own id. One per membership, never reused,
  /// handed out in the order people joined - which is what a member
  /// number is, so nothing separate is stored or generated.
  final int? memberNo;

  final DateTime? joinedAt;

  /// When the current period ends. What that MEANS depends on
  /// [willRenew]: the next billing date, or the day it stops.
  final DateTime? expiresAt;

  final bool willRenew;

  const MembershipDetails({
    required this.tier,
    this.memberNo,
    this.joinedAt,
    this.expiresAt,
    this.willRenew = false,
  });

  /// GET app/v2/membership/me, or null if it grants nothing.
  ///
  /// The tier is matched BY NAME against the enum rather than parsed,
  /// so a tier this build has never heard of grants nothing instead of
  /// guessing - the accident is always upward. `isMember` keeps 'none'
  /// out, which is the shortcut [MembershipApi.fetchMembership]
  /// documents: until the app reports purchases through
  /// membership/link, a server 'none' is ignorance, not a denial.
  static MembershipDetails? fromJson(Map<String, dynamic> json) {
    if (json['success'] != true) return null;

    final named = '${json['tier']}';

    for (final tier in MembershipTier.values) {
      if (!tier.isMember || tier.name != named) continue;

      final no = int.tryParse('${json['member_no']}');

      return MembershipDetails(
        tier: tier,
        // 0 is not a row id, so it is not a member number either.
        memberNo: (no != null && no > 0) ? no : null,
        joinedAt: _date(json['joined_at']),
        expiresAt: _date(json['expires_at']),
        willRenew: json['will_renew'] == true,
      );
    }

    return null;
  }

  /// '004 218'. Padded and grouped so it reads as an identifier at a
  /// glance rather than as a count, and so early members do not get a
  /// card that says 7.
  String get memberNoLabel {
    if (memberNo == null) return '-';

    final digits = memberNo.toString().padLeft(6, '0');

    return '${digits.substring(0, digits.length - 3)} '
        '${digits.substring(digits.length - 3)}';
  }

  /// 'Dec 2026'. No day: nobody shows somebody the date they joined to
  /// the day, and the month is what fits the card.
  String get joinedLabel =>
      joinedAt == null ? '-' : DateFormat('MMM yyyy').format(joinedAt!);

  /// '22 Dec 2027'.
  String get renewsLabel =>
      expiresAt == null ? '-' : DateFormat('d MMM yyyy').format(expiresAt!);

  /// 'Renews' or 'Expires'.
  ///
  /// The same date means opposite things either side of a cancellation,
  /// and somebody who has cancelled is exactly the person who looks at
  /// this card to find out how long they have left. Calling it Renews
  /// there would be a lie on the one card a member shows people.
  String get renewsSubject => willRenew ? 'Renews' : 'Expires';

  /// Parses the ISO-8601 the server sends, and tolerates its nulls.
  static DateTime? _date(Object? value) {
    if (value == null) return null;

    return DateTime.tryParse('$value')?.toLocal();
  }
}
