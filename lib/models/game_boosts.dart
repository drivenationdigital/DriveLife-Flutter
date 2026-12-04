/// What a player can buy in a daily game, and what they already bought.
///
/// ── WHY THE SERVER DECIDES ALL OF THIS ──────────────────────────────
///
/// Every field here is read from the game payload rather than worked
/// out locally, including how many are left this week. The app cannot
/// know: the allowance is a count of rows in ce_game_boosts since
/// Monday, and the same account playing on a second phone has already
/// spent it. Computing it here would mean offering a hint that the
/// server then refuses, which is worse than not offering one.
///
/// Absent entirely against a server that has not had game-boosts.php
/// yet, which is why [GameBoosts.none] has nothing available and every
/// button reads it before drawing.
library;

class BoostAllowance {
  const BoostAllowance({
    required this.cost,
    required this.perWeek,
    required this.usedThisWeek,
    required this.leftThisWeek,
  });

  /// Points it costs. Read, not hardcoded: the price is one line in
  /// dl_boost_rules() and changing it must not need an app release.
  final int cost;

  final int perWeek;
  final int usedThisWeek;
  final int leftThisWeek;

  /// Nothing available, which is what an older server amounts to.
  static const BoostAllowance none = BoostAllowance(
    cost: 0,
    perWeek: 0,
    usedThisWeek: 0,
    leftThisWeek: 0,
  );

  bool get available => leftThisWeek > 0 && cost > 0;

  /// "1 left this week", or "used this week" when there are none.
  ///
  /// Said in full rather than as a number on its own, because a bare
  /// "0" beside a greyed button does not explain itself and a weekly
  /// allowance is not a thing anybody expects.
  String get label =>
      available ? '$leftThisWeek left this week' : 'Used this week';

  static int _int(Object? value, [int fallback = 0]) {
    if (value is num) return value.toInt();
    return int.tryParse('$value') ?? fallback;
  }

  static BoostAllowance? fromMap(Object? raw) {
    if (raw is! Map) return null;

    return BoostAllowance(
      cost: _int(raw['cost']),
      perWeek: _int(raw['per_week']),
      usedThisWeek: _int(raw['used_this_week']),
      leftThisWeek: _int(raw['left_this_week']),
    );
  }
}

class GameBoosts {
  const GameBoosts({
    this.hint,
    this.time,
    this.bonusSeconds = 0,
    this.struckOptions = const [],
  });

  /// The 50/50. Null when the server does not offer boosts at all.
  final BoostAllowance? hint;

  /// Twenty more seconds. Trivia only; null on Guess the Car.
  final BoostAllowance? time;

  /// Seconds already bought on this question.
  final int bonusSeconds;

  /// Option indexes struck out by a hint already paid for.
  ///
  /// Comes back on every read of the game, so closing the app midway
  /// through a question does not lose what was bought. Empty when no
  /// hint has been used.
  final List<int> struckOptions;

  static const GameBoosts none = GameBoosts();

  bool get hintUsed => struckOptions.isNotEmpty;

  /// Whether a hint is worth offering: available, and not already on.
  bool get canHint => !hintUsed && (hint?.available ?? false);

  bool get canBuyTime => time?.available ?? false;

  /// Whether this option has been struck out by a hint.
  bool struck(int index) => struckOptions.contains(index);

  static List<int> _indexes(Object? raw) {
    if (raw is! List) return const [];

    final out = <int>[];

    for (final item in raw) {
      final n = item is num ? item.toInt() : int.tryParse('$item');

      // A stray non-number is dropped rather than defaulted to 0:
      // striking option 0 because something was unparseable would
      // grey out an option that might be the answer.
      if (n != null && !out.contains(n)) out.add(n);
    }

    return out;
  }

  factory GameBoosts.fromMap(Object? raw) {
    if (raw is! Map) return GameBoosts.none;

    return GameBoosts(
      hint: BoostAllowance.fromMap(raw['hint']),
      time: BoostAllowance.fromMap(raw['time']),
      bonusSeconds: BoostAllowance._int(raw['bonus_seconds']),
      struckOptions: _indexes(raw['struck_options']),
    );
  }
}

/// What came back from trying to buy one.
///
/// ── WHY THE SERVER'S WORDING IS SHOWN AS-IS ─────────────────────────
///
/// A refusal is not an error. The weekly allowance, an empty wallet and
/// a question that has already run out are all ordinary answers, and
/// the server is the only thing that knows which one happened. It sends
/// a sentence for the player and a [code] for the app, so a new refusal
/// added server-side reads correctly in an app that has not shipped
/// since.
///
/// [charged] is false when the row already existed - a retry of a
/// request that had in fact succeeded. The player is not billed twice
/// and should not be told they were.
class BoostPurchase {
  const BoostPurchase({
    required this.ok,
    this.code,
    this.message,
    this.charged = false,
    this.points,
  });

  final bool ok;

  /// Machine-readable reason: `weekly_limit`, `not_enough_points`,
  /// `not_installed`, `unknown_boost`, `expired`, `nothing_to_repair`.
  final String? code;

  /// The sentence to show. Null when the request never reached the
  /// server, where the caller supplies its own wording.
  final String? message;

  /// Whether points actually left the wallet on this call.
  final bool charged;

  /// The balance afterwards, when the server said. Null on a refusal
  /// and on a retry that charged nothing.
  final int? points;

  /// The request did not complete. Deliberately carries no message:
  /// a dropped connection is the caller's to word, not the server's.
  static const BoostPurchase offline = BoostPurchase(ok: false);

  bool get outOfPoints => code == 'not_enough_points';

  bool get usedThisWeek => code == 'weekly_limit';

  /// The server has not had game-boosts.php deployed, or the table is
  /// missing. Worth separating because it is the one refusal that is
  /// nothing the player did.
  bool get unavailable => code == 'not_installed';

  factory BoostPurchase.fromMap(Object? raw) {
    if (raw is! Map) return BoostPurchase.offline;

    return BoostPurchase(
      ok: raw['success'] == true,
      code: raw['code'] == null ? null : '${raw['code']}',
      message: raw['message'] == null ? null : '${raw['message']}',
      charged: raw['charged'] == true,
      points: raw['points'] == null ? null : BoostAllowance._int(raw['points']),
    );
  }
}

/// Whether there is still time for a purchase to land.
///
/// ── THE PROBLEM THIS EXISTS FOR ─────────────────────────────────────
///
/// Trivia's +20 seconds is bought DURING a ten second question, and the
/// purchase is a round trip. Tap it with a second and a half left and
/// the request arrives after the deadline: the server refuses it, quite
/// correctly, and the player has spent their last seconds watching a
/// spinner instead of answering. That is how the first build of it
/// behaved, and it made the button close to useless.
///
/// So the button is withdrawn once the clock is inside the time a
/// purchase is actually taking - measured, not guessed, because a fixed
/// number would be wrong on every connection that is not the one it was
/// picked on.
class BoostTiming {
  const BoostTiming._();

  /// What a round trip is assumed to take before one has been timed.
  ///
  /// Deliberately pessimistic. Assuming a fast connection on the first
  /// purchase of a session offers a button that then cannot land, which
  /// is the exact failure being designed out; assuming a slow one only
  /// withdraws the offer slightly early, and the next question has a
  /// real measurement to work from.
  static const Duration assumed = Duration(milliseconds: 1200);

  /// A measurement below this is not believed.
  ///
  /// Not scepticism about the network - it is that a 20ms reply is
  /// usually a refusal that never reached the database, and letting one
  /// of those set the estimate would offer the button right up to the
  /// buzzer on the strength of a failure.
  static const Duration floor = Duration(milliseconds: 400);

  /// Nor above this. One stalled request should not withdraw the
  /// button for the rest of the session.
  static const Duration ceiling = Duration(seconds: 4);

  /// Headroom on top of the trip: the tap itself, the rebuild, and the
  /// fact that the next request is not guaranteed to be as quick as the
  /// last one.
  static const Duration margin = Duration(milliseconds: 400);

  /// The estimate to use after a purchase took [measured].
  ///
  /// The newest measurement wins outright rather than being averaged
  /// in. A connection that has just got slow is the case that matters,
  /// and an average drags its feet exactly when it should not.
  static Duration settle(Duration measured) {
    if (measured < floor) return floor;
    if (measured > ceiling) return ceiling;

    return measured;
  }

  /// Whether a purchase started now could still arrive in time.
  static bool canLand(Duration remaining, Duration trip) =>
      remaining > trip + margin;
}
