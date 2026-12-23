import 'package:drivelife/models/membership_tier.dart';
import 'package:intl/intl.dart';

/// An event with something in it for a member.
///
/// Comes from `GET app/v2/membership/events`, which lists the events
/// carrying any of the three ACF fields a member cares about: the
/// tiers it is exclusive to, and a discount percentage per tier.
///
/// The server sends the same row the rest of the app's event lists use,
/// so most of these fields are the ordinary event ones.
class PlusEvent {
  final int id;
  final String title;
  final String venue;

  /// A Cloudflare URL, or empty when the event has no cover and no
  /// region fallback. Empty draws the placeholder block, never a
  /// broken image.
  final String image;

  /// "Sun 3 Jan · 8am", ready to draw. Formatted here rather than in
  /// the widget because it needs the date AND the time, and either can
  /// be missing.
  final String when;

  /// The tiers this event is exclusive to, empty when it is open to
  /// everybody. Read literally from the multi-select: an event ticked
  /// 'supercharged' alone is a top tier event, and one for both tiers
  /// has both ticked. Nothing here treats one tier as outranking the
  /// other - see the endpoint for why.
  final Set<MembershipTier> exclusiveTo;

  /// The percentage each tier saves. Absent or 0 means nothing off.
  final Map<MembershipTier, int> discounts;

  /// Whether the event sells a ticket at all. A discount is only shown
  /// where there is something to buy: "20% off" on an event with no
  /// ticket is a promise nobody can collect.
  final bool hasTickets;

  /// Miles from the person, or null when either end has no position.
  final double? distance;

  /// Whether this person is down as attending - which covers both
  /// tapping "going" and buying a ticket, because the ticket sync puts
  /// a buyer in the same table.
  final bool going;

  /// The row exactly as the server sent it, for handing to
  /// EventDetailScreen, which takes the app's ordinary event map.
  final Map<String, dynamic> raw;

  const PlusEvent({
    required this.id,
    required this.title,
    required this.venue,
    required this.image,
    required this.when,
    required this.exclusiveTo,
    required this.discounts,
    required this.hasTickets,
    required this.distance,
    required this.going,
    required this.raw,
  });

  /// What [tier] saves here, 0 when nothing.
  int discountFor(MembershipTier tier) => discounts[tier] ?? 0;

  /// Whether [tier] gets in. An event with no exclusivity admits
  /// everybody, including people who have never paid us anything.
  bool admits(MembershipTier tier) =>
      exclusiveTo.isEmpty || exclusiveTo.contains(tier);

  /// Whether this event is worth a gold border and a tag, seen as
  /// [tier]. A discount with no ticket to spend it on is not.
  bool offersSomethingTo(MembershipTier tier) =>
      exclusiveTo.isNotEmpty || (hasTickets && discountFor(tier) > 0);

  /// "Members save 20%", or null when there is nothing to say.
  String? savingFor(MembershipTier tier) {
    if (!hasTickets) return null;

    final percent = discountFor(tier);

    return percent > 0 ? 'Members save $percent%' : null;
  }

  /// "Members only", or "SuperCharged only" where exactly one tier is
  /// named - which is the difference between an event somebody can
  /// join to attend and one they cannot.
  String? get exclusiveLabel {
    if (exclusiveTo.isEmpty) return null;

    return exclusiveTo.length == 1
        ? '${exclusiveTo.first.label} only'
        : 'Members only';
  }

  /// "12.4 mi", or null when there is no distance to show.
  String? get away {
    final miles = distance;

    if (miles == null) return null;

    // Under ten miles the decimal is the useful part; past that it is
    // noise on a number nobody drives to the tenth of a mile.
    return miles < 10
        ? '${miles.toStringAsFixed(1)} mi'
        : '${miles.round()} mi';
  }

  static PlusEvent? fromJson(Map<String, dynamic> json) {
    final id = int.tryParse('${json['id']}') ?? 0;
    final title = '${json['name'] ?? ''}'.trim();

    // An event with no id cannot be opened and one with no name cannot
    // be read. Either means the row is broken, not that it is free of
    // a field - so it is dropped rather than drawn blank.
    if (id == 0 || title.isEmpty) return null;

    return PlusEvent(
      id: id,
      title: title,
      venue: '${json['location'] ?? ''}'.trim(),
      image: '${json['thumbnail'] ?? ''}'.trim(),
      when: _when('${json['starts_on'] ?? ''}', '${json['start_time'] ?? ''}'),
      exclusiveTo: _tiers(json['member_exclusive']),
      discounts: _discounts(json['member_discount']),
      hasTickets: json['has_tickets'] == true,
      distance: _miles(json['distance']),
      going: json['going'] == true,
      raw: json,
    );
  }

  /// The tiers named by `member_exclusive`.
  ///
  /// A list of tier names is what the current server sends. A bare
  /// true is what the FIRST version of this endpoint sent, before the
  /// field became a multi-select, and is read as both tiers so a
  /// half-deployed server does not drop the badge.
  static Set<MembershipTier> _tiers(Object? value) {
    if (value == true) {
      return {MembershipTier.plus, MembershipTier.supercharged};
    }

    if (value is! List) return const {};

    return value.map((name) => _tier('$name')).nonNulls.toSet();
  }

  /// The percentage per tier.
  ///
  /// A map keyed by tier name now; a single number on the older
  /// server, which applied to every member, so it is spread across
  /// both tiers rather than lost.
  static Map<MembershipTier, int> _discounts(Object? value) {
    if (value is Map) {
      final out = <MembershipTier, int>{};

      value.forEach((name, percent) {
        final tier = _tier('$name');

        if (tier != null) out[tier] = int.tryParse('$percent') ?? 0;
      });

      return out;
    }

    final flat = int.tryParse('${value ?? 0}') ?? 0;

    return flat > 0
        ? {MembershipTier.plus: flat, MembershipTier.supercharged: flat}
        : const {};
  }

  /// Matched by name against the enum, so a tier this build has never
  /// heard of is ignored rather than guessed at.
  static MembershipTier? _tier(String name) {
    for (final candidate in MembershipTier.values) {
      if (candidate.isMember && candidate.name == name) return candidate;
    }

    return null;
  }

  static double? _miles(Object? value) {
    if (value == null) return null;

    final miles = double.tryParse('$value');

    // A negative distance is nonsense, not a near miss.
    return (miles == null || miles < 0) ? null : miles;
  }

  /// "Sun 3 Jan · 8am" from a Y-m-d date and whatever ACF holds as the
  /// time, which is a free-text field and has held "8:00 am", "08:00"
  /// and "" over the years.
  static String _when(String startsOn, String startTime) {
    final date = DateTime.tryParse(startsOn);
    final time = _tidyTime(startTime);

    if (date == null) return time;

    final day = DateFormat('EEE d MMM').format(date);

    return time.isEmpty ? day : '$day · $time';
  }

  /// "8:00 am" reads as "8am" on a row this narrow, and ACF's time
  /// picker stores a 24 hour clock, so "18:00" has to become "6pm"
  /// rather than being shown as a timetable entry.
  ///
  /// Anything that is not a time we recognise is passed through
  /// untouched rather than dropped - a venue writing "doors at 6"
  /// should still show it.
  static String _tidyTime(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return '';

    final match = RegExp(
      r'^(\d{1,2})[:.](\d{2})\s*([ap]\.?m\.?)?$',
      caseSensitive: false,
    ).firstMatch(text);

    if (match == null) return text;

    var hour = int.parse(match.group(1)!);
    final minute = match.group(2)!;
    var suffix = (match.group(3) ?? '').replaceAll('.', '').toLowerCase();

    if (suffix.isEmpty) {
      // No am/pm means ACF wrote it, and ACF writes 24 hour: 18:00 is
      // the evening, not the morning.
      if (hour > 23) return text;

      suffix = hour < 12 ? 'am' : 'pm';
      hour = hour % 12;
      if (hour == 0) hour = 12;
    }

    return minute == '00' ? '$hour$suffix' : '$hour:$minute$suffix';
  }
}
