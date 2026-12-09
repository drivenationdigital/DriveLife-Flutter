import 'dart:convert';

import 'package:drivelife/config/app_environment.dart';
import 'package:drivelife/models/game_boosts.dart';
import 'package:drivelife/models/guess_crowd.dart';
import 'package:drivelife/services/auth_service.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// One day's puzzle.
class GuessGame {
  final int id;
  final String date;
  final String image;
  final List<String> options;

  final bool isOpen;
  final bool isClosed;
  final int points;

  /// When today's puzzle opens and closes.
  ///
  /// ── WHY THESE ARE READ AND NOT ASSUMED ─────────────────────────
  ///
  /// Every label about the clock used to be a hardcoded "7am" or
  /// "7pm" - about ten of them across this screen and the home card.
  /// The hours are not a constant: they are two columns on each
  /// game's row, set when it is scheduled, and the server has been
  /// sending them all along in opens_at and closes_at. The app
  /// simply never read them.
  ///
  /// So moving the game to 8am and 8pm changed when it opened and
  /// left every sentence about it saying 7, which is worse than
  /// either time on its own - the app contradicting itself about the
  /// one fact the screen exists to convey.
  ///
  /// Null when a server older than this does not send them. Every
  /// label falls back to naming no time at all rather than guessing
  /// one, because a sentence with no hour in it is merely vague and
  /// a sentence with the wrong hour is wrong.
  final DateTime? opensAt;
  final DateTime? closesAt;

  /// "8am", "7:30pm" - the clock as a person would say it.
  ///
  /// Empty when the time is unknown, which every caller treats as
  /// "leave the hour out of the sentence".
  static String clockLabel(DateTime? at) {
    if (at == null) return '';

    final hour = at.hour % 12 == 0 ? 12 : at.hour % 12;
    final suffix = at.hour < 12 ? 'am' : 'pm';

    // Minutes only when there are any. "8:00pm" is how a machine
    // says it; nobody writing the sentence by hand would.
    return at.minute == 0
        ? '$hour$suffix'
        : '$hour:${at.minute.toString().padLeft(2, '0')}$suffix';
  }

  String get opensLabel => clockLabel(opensAt);

  String get closesLabel => clockLabel(closesAt);

  /// Scheduled, but the clock has not reached it yet.
  ///
  /// The server sends two flags rather than three states: is_open is
  /// "opens_at <= now < closes_at" and is_closed is "now >= closes_at".
  /// Both false is the gap before the start - between midnight and the
  /// opening hour, when today's puzzle exists and is served but cannot
  /// be played.
  ///
  /// Named because the screen has to tell that gap from being open.
  /// Reading it as "not closed, so playable" is what left the four
  /// options on screen looking tappable at 2am when nothing would
  /// happen if you tapped one.
  bool get notYetOpen => !isOpen && !isClosed;

  /// The game's number, as shown on the home card: "#214".
  ///
  /// The server sends the row id. One game per date means ids run with
  /// the days, and an id never changes — a number ranked on date would
  /// renumber every later game whenever an old one was deleted.
  final int number;

  /// How many people have played this game so far.
  final int guessCount;

  /// Which option this user picked, or null if they have not played.
  final int? myChoice;

  /// Whether they got it right. Null until the game closes — before
  /// that the server will not say, because "was I right" asked four
  /// times is the answer.
  final bool? myCorrect;

  /// Only present once closed.
  final int? answerIndex;
  final String? answer;

  /// The clear photograph of the car. Empty until the game closes —
  /// the server withholds it on the same terms as the answer, because
  /// a clear photo of the car IS the answer.
  final String revealImage;

  /// What everybody else picked.
  ///
  /// Empty until the game closes, and withheld on the same terms as
  /// the answer: a breakdown is a strong hint, since three quarters of
  /// a car crowd picking one option is usually the right option.
  ///
  /// Also empty against a server that has not been updated, which is
  /// why nothing on the screen may assume it is there.
  final GuessCrowd crowd;

  /// How long this player gets once the car is on screen, in whole
  /// seconds. 30 by default; the server sends it so the number is
  /// never hardcoded in two places that can disagree.
  final int seconds;

  /// Whether this player's clock has been started.
  ///
  /// The server stamps it the first time the car is handed over, and
  /// the stamp is what the thirty seconds is measured from -- not
  /// anything this app decides. Null on a server that predates the
  /// timer, which is NOT the same as a timer at zero: it means there
  /// is no clock at all and the old untimed behaviour applies.
  final DateTime? revealedAt;

  /// How long is left, in milliseconds, as the SERVER sees it.
  ///
  /// Null means there is no limit -- an older server, or a card whose
  /// clock has not been started. The countdown starts from this
  /// rather than from the full thirty seconds, which is what keeps
  /// the bar and the server's own deadline in step across a
  /// backgrounded app or a slow frame.
  final int? timeLeftMs;

  /// Finished without answering. The screen draws "you ran out"
  /// rather than four options the server would now refuse.
  final bool timedOut;

  /// Nothing left to do on this game today, answered or timed out.
  ///
  /// Distinct from [isClosed]: being done does NOT earn the answer,
  /// which waits for 8pm so that nobody can be certain of it in time
  /// to pass it on. This is what the "come back tomorrow" card is
  /// drawn from.
  final bool myDone;

  /// How long until the answer drops, in milliseconds, for somebody
  /// who has finished and is waiting on it. 0 once it has.
  ///
  /// A duration rather than an instant, so a phone with a wrong clock
  /// still counts down to the right moment.
  final int? revealInMs;

  /// What can be bought on this game, and what already was.
  ///
  /// GameBoosts.none against a server without game-boosts.php, which
  /// offers nothing - so the screen draws no hint button rather than
  /// one that cannot work.
  final GameBoosts boosts;

  const GuessGame({
    required this.id,
    required this.date,
    required this.image,
    required this.options,
    required this.isOpen,
    required this.isClosed,
    this.opensAt,
    this.closesAt,
    required this.points,
    this.number = 0,
    this.guessCount = 0,
    this.myChoice,
    this.myCorrect,
    this.answerIndex,
    this.answer,
    this.revealImage = '',
    this.crowd = GuessCrowd.none,
    this.boosts = GameBoosts.none,
    this.seconds = 30,
    this.revealedAt,
    this.timeLeftMs,
    this.timedOut = false,
    this.myDone = false,
    this.revealInMs,
  });

  /// Whether this player is on a clock at all.
  ///
  /// False against a server without the timer, where the game is
  /// untimed and the countdown must not be drawn.
  bool get onTheClock => revealedAt != null && timeLeftMs != null;

  /// Finished, but the answer is not out yet. The waiting state.
  bool get awaitingReveal => myDone && !isClosed;

  bool get hasPlayed => myChoice != null;

  /// A number, however the server typed it.
  ///
  /// PHP hands integers back as JSON numbers normally and as STRINGS
  /// when a column comes straight out of MySQL without a cast, and
  /// `as num?` throws on a string rather than returning null.
  static int _int(dynamic value, [int fallback = 0]) {
    if (value is num) return value.toInt();
    return int.tryParse('$value') ?? fallback;
  }

  /// The four options, whatever shape they arrive in.
  ///
  /// `as List?` on its own is a cast that THROWS rather than returning
  /// null when the value is something else — and a MySQL JSON column
  /// round-tripping through PHP can come back as a JSON string rather
  /// than an array. That is a TypeError before the screen paints,
  /// which is a crash and not a missing option.
  static List<String> _options(dynamic raw) {
    if (raw is List) return raw.map((o) => '$o').toList();

    if (raw is String && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) return decoded.map((o) => '$o').toList();
      } catch (_) {
        // Falls through to empty — a game with no readable options
        // shows as a photo with no buttons, which is wrong but
        // survivable.
      }
    }

    return const [];
  }

  /// 'Y-m-d H:i:s' from the server, or null if it is missing or
  /// unparseable - see the note on [opensAt].
  static DateTime? _time(Object? value) {
    final text = '${value ?? ''}'.trim();

    if (text.isEmpty) return null;

    return DateTime.tryParse(text.replaceFirst(' ', 'T'));
  }

  factory GuessGame.fromMap(Map<String, dynamic> map) => GuessGame(
    id: _int(map['id']),
    date: '${map['date'] ?? ''}',
    image: '${map['image'] ?? ''}',
    options: _options(map['options']),
    isOpen: map['is_open'] == true,
    isClosed: map['is_closed'] == true,
    // Site-local wall clock strings, 'Y-m-d H:i:s'. Parsed as local
    // rather than UTC on purpose: they are the times the game is
    // advertised at, not instants, and "closes at 8pm" has to read
    // as 8pm to everybody.
    opensAt: _time(map['opens_at']),
    closesAt: _time(map['closes_at']),
    // 50, matching guess_correct in dl_points_rules(). Only reached
    // when the server sends no 'points' at all — but a fallback that
    // overstates the reward is the exact thing being guarded against.
    points: _int(map['points'], 50),
    // Falls back to the id, so the card still reads "#12" against a
    // server that has not been updated yet.
    number: _int(map['number'], _int(map['id'])),
    guessCount: _int(map['guess_count']),
    myChoice: map['my_choice'] == null ? null : _int(map['my_choice']),
    myCorrect: map['my_correct'] is bool ? map['my_correct'] as bool : null,
    answerIndex: map['answer_index'] == null ? null : _int(map['answer_index']),
    answer: map['answer'] == null ? null : '${map['answer']}',
    revealImage: '${map['reveal_image'] ?? ''}',
    crowd: GuessCrowd.fromMap(map['option_counts']),
    boosts: GameBoosts.fromMap(map['boosts']),
    seconds: _int(map['seconds'], 30),
    revealedAt: _time(map['revealed_at']),
    // Left null when absent, never defaulted to zero: no clock and a
    // finished clock are opposite states.
    timeLeftMs:
        map['time_left_ms'] == null ? null : _int(map['time_left_ms']),
    timedOut: map['timed_out'] == true,
    myDone: map['my_done'] == true,
    revealInMs:
        map['reveal_in_ms'] == null ? null : _int(map['reveal_in_ms']),
  );
}

/// How many games in a row you have played.
///
/// ── WHY PLAYING, NOT WINNING ────────────────────────────────────────
///
/// It is a multiple choice, so being right is substantially luck, and a
/// streak that broke on a wrong answer would punish the thing it exists
/// to reward — opening the app. Correct guesses are what the
/// leaderboard ranks; this is a different number on purpose.
class GuessStreak {
  /// Games in a row, as it stands right now. Zero once it is broken.
  final int current;

  /// The longest run ever had. Never reset, so a broken streak still
  /// leaves a target.
  final int best;

  /// Today's game is open, unplayed, and a run is riding on it.
  ///
  /// The state the whole feature turns on: it has to be distinguishable
  /// from "done for today" and from "already lost", because what you
  /// would say to those three people could not be more different.
  final bool atRisk;

  final bool playedToday;

  /// The missed day that can be bought back, as YYYY-MM-DD, or null
  /// when there is none.
  ///
  /// The server picks the day, and sells only yesterday - anything
  /// older would let a long-dead run be bought back whole. Null is the
  /// normal case: an unbroken streak has nothing to repair, and so does
  /// one broken too long ago.
  final String? repairDate;

  /// What a repair costs and how many are left this week. Null against
  /// a server without game-boosts.php.
  final BoostAllowance? repair;

  const GuessStreak({
    this.current = 0,
    this.best = 0,
    this.atRisk = false,
    this.playedToday = false,
    this.repairDate,
    this.repair,
  });

  static const GuessStreak none = GuessStreak();

  /// Two is not a streak worth naming, and telling somebody they are on
  /// a run of one reads as sarcasm.
  bool get worthShowing => current >= 2 || best >= 2;

  /// There is a day to buy back and an allowance left to buy it with.
  ///
  /// Both halves matter: the server refuses on either, and an offer
  /// that gets refused is worse than no offer.
  bool get canRepair => repairDate != null && (repair?.available ?? false);

  factory GuessStreak.fromMap(Map<String, dynamic> map) => GuessStreak(
    current: GuessGame._int(map['current']),
    best: GuessGame._int(map['best']),
    atRisk: map['at_risk'] == true,
    playedToday: map['played_today'] == true,
    // Both live under 'repair', which is absent entirely on a server
    // that has not had the boosts module deployed.
    repairDate: (map['repair'] is Map && map['repair']['date'] != null)
        ? '${map['repair']['date']}'
        : null,
    repair: map['repair'] is Map
        ? BoostAllowance.fromMap(map['repair']['allowance'])
        : null,
  );
}

/// A row of the guess leaderboard.
class GuessRank {
  final int rank;
  final int userId;
  final String username;
  final String name;
  final String avatar;
  final String country;

  /// What the board ranks on. Correct guesses, not points — points
  /// would mix in everything else somebody has earned elsewhere.
  final int correct;

  final bool isMe;

  const GuessRank({
    required this.rank,
    required this.userId,
    required this.username,
    required this.name,
    required this.avatar,
    required this.country,
    required this.correct,
    required this.isMe,
  });

  String get bestName => name.trim().isNotEmpty ? name.trim() : username;

  factory GuessRank.fromMap(Map<String, dynamic> map) => GuessRank(
    rank: GuessGame._int(map['rank']),
    userId: GuessGame._int(map['user_id']),
    username: '${map['username'] ?? ''}',
    name: '${map['name'] ?? ''}',
    avatar: '${map['avatar'] ?? ''}',
    country: '${map['country'] ?? ''}',
    correct: GuessGame._int(map['correct']),
    isMe: map['is_me'] == true,
  );
}

/// The daily game.
class GuessAPI {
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

  /// Today's puzzle, or null when none is scheduled.
  ///
  /// Null is a normal answer, not a failure: somebody has to schedule
  /// these and may not have. The home card shows nothing rather than an
  /// empty frame.
  /// [date] is YYYY-MM-DD for one particular day; omit it for today.
  ///
  /// The server clamps a future date to today rather than refusing it,
  /// so the caller is told which day it actually got — see
  /// GuessGame.date — and nothing here can read tomorrow's puzzle
  /// tonight.
  static Future<GuessGame?> today({String? date}) async {
    try {
      final headers = await _headers();
      if (headers == null) return null;

      final endpoint = Uri.parse('$_base/wp-json/app/v2/guess/today');

      final response = await http.get(
        date == null
            ? endpoint
            : endpoint.replace(queryParameters: {'date': date}),
        headers: headers,
      );

      if (response.statusCode != 200) return null;

      final body = jsonDecode(response.body);
      if (body is! Map || body['success'] != true) return null;
      if (body['game'] == null) return null;

      return GuessGame.fromMap(Map<String, dynamic>.from(body['game'] as Map));
    } catch (e) {
      debugPrint('[Guess] today threw: $e');
      return null;
    }
  }

  /// Start the clock and hand over the car.
  ///
  /// Called once, when the car actually goes on screen. The server
  /// stamps the moment and measures the thirty seconds from its own
  /// clock, so calling this and then not showing anything burns the
  /// player's go.
  ///
  /// Idempotent at the server: reopening the card, backgrounding the
  /// app or retrying a dropped response all return the SAME deadline
  /// rather than buying another thirty seconds.
  ///
  /// Returns null against a server without the timer, which every
  /// caller treats as "no clock, play as before".
  static Future<GuessGame?> reveal(int gameId) async {
    try {
      final headers = await _headers();
      if (headers == null) return null;

      final response = await http.post(
        Uri.parse('$_base/wp-json/app/v2/guess/reveal'),
        headers: headers,
        body: jsonEncode({'game_id': gameId}),
      );

      if (response.statusCode != 200) return null;

      final body = jsonDecode(response.body);

      if (body is! Map || body['game'] is! Map) return null;

      return GuessGame.fromMap(Map<String, dynamic>.from(body['game'] as Map));
    } catch (e) {
      debugPrint('[Guess] reveal threw: $e');

      return null;
    }
  }

  /// Lock in a guess.
  ///
  /// Returns the game as it stands afterwards, or null if it was
  /// refused — closed, or already played. The server does NOT say
  /// whether the guess was right; that arrives at close with everyone
  /// else's.
  /// Returns the game as it now stands, and the streak this guess just
  /// extended.
  ///
  /// The streak is the one piece of feedback a guess can honestly give
  /// straight away: the answer is held back until close for everybody
  /// at once, but turning up is not a secret.
  static Future<({GuessGame? game, GuessStreak streak})> play({
    required int gameId,
    required int choice,
  }) async {
    const fallback = (game: null, streak: GuessStreak.none);

    try {
      final headers = await _headers();
      if (headers == null) return fallback;

      final response = await http.post(
        Uri.parse('$_base/wp-json/app/v2/guess/play'),
        headers: headers,
        body: jsonEncode({'game_id': gameId, 'choice': choice}),
      );

      final body = jsonDecode(response.body);

      if (response.statusCode != 200 ||
          body is! Map ||
          body['success'] != true) {
        debugPrint('[Guess] play refused: ${response.body}');
        return fallback;
      }

      return (
        game: GuessGame.fromMap(Map<String, dynamic>.from(body['game'] as Map)),
        // Absent from a server that has not been updated, which is a
        // missing streak rather than a broken play.
        streak: body['streak'] is Map
            ? GuessStreak.fromMap(
                Map<String, dynamic>.from(body['streak'] as Map),
              )
            : GuessStreak.none,
      );
    } catch (e) {
      debugPrint('[Guess] play threw: $e');
      return fallback;
    }
  }

  /// Closed games, newest first.
  static Future<List<GuessGame>> history({int days = 7}) async {
    try {
      final headers = await _headers();
      if (headers == null) return const [];

      final response = await http.get(
        Uri.parse('$_base/wp-json/app/v2/guess/history?days=$days'),
        headers: headers,
      );

      if (response.statusCode != 200) return const [];

      final body = jsonDecode(response.body);
      if (body is! Map || body['success'] != true) return const [];

      return (body['games'] as List? ?? const [])
          .whereType<Map>()
          .map((g) => GuessGame.fromMap(Map<String, dynamic>.from(g)))
          .toList();
    } catch (e) {
      debugPrint('[Guess] history threw: $e');
      return const [];
    }
  }

  /// The board, and where the caller sits on it.
  static Future<
    ({List<GuessRank> entries, int correct, int? rank, GuessStreak streak})
  >
  leaderboard({String scope = 'worldwide'}) async {
    const fallback = (
      entries: <GuessRank>[],
      correct: 0,
      rank: null,
      streak: GuessStreak.none,
    );

    try {
      final headers = await _headers();
      if (headers == null) return fallback;

      final response = await http.get(
        Uri.parse('$_base/wp-json/app/v2/guess/leaderboard?scope=$scope'),
        headers: headers,
      );

      if (response.statusCode != 200) return fallback;

      final body = jsonDecode(response.body);
      if (body is! Map || body['success'] != true) return fallback;

      final entries = (body['leaderboard'] as List? ?? const [])
          .whereType<Map>()
          .map((r) => GuessRank.fromMap(Map<String, dynamic>.from(r)))
          .toList();

      final me = body['me'] is Map
          ? Map<String, dynamic>.from(body['me'] as Map)
          : const <String, dynamic>{};

      return (
        entries: entries,
        correct: GuessGame._int(me['correct']),
        rank: me['rank'] == null ? null : GuessGame._int(me['rank']),
        streak: me['streak'] is Map
            ? GuessStreak.fromMap(
                Map<String, dynamic>.from(me['streak'] as Map),
              )
            : GuessStreak.none,
      );
    } catch (e) {
      debugPrint('[Guess] leaderboard threw: $e');
      return fallback;
    }
  }

  /// Buy the 50/50 on today's game.
  ///
  /// Returns the refreshed game - whose `boosts.struckOptions` holds
  /// the two to grey out - and what the server said if it refused. The
  /// struck pair comes from the server rather than being picked here
  /// for the obvious reason: the app is not told the answer, so it
  /// cannot know which two are wrong.
  ///
  /// Safe to call twice. The second call returns the SAME pair and
  /// charges nothing - [BoostPurchase.charged] false - because two
  /// different pairs read together would name the answer.
  static Future<({BoostPurchase result, GuessGame? game})> buyHint({
    String? date,
  }) async {
    const fallback = (result: BoostPurchase.offline, game: null);

    try {
      final headers = await _headers();
      if (headers == null) return fallback;

      final response = await http.post(
        Uri.parse('$_base/wp-json/app/v2/guess/hint'),
        headers: headers,
        body: jsonEncode(date == null ? {} : {'date': date}),
      );

      final body = jsonDecode(response.body);
      final result = BoostPurchase.fromMap(body);

      if (!result.ok) {
        debugPrint('[Guess] hint refused: ${response.body}');
        return (result: result, game: null);
      }

      return (
        result: result,
        game: (body as Map)['game'] is Map
            ? GuessGame.fromMap(Map<String, dynamic>.from(body['game'] as Map))
            : null,
      );
    } catch (e) {
      debugPrint('[Guess] hint threw: $e');
      return fallback;
    }
  }

  /// Buy back the day that broke the streak.
  ///
  /// The server decides WHICH day, and sells only yesterday: anything
  /// older would let a long-dead streak be bought back whole. It
  /// refuses with `nothing_to_repair` when there is no such gap, which
  /// includes the case of a streak that is not actually broken.
  ///
  /// Returns the rebuilt streak - not an incremented one. The streak is
  /// derived from the games played, so the only honest way to report it
  /// after a repair is to read it back.
  static Future<({BoostPurchase result, GuessStreak streak, String? repaired})>
  repairStreak() async {
    const fallback = (
      result: BoostPurchase.offline,
      streak: GuessStreak.none,
      repaired: null,
    );

    try {
      final headers = await _headers();
      if (headers == null) return fallback;

      final response = await http.post(
        Uri.parse('$_base/wp-json/app/v2/guess/streak/repair'),
        headers: headers,
        body: jsonEncode(const {}),
      );

      final body = jsonDecode(response.body);
      final result = BoostPurchase.fromMap(body);

      if (!result.ok) {
        debugPrint('[Guess] repair refused: ${response.body}');
        return (result: result, streak: GuessStreak.none, repaired: null);
      }

      return (
        result: result,
        streak: (body as Map)['streak'] is Map
            ? GuessStreak.fromMap(
                Map<String, dynamic>.from(body['streak'] as Map),
              )
            : GuessStreak.none,
        repaired: body['repaired'] == null ? null : '${body['repaired']}',
      );
    } catch (e) {
      debugPrint('[Guess] repair threw: $e');
      return fallback;
    }
  }
}
