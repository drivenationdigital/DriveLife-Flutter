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
    required this.favouriteEvent,
    required this.guessesPlayed,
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
  final String favouriteEvent;

  // ── Guess the car ────────────────────────────────────────────────
  final int guessesPlayed;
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

  /// How often the guess was right, as a whole percent.
  int get guessAccuracy =>
      guessesPlayed == 0 ? 0 : ((guessesCorrect / guessesPlayed) * 100).round();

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
