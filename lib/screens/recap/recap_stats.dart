import 'package:flutter/material.dart';

/// One person's year on DriveLife, as the recap tells it.
///
/// ── WHERE THESE NUMBERS COME FROM ──────────────────────────────────
///
/// Nowhere, yet. [RecapStats.demo] invents them so the experience can
/// be judged before the aggregation behind it is built.
///
/// Every field below is backed by something the app already stores, so
/// none of this is a wish list:
///
///   garage        ce_user_garage, via GarageAPI.getUserGarage
///   roads         RoadsAPI.mine()
///   posts/likes   ce_social_posts and its interactions
///   events        EventsAPI attendance and tickets
///   guess         dl_guess_* and GuessStreak
///   watch         WatchProgress plus the creators table
///   points        PointsAPI.mine() - lifetime, rank and country
///
/// The real version is one endpoint that counts those per user for a
/// date range and caches the answer, because a recap is read far more
/// often than it changes and nobody's 2026 is going to move in 2027.
///
/// ── WHY IT IS ONE FLAT OBJECT ──────────────────────────────────────
///
/// So a slide cannot go looking for data of its own. Everything the
/// recap shows arrives in one piece, which is what makes it safe to
/// render the whole story without a spinner between slides - and what
/// stops a half-loaded recap from showing somebody a zero that is only
/// a request that has not landed.
@immutable
class RecapStats {
  const RecapStats({
    required this.year,
    required this.firstName,
    required this.vehiclesOwned,
    required this.vehiclesAdded,
    required this.topVehicle,
    required this.topVehicleLikes,
    required this.roadsDriven,
    required this.milesLogged,
    required this.favouriteRoad,
    required this.postsShared,
    required this.likesReceived,
    required this.photosTagged,
    required this.eventsAttended,
    this.spotsLogged = 0,
    this.topGroup = '',
    this.topGroupPosts = 0,
    required this.favouriteEvent,
    required this.guessesPlayed,
    this.triviaPlayed = 0,
    this.triviaCorrect = 0,
    required this.guessesCorrect,
    required this.bestStreak,
    required this.videosWatched,
    required this.watchMinutes,
    required this.topCreator,
    required this.pointsEarned,
    required this.rank,
    required this.country,
    required this.topPercent,
    required this.character,
    required this.characterLine,
  });

  final int year;

  /// Used once, on the opening slide. A recap that says "your year"
  /// over and over is a report; one that says your name is a letter.
  final String firstName;

  // ── The garage ───────────────────────────────────────────────────
  final int vehiclesOwned;
  final int vehiclesAdded;
  final String topVehicle;
  final int topVehicleLikes;

  // ── The driving ──────────────────────────────────────────────────
  final int roadsDriven;
  final int milesLogged;
  final String favouriteRoad;

  // ── The posting ──────────────────────────────────────────────────
  final int postsShared;
  final int likesReceived;
  final int photosTagged;

  // ── The turning up ───────────────────────────────────────────────
  final int eventsAttended;

  /// Vehicles spotted in the wild and logged.
  ///
  /// A spot is a post with a vehicle written on it - the same row in
  /// the same table, told apart by spotted_vehicle being set. That is
  /// how create-post.php decides which points rule to award, so this
  /// cannot drift from what people were paid for.
  final int spotsLogged;

  /// The group they turned up in most, and how often.
  ///
  /// Measured on activity rather than membership: being in a group is
  /// not being active in one, and counting membership would hand the
  /// title to whichever group somebody joined first and forgot about.
  final String topGroup;
  final int topGroupPosts;
  final String favouriteEvent;

  // ── Guess the car ────────────────────────────────────────────────
  final int guessesPlayed;

  /// The second daily game. Counted beside the first rather than on a
  /// slide of its own: they are the same habit, and two near-identical
  /// slides in a row is where a story starts to feel like a report.
  final int triviaPlayed;
  final int triviaCorrect;
  final int guessesCorrect;
  final int bestStreak;

  // ── Watching ─────────────────────────────────────────────────────
  final int videosWatched;
  final int watchMinutes;
  final String topCreator;

  // ── Points ───────────────────────────────────────────────────────
  final int pointsEarned;

  /// Null when they have never earned anything.
  ///
  /// Not a number in that case, deliberately, and for the same reason
  /// MyPoints.rank is nullable: before anything awards points everybody
  /// shares last place, and "#40,000" is not a position.
  final int? rank;

  final String country;

  /// "Top 3% in the UK". Whole percent, never zero - a recap that tells
  /// somebody they are in the top 0% is a rounding error wearing a
  /// compliment.
  final int topPercent;

  // ── The payoff ───────────────────────────────────────────────────

  /// The Spotify trick: a label that sounds like a verdict.
  ///
  /// A number is a fact about you and a name is an identity, and only
  /// one of those gets screenshotted. The server picks it from the
  /// shape of the year - see [demo] for the rule this is standing in
  /// for.
  final String character;

  /// One line explaining the label, in the person's own numbers.
  final String characterLine;

  /// Hours, rounded the way a person would say it.
  String get watchHours {
    final hours = watchMinutes / 60;

    return hours >= 10 ? hours.round().toString() : hours.toStringAsFixed(1);
  }

  /// Both daily games together.
  int get gamesPlayed => guessesPlayed + triviaPlayed;

  int get gamesCorrect => guessesCorrect + triviaCorrect;

  /// How often they were right, as a whole percent.
  int get guessAccuracy =>
      gamesPlayed == 0 ? 0 : ((gamesCorrect / gamesPlayed) * 100).round();

  /// Everything the server sends, with a default for every field.
  ///
  /// ── WHY NOTHING HERE IS REQUIRED ───────────────────────────────
  ///
  /// The recap reaches across nearly every feature in the app, and the
  /// server leaves a section out when the table behind it is not
  /// deployed - see dl_recap_has_table(). A missing key is therefore
  /// an ordinary answer, not a broken one, and a parser that threw on
  /// it would take the whole year down over a feature nobody in this
  /// account uses.
  ///
  /// Zero is also what makes the slide disappear rather than show an
  /// empty one: recapSlides() drops any section whose number is zero.
  factory RecapStats.fromMap(Map<String, dynamic> map) {
    int number(String key) {
      final value = map[key];

      if (value is int) return value;
      if (value is num) return value.toInt();

      return int.tryParse('${value ?? ''}') ?? 0;
    }

    String text(String key) => '${map[key] ?? ''}'.trim();

    return RecapStats(
      year: number('year') == 0 ? DateTime.now().year : number('year'),
      firstName: text('first_name'),
      vehiclesOwned: number('vehicles_owned'),
      vehiclesAdded: number('vehicles_added'),
      topVehicle: text('top_vehicle'),
      topVehicleLikes: number('top_vehicle_likes'),
      roadsDriven: number('roads_driven'),
      milesLogged: number('miles_logged'),
      favouriteRoad: text('favourite_road'),
      postsShared: number('posts_shared'),
      likesReceived: number('likes_received'),
      photosTagged: number('photos_tagged'),
      eventsAttended: number('events_attended'),
      spotsLogged: number('spots_logged'),
      topGroup: text('top_group'),
      topGroupPosts: number('top_group_posts'),
      favouriteEvent: text('favourite_event'),
      guessesPlayed: number('guesses_played'),
      guessesCorrect: number('guesses_correct'),
      triviaPlayed: number('trivia_played'),
      triviaCorrect: number('trivia_correct'),
      bestStreak: number('best_streak'),
      // ── NOT SENT, AND NOT ASKED FOR ────────────────────────────
      //
      // The app tracks watch position on the device and the server has
      // never been told any of it, so there is no table to count.
      //
      // Left at zero rather than filled in from WatchProgress on the
      // way past: a recap is made to be screenshotted, and a number
      // the app asserts about itself is one anybody can edit. Zero
      // means recapSlides() drops the slide, which is the honest
      // outcome until the server records views.
      videosWatched: 0,
      watchMinutes: 0,
      topCreator: '',
      pointsEarned: number('points_earned'),
      rank: map['rank'] == null ? null : number('rank'),
      country: text('country').isEmpty ? 'UK' : text('country'),
      topPercent: number('top_percent'),
      character: text('character'),
      characterLine: text('character_line'),
    );
  }

  /// A believable year, for judging the thing before it is wired up.
  ///
  /// Deliberately not a perfect one: the accuracy is a little under
  /// half and there are three vehicles rather than ten, because a demo
  /// built on a superb year hides how the layout copes with a modest
  /// one. Every slide here has to read well for somebody who posted
  /// four times.
  factory RecapStats.demo() => const RecapStats(
    year: 2026,
    firstName: 'Keshanth',
    vehiclesOwned: 3,
    vehiclesAdded: 1,
    topVehicle: 'Nissan Skyline R34 GT-R',
    topVehicleLikes: 412,
    roadsDriven: 14,
    milesLogged: 2840,
    favouriteRoad: 'Hardknott Pass',
    postsShared: 37,
    likesReceived: 1294,
    photosTagged: 63,
    eventsAttended: 6,
    favouriteEvent: 'Players Classic',
    spotsLogged: 28,
    topGroup: 'JDM UK',
    topGroupPosts: 41,
    guessesPlayed: 211,
    guessesCorrect: 97,
    bestStreak: 23,
    videosWatched: 184,
    watchMinutes: 1960,
    topCreator: 'Mat Armstrong',
    pointsEarned: 18450,
    rank: 212,
    country: 'UK',
    topPercent: 3,
    character: 'The Weekend Driver',
    characterLine:
        'You drove more miles in August than the six months before it '
        'put together.',
  );
}
