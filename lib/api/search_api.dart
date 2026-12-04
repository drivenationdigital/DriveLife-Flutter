import 'dart:convert';

import 'package:drivelife/config/app_environment.dart';
import 'package:drivelife/services/auth_service.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Why a search could not be answered.
///
/// Two outcomes, not three. There is no "signed out" case because the
/// endpoint is open - everything it searches is public content - so the
/// only way to get nothing is a network that failed or a server that is
/// not serving this route yet.
enum SearchFailure {
  /// The route answered with something that is not a search result.
  /// Usually endpoints/search.php not deployed.
  unavailable,

  /// The request never completed.
  offline,
}

/// One thing found.
@immutable
class SearchHit {
  const SearchHit({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.image,
    this.parentId,
  });

  /// An id however it arrived.
  ///
  /// wpdb hands aggregates back as strings and json_encode passes them
  /// through as strings, so a column that is an int in MySQL can still
  /// reach here as "11". A plain `as num` cast throws on that, taking
  /// the whole results list down over one row.
  static int _id(Object? raw) => switch (raw) {
    final num n => n.toInt(),
    final String s => int.tryParse(s.trim()) ?? 0,
    _ => 0,
  };

  factory SearchHit.fromMap(Map<String, dynamic> map) => SearchHit(
    id: _id(map['id']),
    parentId: map['parent_id'] == null ? null : _id(map['parent_id']),
    title: '${map['title'] ?? ''}'.trim(),
    subtitle: '${map['subtitle'] ?? ''}'.trim(),
    image: switch (map['image']) {
      final String url when url.trim().isNotEmpty => url.trim(),
      _ => null,
    },
  );

  final int id;
  final String title;
  final String subtitle;
  final String? image;

  /// What this belongs to, when it cannot be opened on its own.
  ///
  /// Only photos use it today: a photo is addressed by its gallery AND
  /// its own id, so one number is not enough to open it. Null for
  /// every other kind, which is why it is nullable rather than 0 -
  /// tapping a photo whose gallery is unknown should do nothing, and 0
  /// would open gallery zero instead.
  final int? parentId;
}

/// One heading and the things under it.
@immutable
class SearchGroup {
  const SearchGroup({
    required this.kind,
    required this.label,
    required this.items,
    this.relaxed = false,
    this.further = false,
  });

  factory SearchGroup.fromMap(Map<String, dynamic> map) => SearchGroup(
    kind: '${map['kind'] ?? ''}',
    label: '${map['label'] ?? ''}',
    relaxed: map['relaxed'] == true,
    further: map['further'] == true,
    items: [
      for (final raw in (map['items'] as List<dynamic>? ?? const []))
        if (raw is Map<String, dynamic>) SearchHit.fromMap(raw),
    ],
  );

  final String kind;
  final String label;
  final List<SearchHit> items;

  /// Whether this group had to widen the question to find anything.
  ///
  /// Today only events do, when nothing falls inside the asked-for
  /// dates. The screen says so, because showing next March's show
  /// under a question about this weekend otherwise reads as the date
  /// filter being broken.
  final bool relaxed;

  /// Whether this group is the nearest few OUTSIDE the radius asked
  /// for.
  ///
  /// A located search gets two groups of the same kind: what was
  /// inside the radius, then this. It carries its own label from the
  /// server naming the distance it is outside of, and the screen
  /// draws it quieter - it is an answer to a question nobody asked,
  /// which is useful but must not look like the one they did.
  final bool further;

  /// One line saying what this group is, for somebody who did not
  /// expect to be shown it.
  ///
  /// The fallback searches every kind, so a question about a car can
  /// come back with a heading for roads. Naming what each kind holds
  /// costs a line and stops that reading as a mistake.
  String get blurb => further
      // The label already says what this is, and the kind's blurb
      // ("Meets, shows and track days") under a heading about
      // distance reads as a second, unrelated group.
      ? ''
      : switch (kind) {
    'vehicles' => 'Cars in members\' garages',
    'users' => 'People on DriveLife',
    'events' => 'Meets, shows and track days',
    'venues' => 'Places to meet and drive to',
    'tracks' => 'Circuits and track-day venues',
    'clubs' => 'Owners clubs and groups',
    'roads' => 'Driving routes worth the detour',
    // Not photos somebody tagged - photos the plate scan recognised a
    // car in. Worth saying, because it is the only group here that can
    // be wrong about what it contains.
    'photos' => 'Cars spotted in gallery photos',
    _ => '',
  };
}

/// What the server understood the question to mean.
///
/// Worth carrying into the app rather than discarding: when a search
/// returns the wrong things, this is the difference between "the
/// routing misread me" and "there is nothing there", and it can be
/// shown without anybody reading a server log.
@immutable
class SearchIntent {
  const SearchIntent({
    required this.kinds,
    required this.terms,
    required this.timeframe,
    required this.source,
    this.keywords = const [],
    this.labels = const [],
    this.joiner = 'AND',
    this.inherited = false,
    this.from,
    this.to,
    this.place = '',
    this.radius = 0,
  });

  factory SearchIntent.fromMap(Map<String, dynamic> map) => SearchIntent(
    // ── null IS NOT A WORD ──────────────────────────────────────────
    //
    // Interpolating a null gives the four-character string "null",
    // which is not empty and so survives every emptiness check. A
    // stray null in the array would reach the screen as a chip
    // reading "null" and a query searching for it.
    kinds: [
      for (final k in (map['kinds'] as List<dynamic>? ?? const []))
        if (k != null && '$k'.trim().isNotEmpty) '$k'.trim(),
    ],
    terms: '${map['terms'] ?? ''}',
    timeframe: '${map['timeframe'] ?? ''}',
    source: '${map['source'] ?? ''}',
    keywords: [
      for (final k in (map['keywords'] as List<dynamic>? ?? const []))
        if (k != null && '$k'.trim().isNotEmpty) '$k'.trim(),
    ],
    labels: [
      for (final l in (map['labels'] as List<dynamic>? ?? const []))
        if (l != null && '$l'.trim().isNotEmpty) '$l'.trim(),
    ],
    joiner: '${map['joiner'] ?? 'AND'}',
    inherited: map['inherited'] == true,
    from: _date(map['from']),
    to: _date(map['to']),
    place: '${map['place'] ?? ''}'.trim(),
    // wpdb hands numbers back as strings and json_encode passes them
    // through as strings, so a plain double cast would throw on the
    // shape the server most often sends.
    radius: _miles(map['radius']),
  );

  static double _miles(Object? raw) => switch (raw) {
    final num n => n.toDouble(),
    final String s => double.tryParse(s.trim()) ?? 0,
    _ => 0,
  };

  static DateTime? _date(Object? raw) => switch (raw) {
    final String s when s.trim().isNotEmpty => DateTime.tryParse(s.trim()),
    _ => null,
  };

  final List<String> kinds;
  final String terms;
  final String timeframe;

  /// words | rules | cache | ai | fallback | throttled.
  final String source;

  /// The words that actually reached the query.
  ///
  /// Not the same as what was typed: filler is dropped and plurals
  /// trimmed, so "photos of GT3s" searches for "gt3". This is the one
  /// most useful thing to show somebody looking at results they did
  /// not expect - without it they cannot tell that "photos" was
  /// ignored rather than searched for and missed.
  final List<String> keywords;

  /// The kinds as people read them - "Tracks & circuits", not
  /// "tracks". Sent by the server so the app does not keep a second
  /// copy of the naming that would drift out of step with it.
  final List<String> labels;

  /// 'AND' when every word had to appear, 'OR' when nothing
  /// distinctive survived and any of them counted.
  final String joiner;

  /// The town the question named, or '' when it named none.
  ///
  /// Only ever read OUT of the question - never filled in from where
  /// the phone happens to be. A search that quietly narrowed to
  /// somewhere nobody mentioned is what the old "Near me" chip
  /// pretended to do, and the point of moving the scope into the
  /// question is that it is now visible in it.
  final String place;

  /// How far around [place], in miles. 0 when not located.
  final double radius;

  /// Whether the question narrowed the search to somewhere.
  ///
  /// Both halves: a place with no radius cannot filter, and a radius
  /// with no place has nothing to measure from.
  bool get isLocated => place.isNotEmpty && radius > 0;

  /// "within 25 miles of York", for the line under the question.
  String get where =>
      isLocated ? 'within ${radius.round()} miles of $place' : '';

  /// Whether this question named no kind of its own and carried on
  /// from the one before it.
  ///
  /// Said out loud on screen. A follow-up that silently searched
  /// something else would be indistinguishable from a misread
  /// question, and the whole point of a thread is that you can see
  /// what it thought you meant.
  final bool inherited;

  /// The dates a timeframe resolved to, when there was one.
  final DateTime? from;
  final DateTime? to;

  /// Whether the question was actually interpreted, as opposed to
  /// being searched for literally.
  ///
  /// 'words' counts: the server recognised "events" or "golf" and
  /// narrowed the search on that alone, without asking the model.
  /// Leaving it out would put "we looked everywhere" under a search
  /// that looked in exactly one place.
  static const Set<String> _routed = {'words', 'rules', 'cache', 'ai'};

  bool get wasRouted => _routed.contains(source);

  bool get hasDates => from != null && to != null;

  /// Whether a word the person typed was left out.
  ///
  /// Compared on stems, because the server trims a trailing "s" -
  /// "GT3s" becomes "gt3", and reporting that as dropped would be a
  /// lie that sends somebody hunting for a bug.
  bool droppedAnything(String question) {
    final typed = _stems(question);
    final used = keywords.map(_stem).toSet();

    return typed.any((word) => !used.contains(word));
  }

  static String _stem(String word) {
    final lower = word.toLowerCase();

    return lower.length > 3 && lower.endsWith('s')
        ? lower.substring(0, lower.length - 1)
        : lower;
  }

  static List<String> _stems(String text) => [
    for (final word in text.split(RegExp(r'[^A-Za-z0-9]+')))
      if (word.isNotEmpty) _stem(word),
  ];
}

/// An answer, or a reason there is none.
@immutable
class SearchOutcome {
  const SearchOutcome.ok({
    required this.query,
    required this.groups,
    required this.intent,
  }) : failure = null;

  const SearchOutcome.failed(this.failure)
    : query = '',
      groups = const [],
      intent = null;

  final String query;
  final List<SearchGroup> groups;
  final SearchIntent? intent;
  final SearchFailure? failure;

  bool get ok => failure == null;

  /// Found nothing, as opposed to failed. A different screen.
  bool get empty => ok && groups.isEmpty;

  int get total => groups.fold(0, (sum, g) => sum + g.items.length);
}

/// Free-text search.
///
/// One question in, grouped results out. The interpreting happens
/// server-side - see php-api/endpoints/search.php - because the rules
/// for what a question means change far more often than the app ships.
class SearchAPI {
  static final AuthService _auth = AuthService();

  static String get _base => AppEnvironment.wordpressBase;

  /// Ask a question.
  ///
  /// The token is sent when there is one but not required: the
  /// endpoint is open, and it only uses the caller's identity to
  /// rate-limit the AI routing. A signed-out search still works.
  /// How the question reads, before searching for anything.
  ///
  /// ── WHY THIS IS A SECOND CALL ────────────────────────────────────
  ///
  /// So the screen can say what it understood while the search is
  /// still running. The route touches no tables, so it answers in
  /// milliseconds, and "Reading that as: Events, Sun 28 Dec" is on
  /// screen before the results are.
  ///
  /// Null when the words alone did not settle it - which is not a
  /// failure, it means the search itself will decide. The screen shows
  /// a plain "Searching" for those rather than inventing a guess.
  static Future<SearchIntent?> parse(
    String question, {
    List<String> context = const [],
  }) async {
    final text = question.trim();

    if (text.isEmpty) {
      return null;
    }

    try {
      final token = await _auth.getToken();

      final response = await http
          .post(
            Uri.parse('$_base/wp-json/app/v2/search/parse'),
            headers: {
              'Content-Type': 'application/json',
              if (token != null) 'Authorization': 'Bearer $token',
            },
            body: jsonEncode({'q': text, 'context': context}),
          )
          // Short on purpose. This is the step that exists to be fast,
          // and a slow one is worth skipping rather than waiting for -
          // the search behind it answers the same question properly.
          .timeout(const Duration(seconds: 6));

      if (response.statusCode != 200) {
        return null;
      }

      final decoded = jsonDecode(response.body);

      if (decoded is! Map<String, dynamic>) {
        return null;
      }

      return switch (decoded['intent']) {
        final Map<String, dynamic> m => SearchIntent.fromMap(m),
        _ => null,
      };
    } catch (error) {
      // Silent on purpose: this is an enhancement to the waiting
      // state, and the search is still going to answer.
      debugPrint('SearchAPI.parse failed: $error');

      return null;
    }
  }

  static Future<SearchOutcome> ask(
    String question, {
    int limit = 24,
    List<String> context = const [],
  }) async {
    final text = question.trim();

    if (text.isEmpty) {
      return const SearchOutcome.ok(query: '', groups: [], intent: null);
    }

    try {
      final token = await _auth.getToken();

      final response = await http
          .post(
            Uri.parse('$_base/wp-json/app/v2/search'),
            headers: {
              'Content-Type': 'application/json',
              if (token != null) 'Authorization': 'Bearer $token',
            },
            body: jsonEncode({
              'q': text,
              'limit': limit,
              'context': context,
            }),
          )
          // The server caps its own AI call at five seconds and falls
          // back to a keyword search, so anything past this is the
          // network rather than the model. Long enough to be patient,
          // short enough that a dead connection does not hold the
          // screen on a spinner.
          .timeout(const Duration(seconds: 20));

      if (response.statusCode != 200) {
        return const SearchOutcome.failed(SearchFailure.unavailable);
      }

      final decoded = jsonDecode(response.body);

      if (decoded is! Map<String, dynamic> || decoded['success'] != true) {
        return const SearchOutcome.failed(SearchFailure.unavailable);
      }

      return SearchOutcome.ok(
        query: '${decoded['query'] ?? text}',
        groups: [
          for (final raw in (decoded['groups'] as List<dynamic>? ?? const []))
            if (raw is Map<String, dynamic>) SearchGroup.fromMap(raw),
        ],
        intent: switch (decoded['intent']) {
          final Map<String, dynamic> m => SearchIntent.fromMap(m),
          _ => null,
        },
      );
    } catch (error) {
      debugPrint('SearchAPI.ask failed: $error');

      return const SearchOutcome.failed(SearchFailure.offline);
    }
  }
}
