import 'dart:convert';

import 'package:drivelife/config/app_environment.dart';
import 'package:drivelife/services/auth_service.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// One car in the bracket.
///
/// The owner's NAME is here and their id is not. That is the server's
/// doing and it is deliberate: a car in a bracket is public, because
/// its owner put it there, but the payload is served to everybody and a
/// user id in it is an invitation to enumerate.
@immutable
class VoteCar {
  final int id;
  final int garageId;
  final String name;
  final String variant;
  final String year;
  final String photo;
  final String owner;
  final int? seed;
  final int? half;

  const VoteCar({
    required this.id,
    required this.garageId,
    required this.name,
    required this.variant,
    required this.year,
    required this.photo,
    required this.owner,
    this.seed,
    this.half,
  });

  /// "2019 Supra GR" — the year and the variant, when there are any.
  String get subtitle {
    final bits = <String>[
      if (year.isNotEmpty) year,
      if (variant.isNotEmpty) variant,
    ];

    return bits.join(' · ');
  }

  static int _int(Object? v) =>
      v is int ? v : int.tryParse('${v ?? ''}') ?? 0;

  static int? _intOrNull(Object? v) {
    if (v == null) return null;
    return v is int ? v : int.tryParse('$v');
  }

  factory VoteCar.fromMap(Map<String, dynamic> map) => VoteCar(
    id: _int(map['id']),
    garageId: _int(map['garage_id']),
    name: '${map['name'] ?? ''}',
    variant: '${map['variant'] ?? ''}',
    year: '${map['year'] ?? ''}',
    photo: '${map['photo'] ?? ''}',
    owner: '${map['owner'] ?? ''}',
    seed: _intOrNull(map['seed']),
    half: _intOrNull(map['half']),
  );
}

/// One head to head.
@immutable
class VoteMatchup {
  final int id;
  final int half;
  final int round;
  final int slot;
  final String voteDate;
  final bool isFinal;

  final VoteCar? carA;
  final VoteCar? carB;

  /// For the bracket payload, where the cars are sent once in a list
  /// and referenced by id rather than inlined twice each.
  final int? entryAId;
  final int? entryBId;

  /// 'pending' — the cars are not known yet, because the matchup that
  /// feeds this slot has not finished.
  /// 'open' — vote now.
  /// 'closed' — the window has gone, or it has not arrived.
  final String status;

  /// The entry this person voted for, or null.
  final int? myVote;

  final DateTime? opensAt;
  final DateTime? closesAt;

  /// Whether the numbers below may be shown.
  ///
  /// False until the viewer's own close hour. The tally is hidden on
  /// purpose — a live count during a window that is open for fifty
  /// hours across the world is a bandwagon, and the earliest timezones
  /// would set it.
  final bool revealed;

  /// Whether the result can still move.
  ///
  /// A viewer past their own 8pm sees the count so far, but the rest of
  /// the world is still voting. Saying so is the difference between a
  /// provisional number and a wrong one.
  final bool isSettled;

  final int votesA;
  final int votesB;
  final int? winnerEntryId;

  const VoteMatchup({
    required this.id,
    required this.half,
    required this.round,
    required this.slot,
    required this.voteDate,
    required this.isFinal,
    required this.status,
    this.carA,
    this.carB,
    this.entryAId,
    this.entryBId,
    this.myVote,
    this.opensAt,
    this.closesAt,
    this.revealed = false,
    this.isSettled = false,
    this.votesA = 0,
    this.votesB = 0,
    this.winnerEntryId,
  });

  bool get isOpen => status == 'open';

  bool get isPending => status == 'pending';

  bool get haveVoted => myVote != null;

  int get totalVotes => votesA + votesB;

  /// 0.0 to 1.0 for car A's share, 0.5 when nobody has voted.
  ///
  /// Only meaningful once [revealed]; the bar is not drawn before then.
  double get shareA => totalVotes == 0 ? 0.5 : votesA / totalVotes;

  /// Level on votes. Worth naming because the tie-break is not a coin
  /// flip — the better seed goes through — and a result that looks
  /// arbitrary needs the sentence that explains it.
  bool get isTie => revealed && votesA == votesB;

  static DateTime? _at(Object? v) {
    final seconds = v is int ? v : int.tryParse('${v ?? ''}');
    if (seconds == null || seconds <= 0) return null;

    return DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
  }

  factory VoteMatchup.fromMap(Map<String, dynamic> map) => VoteMatchup(
    id: VoteCar._int(map['id']),
    half: VoteCar._int(map['half']),
    round: VoteCar._int(map['round']),
    slot: VoteCar._int(map['slot']),
    voteDate: '${map['vote_date'] ?? ''}',
    isFinal: map['is_final'] == true,
    status: '${map['status'] ?? 'closed'}',
    carA: map['car_a'] is Map
        ? VoteCar.fromMap(Map<String, dynamic>.from(map['car_a'] as Map))
        : null,
    carB: map['car_b'] is Map
        ? VoteCar.fromMap(Map<String, dynamic>.from(map['car_b'] as Map))
        : null,
    entryAId: VoteCar._intOrNull(map['entry_a_id']),
    entryBId: VoteCar._intOrNull(map['entry_b_id']),
    myVote: VoteCar._intOrNull(map['my_vote']),
    opensAt: _at(map['opens_at']),
    closesAt: _at(map['closes_at']),
    revealed: map['revealed'] == true,
    isSettled: map['is_settled'] == true,
    votesA: VoteCar._int(map['votes_a']),
    votesB: VoteCar._int(map['votes_b']),
    winnerEntryId: VoteCar._intOrNull(map['winner_entry_id']),
  );
}

/// This person's own car in the season.
@immutable
class VoteEntry {
  final int id;
  final int garageId;

  /// pending, accepted, rejected or withdrawn.
  final String status;
  final int? seed;
  final VoteCar? car;

  const VoteEntry({
    required this.id,
    required this.garageId,
    required this.status,
    this.seed,
    this.car,
  });

  bool get isAccepted => status == 'accepted';

  bool get isPending => status == 'pending';

  bool get isWithdrawn => status == 'withdrawn';

  factory VoteEntry.fromMap(Map<String, dynamic> map) => VoteEntry(
    id: VoteCar._int(map['id']),
    garageId: VoteCar._int(map['garage_id']),
    status: '${map['status'] ?? ''}',
    seed: VoteCar._intOrNull(map['seed']),
    car: map['car'] is Map
        ? VoteCar.fromMap(Map<String, dynamic>.from(map['car'] as Map))
        : null,
  );
}

/// The season.
@immutable
class VoteSeason {
  final int id;
  final String title;

  /// entries, running or finished. A draft season is never served.
  final String status;
  final int size;
  final String? startsOn;

  /// The day of the final, as a local date. Null when the season has
  /// no start date and no bracket, which is a season that cannot be
  /// placed on a calendar at all.
  final String? endsOn;

  final bool entriesOpen;
  final DateTime? entriesCloseAt;
  final int entries;
  final int accepted;
  final VoteEntry? myEntry;
  final VoteCar? winner;

  const VoteSeason({
    required this.id,
    required this.title,
    required this.status,
    required this.size,
    this.startsOn,
    this.endsOn,
    this.entriesOpen = false,
    this.entriesCloseAt,
    this.entries = 0,
    this.accepted = 0,
    this.myEntry,
    this.winner,
  });

  bool get isTakingEntries => status == 'entries';

  bool get isRunning => status == 'running';

  bool get isFinished => status == 'finished';

  /// Is this season old news?
  ///
  /// The server keeps serving a finished season once there is nothing
  /// live, which is right: the winner should still be there the
  /// morning after the final, and the bracket and the standings should
  /// be readable for as long as anybody cares. But a season runs for
  /// about three weeks a year, so without a cut-off the home screen
  /// carries last year's winner for the other forty-nine - and a tile
  /// that says the same thing every day for a year is a tile people
  /// stop seeing.
  ///
  /// So: finished, and more than [graceDays] past the final. Anything
  /// still live is never stale, however long it has been running.
  /// A finished season with no date at all is stale, because there is
  /// nothing to measure and nothing to say.
  bool staleOn(DateTime today, {int graceDays = 7}) {
    if (!isFinished) return false;

    final end = DateTime.tryParse(endsOn ?? '');

    if (end == null) return true;

    final midnight = DateTime(today.year, today.month, today.day);

    return midnight.difference(DateTime(end.year, end.month, end.day)).inDays >
        graceDays;
  }

  bool get isStale => staleOn(DateTime.now());

  /// Can this person put a car in right now?
  ///
  /// Entries being open is not enough: somebody who has already entered
  /// and not withdrawn has had their one go.
  bool get canEnter {
    if (!entriesOpen) return false;

    final mine = myEntry;

    return mine == null || mine.isWithdrawn;
  }

  factory VoteSeason.fromMap(Map<String, dynamic> map) => VoteSeason(
    id: VoteCar._int(map['id']),
    title: '${map['title'] ?? ''}',
    status: '${map['status'] ?? ''}',
    size: VoteCar._int(map['size']),
    startsOn: map['starts_on'] == null ? null : '${map['starts_on']}',
    endsOn: map['ends_on'] == null ? null : '${map['ends_on']}',
    entriesOpen: map['entries_open'] == true,
    entriesCloseAt: VoteMatchup._at(map['entries_close_at']),
    entries: VoteCar._int(map['entries']),
    accepted: VoteCar._int(map['accepted']),
    myEntry: map['my_entry'] is Map
        ? VoteEntry.fromMap(Map<String, dynamic>.from(map['my_entry'] as Map))
        : null,
    winner: map['winner'] is Map
        ? VoteCar.fromMap(Map<String, dynamic>.from(map['winner'] as Map))
        : null,
  );
}

/// What is on today.
@immutable
class VoteToday {
  final VoteSeason? season;

  /// Usually two — one per half. One on the day of the final, and none
  /// on a rest day.
  final List<VoteMatchup> matchups;

  const VoteToday({this.season, this.matchups = const []});

  bool get hasSeason => season != null;

  /// Matchups this person can still vote on.
  List<VoteMatchup> get open =>
      matchups.where((m) => m.isOpen && !m.haveVoted).toList();

  /// Is there anything for them to do? What the home banner asks.
  bool get needsAttention {
    final s = season;
    if (s == null) return false;

    return s.canEnter || open.isNotEmpty;
  }
}

/// One band of the final table.
///
/// A knockout places every car for free: your position is decided by
/// the round you went out in. Nothing separates the cars inside a
/// band - two that both went out in the quarters never played each
/// other - so they are joint, listed by seed.
@immutable
class VoteStanding {
  /// 'Winner', 'Runner-up', 'Last 4', 'Last 8'...
  final String label;

  final List<VoteCar> cars;

  const VoteStanding({required this.label, required this.cars});

  bool get isSingle => cars.length == 1;
}

/// The whole bracket, every round.
@immutable
class VoteBracket {
  final VoteSeason? season;
  final List<VoteMatchup> matchups;

  /// Every car in the season, by entry id. The matchups reference these
  /// rather than inlining a car twice each — thirty-one matchups
  /// carrying two cars apiece is the same thirty-two cars repeated.
  final Map<int, VoteCar> cars;

  /// Where everybody finished. Empty until the final is decided.
  ///
  /// Worked out by the SERVER, deliberately. The app needs it for the
  /// list under the winner and the admin page needs it for its results
  /// tab, and two implementations of a placing rule is two chances to
  /// disagree about who came third.
  final List<VoteStanding> standings;

  const VoteBracket({
    this.season,
    this.matchups = const [],
    this.cars = const {},
    this.standings = const [],
  });

  bool get hasSeason => season != null && matchups.isNotEmpty;

  /// The rounds of one half, in order, each as a list of matchups.
  List<List<VoteMatchup>> rounds(int half) {
    final mine = matchups.where((m) => m.half == half).toList()
      ..sort((a, b) => a.round != b.round
          ? a.round.compareTo(b.round)
          : a.slot.compareTo(b.slot));

    final out = <List<VoteMatchup>>[];
    var round = -1;

    for (final m in mine) {
      if (m.round != round) {
        out.add(<VoteMatchup>[]);
        round = m.round;
      }

      out.last.add(m);
    }

    return out;
  }

  VoteMatchup? get finalMatchup {
    for (final m in matchups) {
      if (m.isFinal) return m;
    }

    return null;
  }

  VoteCar? car(int? entryId) => entryId == null ? null : cars[entryId];
}

/// The outcome of casting a vote.
@immutable
class VoteCastResult {
  final bool ok;

  /// 'already_voted', 'not_open', or empty.
  final String code;
  final String message;
  final VoteMatchup? matchup;

  const VoteCastResult({
    required this.ok,
    this.code = '',
    this.message = '',
    this.matchup,
  });
}

/// The car vote.
class CarVoteAPI {
  static final AuthService _auth = AuthService();

  static String get _base => AppEnvironment.wordpressBase;

  static Future<Map<String, String>?> _headers() async {
    final token = await _auth.getToken();
    if (token == null) return null;

    return {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $token',
    };
  }

  /// What is on today, and where this person stands.
  ///
  /// A null season is a normal answer, not a failure: there may be no
  /// season, or the SQL may not have been run yet. Every caller draws
  /// nothing rather than an empty frame.
  static Future<VoteToday> today() async {
    try {
      final headers = await _headers();
      if (headers == null) return const VoteToday();

      final response = await http.get(
        Uri.parse('$_base/wp-json/app/v2/vote/today'),
        headers: headers,
      );

      if (response.statusCode != 200) return const VoteToday();

      final body = jsonDecode(response.body);
      if (body is! Map || body['success'] != true) return const VoteToday();
      if (body['season'] == null) return const VoteToday();

      return VoteToday(
        season: VoteSeason.fromMap(
          Map<String, dynamic>.from(body['season'] as Map),
        ),
        matchups: ((body['matchups'] as List?) ?? const [])
            .whereType<Map>()
            .map((m) => VoteMatchup.fromMap(Map<String, dynamic>.from(m)))
            .toList(),
      );
    } catch (e) {
      debugPrint('[CarVote] today threw: $e');
      return const VoteToday();
    }
  }

  /// The whole bracket, including the rounds nobody has voted on yet.
  static Future<VoteBracket> bracket() async {
    try {
      final headers = await _headers();
      if (headers == null) return const VoteBracket();

      final response = await http.get(
        Uri.parse('$_base/wp-json/app/v2/vote/bracket'),
        headers: headers,
      );

      if (response.statusCode != 200) return const VoteBracket();

      final body = jsonDecode(response.body);
      if (body is! Map || body['success'] != true) return const VoteBracket();
      if (body['season'] == null) return const VoteBracket();

      final cars = <int, VoteCar>{};

      for (final raw in ((body['cars'] as List?) ?? const [])) {
        if (raw is! Map) continue;

        final car = VoteCar.fromMap(Map<String, dynamic>.from(raw));
        cars[car.id] = car;
      }

      final standings = <VoteStanding>[];

      for (final raw in ((body['standings'] as List?) ?? const [])) {
        if (raw is! Map) continue;

        final ids = ((raw['entries'] as List?) ?? const [])
            .map((v) => v is int ? v : int.tryParse('$v'))
            .whereType<int>();

        // A band whose cars are all missing is dropped rather than
        // drawn empty: it would be a heading with nothing under it.
        final band = ids
            .map((id) => cars[id])
            .whereType<VoteCar>()
            .toList();

        if (band.isEmpty) continue;

        standings.add(
          VoteStanding(label: '${raw['label'] ?? ''}', cars: band),
        );
      }

      return VoteBracket(
        season: VoteSeason.fromMap(
          Map<String, dynamic>.from(body['season'] as Map),
        ),
        matchups: ((body['matchups'] as List?) ?? const [])
            .whereType<Map>()
            .map((m) => VoteMatchup.fromMap(Map<String, dynamic>.from(m)))
            .toList(),
        cars: cars,
        standings: standings,
      );
    } catch (e) {
      debugPrint('[CarVote] bracket threw: $e');
      return const VoteBracket();
    }
  }

  /// Put one car in.
  ///
  /// Returns the season back on success so the caller does not have to
  /// refetch to redraw. Null means the request failed outright; a
  /// season with an unchanged entry means the server refused it.
  static Future<({bool ok, String message, VoteSeason? season})> enter(
    int garageId,
  ) async {
    try {
      final headers = await _headers();
      if (headers == null) {
        return (ok: false, message: 'Not signed in', season: null);
      }

      final response = await http.post(
        Uri.parse('$_base/wp-json/app/v2/vote/enter'),
        headers: headers,
        body: jsonEncode({'garage_id': garageId}),
      );

      final body = jsonDecode(response.body);

      if (body is! Map) {
        return (ok: false, message: 'Something went wrong', season: null);
      }

      final season = body['season'] is Map
          ? VoteSeason.fromMap(
              Map<String, dynamic>.from(body['season'] as Map),
            )
          : null;

      return (
        ok: body['success'] == true,
        message: '${body['message'] ?? ''}',
        season: season,
      );
    } catch (e) {
      debugPrint('[CarVote] enter threw: $e');
      return (ok: false, message: 'Something went wrong', season: null);
    }
  }

  /// Pull your car out, while that is still allowed.
  static Future<({bool ok, String message, VoteSeason? season})>
  withdraw() async {
    try {
      final headers = await _headers();
      if (headers == null) {
        return (ok: false, message: 'Not signed in', season: null);
      }

      final response = await http.post(
        Uri.parse('$_base/wp-json/app/v2/vote/withdraw'),
        headers: headers,
      );

      final body = jsonDecode(response.body);

      if (body is! Map) {
        return (ok: false, message: 'Something went wrong', season: null);
      }

      return (
        ok: body['success'] == true,
        message: '${body['message'] ?? ''}',
        season: body['season'] is Map
            ? VoteSeason.fromMap(
                Map<String, dynamic>.from(body['season'] as Map),
              )
            : null,
      );
    } catch (e) {
      debugPrint('[CarVote] withdraw threw: $e');
      return (ok: false, message: 'Something went wrong', season: null);
    }
  }

  /// Vote for one of the two cars.
  ///
  /// There is no changing it, and the server enforces that with a
  /// unique key rather than a check — so a second tap comes back as
  /// 'already_voted' rather than silently replacing the first.
  ///
  /// The matchup in the reply does NOT carry a tally unless the
  /// viewer's own close hour has passed. That is the server's decision
  /// and the only place it is made.
  static Future<VoteCastResult> cast({
    required int matchupId,
    required int entryId,
  }) async {
    try {
      final headers = await _headers();
      if (headers == null) {
        return const VoteCastResult(ok: false, message: 'Not signed in');
      }

      final response = await http.post(
        Uri.parse('$_base/wp-json/app/v2/vote/cast'),
        headers: headers,
        body: jsonEncode({'matchup_id': matchupId, 'entry_id': entryId}),
      );

      final body = jsonDecode(response.body);

      if (body is! Map) {
        return const VoteCastResult(
          ok: false,
          message: 'Something went wrong',
        );
      }

      return VoteCastResult(
        ok: body['success'] == true,
        code: '${body['code'] ?? ''}',
        message: '${body['message'] ?? ''}',
        matchup: body['matchup'] is Map
            ? VoteMatchup.fromMap(
                Map<String, dynamic>.from(body['matchup'] as Map),
              )
            : null,
      );
    } catch (e) {
      debugPrint('[CarVote] cast threw: $e');
      return const VoteCastResult(ok: false, message: 'Something went wrong');
    }
  }
}
