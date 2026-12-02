import 'dart:convert';

import 'package:drivelife/config/app_environment.dart';
import 'package:drivelife/services/auth_service.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// One day's trivia question, as this player is allowed to see it.
///
/// ── WHAT IS MISSING, AND WHY THAT IS NORMAL ────────────────────────
///
/// [question] and [options] are EMPTY until the clock has been started
/// or the game has closed. That is the server withholding them, not a
/// parse failure - see dl_trivia_game_public() in endpoints/trivia.php.
///
/// The whole game is ten seconds. A question the app could read an
/// hour early is a ten-second question with unlimited preparation, so
/// the app is not told it until the timer is running. [revealed] is how
/// a screen knows which of the two states it is in.
@immutable
class TriviaGame {
  const TriviaGame({
    required this.id,
    required this.number,
    required this.date,
    required this.isOpen,
    required this.isClosed,
    required this.seconds,
    required this.points,
    required this.playCount,
    required this.revealed,
    required this.answered,
    this.category = '',
    this.question = '',
    this.options = const [],
    this.opensAt,
    this.closesAt,
    this.remainingMs,
    this.myChoice,
    this.myElapsedMs,
    this.myCorrect,
    this.answerIndex,
    this.answer,
    this.optionCounts = const [],
  });

  final int id;
  final int number;
  final String date;

  final bool isOpen;
  final bool isClosed;

  /// How long this question allows, from the row rather than a
  /// constant - a harder one can be given longer without a release.
  final int seconds;

  final int points;
  final int playCount;

  /// Whether this player has started their clock. The reveal is the
  /// commitment: there is no second one.
  final bool revealed;

  /// Whether they got an answer in before it ran out.
  final bool answered;

  final String category;
  final String question;
  final List<String> options;

  final DateTime? opensAt;
  final DateTime? closesAt;

  /// What the SERVER says is left, at the moment it answered.
  ///
  /// The screen runs its own countdown so the bar moves smoothly, but
  /// it starts from this. A phone whose clock is five minutes out would
  /// otherwise show a timer that disagrees with the one being enforced.
  final int? remainingMs;

  final int? myChoice;
  final int? myElapsedMs;

  /// Null until close. Before then, "was I right" is the answer in
  /// disguise.
  final bool? myCorrect;

  final int? answerIndex;
  final String? answer;
  final List<int> optionCounts;

  /// Scheduled, but the clock has not reached it yet.
  ///
  /// The same three-state read as the guess game: the server sends two
  /// booleans and both false is the gap before the start. See
  /// GuessGame.notYetOpen, which exists for exactly the bug this
  /// prevents - options on screen that cannot be tapped.
  bool get notYetOpen => !isOpen && !isClosed;

  /// They saw it and ran out of time.
  ///
  /// Distinct from never having played, which is [revealed] false. The
  /// history list draws both as "Missed" while the two stay apart in
  /// the data.
  bool get ranOut => revealed && !answered;

  /// "8am", "8pm" - the clock as a person would say it.
  static String clockLabel(DateTime? at) {
    if (at == null) return '';

    final hour = at.hour % 12 == 0 ? 12 : at.hour % 12;
    final suffix = at.hour < 12 ? 'am' : 'pm';

    return at.minute == 0
        ? '$hour$suffix'
        : '$hour:${at.minute.toString().padLeft(2, '0')}$suffix';
  }

  String get opensLabel => clockLabel(opensAt);

  String get closesLabel => clockLabel(closesAt);

  /// "1.3s", as the card says it back to them.
  String get elapsedLabel {
    final ms = myElapsedMs;

    if (ms == null) return '';

    return '${(ms / 1000).toStringAsFixed(1)}s';
  }

  static int _int(dynamic value, [int fallback = 0]) {
    if (value is int) return value;
    if (value is num) return value.toInt();

    return int.tryParse('$value') ?? fallback;
  }

  static int? _intOrNull(dynamic value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) return value.toInt();

    return int.tryParse('$value');
  }

  /// Site-local wall clock strings, 'Y-m-d H:i:s'.
  ///
  /// Parsed as local rather than UTC on purpose: these are the times
  /// the game is advertised at, not instants, and "closes at 8pm" has
  /// to read as 8pm to everybody.
  static DateTime? _time(dynamic value) {
    final text = '${value ?? ''}'.trim();

    if (text.isEmpty) return null;

    return DateTime.tryParse(text.replaceFirst(' ', 'T'));
  }

  static List<String> _options(dynamic raw) {
    if (raw is! List) return const [];

    return raw.map((item) => '${item ?? ''}').toList();
  }

  factory TriviaGame.fromMap(Map<String, dynamic> map) => TriviaGame(
    id: _int(map['id']),
    number: _int(map['number'], _int(map['id'])),
    date: '${map['date'] ?? ''}',
    isOpen: map['is_open'] == true,
    isClosed: map['is_closed'] == true,
    // 10, matching the column default. Only reached against a server
    // that has not been updated.
    seconds: _int(map['seconds'], 10),
    points: _int(map['points'], 50),
    playCount: _int(map['play_count']),
    revealed: map['revealed'] == true,
    answered: map['answered'] == true,
    category: '${map['category'] ?? ''}',
    question: '${map['question'] ?? ''}',
    options: _options(map['options']),
    opensAt: _time(map['opens_at']),
    closesAt: _time(map['closes_at']),
    remainingMs: _intOrNull(map['remaining_ms']),
    myChoice: _intOrNull(map['my_choice']),
    myElapsedMs: _intOrNull(map['my_elapsed_ms']),
    myCorrect: map['my_correct'] is bool ? map['my_correct'] as bool : null,
    answerIndex: _intOrNull(map['answer_index']),
    answer: map['answer'] == null ? null : '${map['answer']}',
    optionCounts: (map['option_counts'] is List)
        ? (map['option_counts'] as List).map(_int).toList()
        : const [],
  );
}

/// One row of the trivia leaderboard.
@immutable
class TriviaRank {
  const TriviaRank({
    required this.place,
    required this.userId,
    required this.name,
    required this.username,
    required this.correct,
    required this.played,
    required this.isMe,
    this.image,
  });

  final int place;
  final int userId;
  final String name;
  final String username;

  /// What the board ranks on. Correct answers, not points - points
  /// would mix in everything else somebody has earned elsewhere.
  final int correct;

  final int played;
  final bool isMe;
  final String? image;

  String get bestName => name.trim().isNotEmpty ? name.trim() : username;

  factory TriviaRank.fromMap(Map<String, dynamic> map) => TriviaRank(
    place: TriviaGame._int(map['place']),
    userId: TriviaGame._int(map['user_id']),
    name: '${map['name'] ?? ''}',
    username: '${map['username'] ?? ''}',
    correct: TriviaGame._int(map['correct']),
    played: TriviaGame._int(map['played']),
    isMe: map['is_me'] == true,
    image: '${map['image'] ?? ''}'.isEmpty ? null : '${map['image']}',
  );
}

/// What came back from answering.
///
/// A failure is not an error here. Running out of time is an ordinary
/// outcome of a ten-second game and the screen has to draw it, so it
/// arrives as a value rather than an exception.
@immutable
class TriviaAnswer {
  const TriviaAnswer({required this.ok, required this.game, this.code});

  final bool ok;
  final TriviaGame? game;

  /// 'expired', 'already_answered', 'not_revealed', or null.
  final String? code;

  bool get expired => code == 'expired';
}

/// The daily question.
class TriviaAPI {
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

  /// Today's question, or null when none is scheduled.
  ///
  /// Null is a normal answer, not a failure: somebody has to write
  /// these and may not have. The home tile shows nothing rather than an
  /// empty frame.
  static Future<TriviaGame?> today({String? date}) async {
    try {
      final headers = await _headers();
      if (headers == null) return null;

      final endpoint = Uri.parse('$_base/wp-json/app/v2/trivia/today');

      final response = await http.get(
        date == null
            ? endpoint
            : endpoint.replace(queryParameters: {'date': date}),
        headers: headers,
      );

      if (response.statusCode != 200) return null;

      final body = jsonDecode(response.body);

      if (body is! Map || body['game'] is! Map) return null;

      return TriviaGame.fromMap(Map<String, dynamic>.from(body['game']));
    } catch (e) {
      debugPrint('[trivia] today failed: $e');

      return null;
    }
  }

  /// Start the clock and get the question.
  ///
  /// ── THIS IS A WRITE, AND IT CANNOT BE UNDONE ───────────────────
  ///
  /// It is the commitment. The server records the moment it answered
  /// and measures the ten seconds from there, so calling this and then
  /// not showing the question to somebody burns their go.
  ///
  /// Only ever call it from the Play button.
  static Future<TriviaGame?> reveal(int gameId) async {
    try {
      final headers = await _headers();
      if (headers == null) return null;

      final response = await http.post(
        Uri.parse('$_base/wp-json/app/v2/trivia/reveal'),
        headers: headers,
        body: jsonEncode({'game_id': gameId}),
      );

      final body = jsonDecode(response.body);

      if (body is! Map || body['game'] is! Map) return null;

      return TriviaGame.fromMap(Map<String, dynamic>.from(body['game']));
    } catch (e) {
      debugPrint('[trivia] reveal failed: $e');

      return null;
    }
  }

  /// Answer it.
  static Future<TriviaAnswer> play({
    required int gameId,
    required int choice,
  }) async {
    try {
      final headers = await _headers();

      if (headers == null) {
        return const TriviaAnswer(ok: false, game: null);
      }

      final response = await http.post(
        Uri.parse('$_base/wp-json/app/v2/trivia/play'),
        headers: headers,
        body: jsonEncode({'game_id': gameId, 'choice': choice}),
      );

      final body = jsonDecode(response.body);

      if (body is! Map) return const TriviaAnswer(ok: false, game: null);

      return TriviaAnswer(
        ok: body['success'] == true,
        game: body['game'] is Map
            ? TriviaGame.fromMap(Map<String, dynamic>.from(body['game']))
            : null,
        code: body['code'] == null ? null : '${body['code']}',
      );
    } catch (e) {
      debugPrint('[trivia] play failed: $e');

      return const TriviaAnswer(ok: false, game: null);
    }
  }

  /// The last N days, with what this player answered.
  static Future<List<TriviaGame>> history({int days = 7}) async {
    try {
      final headers = await _headers();
      if (headers == null) return const [];

      final response = await http.get(
        Uri.parse(
          '$_base/wp-json/app/v2/trivia/history',
        ).replace(queryParameters: {'days': '$days'}),
        headers: headers,
      );

      if (response.statusCode != 200) return const [];

      final body = jsonDecode(response.body);

      if (body is! Map || body['games'] is! List) return const [];

      return (body['games'] as List)
          .whereType<Map>()
          .map((row) => TriviaGame.fromMap(Map<String, dynamic>.from(row)))
          .toList();
    } catch (e) {
      debugPrint('[trivia] history failed: $e');

      return const [];
    }
  }

  static Future<List<TriviaRank>> leaderboard({int limit = 50}) async {
    try {
      final headers = await _headers();
      if (headers == null) return const [];

      final response = await http.get(
        Uri.parse(
          '$_base/wp-json/app/v2/trivia/leaderboard',
        ).replace(queryParameters: {'limit': '$limit'}),
        headers: headers,
      );

      if (response.statusCode != 200) return const [];

      final body = jsonDecode(response.body);

      if (body is! Map || body['entries'] is! List) return const [];

      return (body['entries'] as List)
          .whereType<Map>()
          .map((row) => TriviaRank.fromMap(Map<String, dynamic>.from(row)))
          .toList();
    } catch (e) {
      debugPrint('[trivia] leaderboard failed: $e');

      return const [];
    }
  }
}
