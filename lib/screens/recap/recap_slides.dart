import 'package:cached_network_image/cached_network_image.dart';
import 'package:drivelife/screens/recap/recap_stats.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:flutter/material.dart';

/// The brand gold, as everywhere else in the app.
const Color kRecapGold = Color(0xFFAE9159);

const Color _ink = Color(0xFF08080A);

/// One screen of the story.
///
/// A slide owns its background and its content and nothing else - no
/// timing, no navigation, no knowledge of where it sits in the run.
/// The player holds all of that, which is what lets the order change
/// without touching a single slide.
@immutable
class RecapSlide {
  const RecapSlide({
    required this.build,
    required this.colours,
    this.seconds = 5,
  });

  /// Drawn inside the player's safe area and padding.
  ///
  /// [t] runs 0 to 1 across the slide's first moments, so content can
  /// arrive rather than appear. Passed in rather than owned by the
  /// slide so that going back re-runs it - a story that only animates
  /// the first time you see it looks broken the second.
  final Widget Function(BuildContext context, double t) build;

  /// Top to bottom. Every slide is its own colour, because a story that
  /// keeps one background reads as a form with pages.
  final List<Color> colours;

  final int seconds;
}

/// The whole story, in order.
///
/// ── WHY THE ORDER IS THIS ORDER ────────────────────────────────────
///
/// It opens on something everybody has (a garage), puts the two slides
/// that need a good year in the middle, and ends on the identity line,
/// which is the bit people screenshot. Points come second to last
/// because a number with a rank on it is the strongest fact the app
/// holds, and the character slide needs something to pay off.
///
/// A slide whose number is zero is dropped rather than shown empty -
/// see [recapSlides]. "You attended 0 events" is a scolding, and this
/// is meant to be a gift.
///
/// [onShare] is what the last slide's button calls. It is handed in
/// rather than built here because sharing has to STOP THE CLOCK first:
/// the final slide is eight seconds long and the story pops itself at
/// the end of it, which would close the screen out from under the
/// share sheet somebody had just opened.
List<RecapSlide> recapSlides(RecapStats stats, {VoidCallback? onShare}) {
  final slides = <RecapSlide>[
    _opening(stats),
    if (stats.vehiclesOwned > 0) _garage(stats),
    if (stats.roadsDriven > 0) _roads(stats),
    if (stats.postsShared > 0) _posts(stats),
    // Straight after the posts count, because it is the answer to the
    // question that number raises: which ones?
    if (stats.topPosts.isNotEmpty) _bestPosts(stats),
    if (stats.spotsLogged > 0) _spots(stats),
    if (stats.topGroupPosts > 0) _group(stats),
    if (stats.eventsAttended > 0) _events(stats),
    if (stats.gamesPlayed > 0) _guess(stats),
    if (stats.videosWatched > 0) _watch(stats),
    // Late, and deliberately: it is the slide that says the year was a
    // habit rather than a handful of good days, which is the note to
    // leave on before the verdict.
    if (stats.daysActive > 0) _rhythm(stats),
    if (stats.pointsEarned > 0) _points(stats),
    _character(stats, onShare),
  ];

  return slides;
}

// ── The slides ───────────────────────────────────────────────────────

RecapSlide _opening(RecapStats stats) => RecapSlide(
  colours: const [Color(0xFF1A1A1F), _ink],
  seconds: 4,
  build: (context, t) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      // Not "DriveLife Recap" - the header bar two inches above says
      // exactly that, and on the device the two sat close enough to
      // read as a mistake.
      _rise(t, 0, _label('Your year, wrapped')),
      const SizedBox(height: 14),
      _rise(
        t,
        0.15,
        DlHeading(
          '${stats.year}',
          fontSize: 96,
          height: 0.9,
          color: kRecapGold,
        ),
      ),
      const SizedBox(height: 10),
      _rise(
        t,
        0.3,
        DlHeading(
          'What a year,\n${stats.firstName}',
          fontSize: 44,
          height: 1.0,
          color: Colors.white,
        ),
      ),
      const SizedBox(height: 18),
      _rise(t, 0.45, _body('Here is yours, in numbers.')),
    ],
  ),
);

RecapSlide _garage(RecapStats stats) => RecapSlide(
  colours: const [Color(0xFF14202B), _ink],
  build: (context, t) => _statSlide(
    t: t,
    label: 'Your garage',
    value: '${stats.vehiclesOwned}',
    unit: stats.vehiclesOwned == 1 ? 'vehicle' : 'vehicles',
    lines: [
      if (stats.vehiclesAdded > 0)
        stats.vehiclesAdded == 1
            ? 'One of them joined this year.'
            : '${stats.vehiclesAdded} of them joined this year.',
      // Guarded, because the server sends an empty string for a
      // garage whose top vehicle has no make, model or plate on
      // record - and "The  did the heavy lifting" is how that reads
      // without this.
      if (stats.topVehicle.isNotEmpty && stats.topVehicleLikes > 0)
        'The ${stats.topVehicle} did the heavy lifting - '
            '${stats.topVehicleLikes} likes on its own.',
    ],
  ),
);

RecapSlide _roads(RecapStats stats) => RecapSlide(
  colours: const [Color(0xFF231B2E), _ink],
  build: (context, t) => _statSlide(
    t: t,
    label: 'On the road',
    value: _thousands(stats.milesLogged),
    unit: 'miles logged',
    lines: [
      'Across ${stats.roadsDriven} roads worth driving.',
      // ── NOT "YOU KEPT GOING BACK TO" ───────────────────────────
      //
      // That was the demo copy and the data cannot support it.
      // dl_road_users has a unique key on (road, user, kind), which
      // is what makes "I have driven this" idempotent - and it also
      // means the table cannot record driving the same road twice.
      //
      // The longest one is a fact it does hold.
      if (stats.favouriteRoad.isNotEmpty)
        'The longest was ${stats.favouriteRoad}.',
    ],
  ),
);

RecapSlide _posts(RecapStats stats) => RecapSlide(
  colours: const [Color(0xFF2B1A1A), _ink],
  build: (context, t) => _statSlide(
    t: t,
    label: 'What you shared',
    value: _thousands(stats.likesReceived),
    unit: 'likes received',
    lines: [
      'From ${stats.postsShared} posts.',
      if (stats.photosTagged > 0)
        'You were tagged in ${stats.photosTagged} photos by other people.',
    ],
  ),
);

/// The top three, with their pictures.
///
/// ── WHY THIS SLIDE LOOKS NOTHING LIKE THE OTHERS ───────────────────
///
/// Because eight screens of one enormous number become a spreadsheet
/// with a gradient behind it. A ranked list is the shape every Wrapped
/// has, and this is the only slide that shows somebody their own work
/// instead of a count of it.
RecapSlide _bestPosts(RecapStats stats) => RecapSlide(
  colours: const [Color(0xFF2A1726), _ink],
  seconds: 7,
  build: (context, t) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _rise(t, 0, _label('Your best of the year')),
      const SizedBox(height: 18),
      for (var i = 0; i < stats.topPosts.length; i++) ...[
        if (i > 0) const SizedBox(height: 12),
        _rise(t, 0.15 + (i * 0.12), _postRow(i + 1, stats.topPosts[i])),
      ],
    ],
  ),
);

Widget _postRow(int place, RecapPost post) {
  return Row(
    children: [
      SizedBox(
        width: 34,
        child: DlHeading(
          '$place',
          fontSize: 32,
          color: place == 1 ? kRecapGold : Colors.white38,
        ),
      ),
      const SizedBox(width: 10),
      ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(
          width: 58,
          height: 58,
          child: post.image == null
              // A post whose picture will not load is still a post
              // worth naming. The place and the likes carry it.
              ? const ColoredBox(color: Color(0xFF2E2E34))
              : CachedNetworkImage(
                  imageUrl: post.image!,
                  fit: BoxFit.cover,
                  memCacheWidth: 180,
                  errorWidget: (_, __, ___) =>
                      const ColoredBox(color: Color(0xFF2E2E34)),
                ),
        ),
      ),
      const SizedBox(width: 14),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            DlHeading(
              '${post.likes}',
              fontSize: 30,
              height: 1,
              color: Colors.white,
            ),
            Text(
              post.likes == 1 ? 'like' : 'likes',
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: kRecapGold,
              ),
            ),
          ],
        ),
      ),
    ],
  );
}

/// How often they were here, and when they were here most.
RecapSlide _rhythm(RecapStats stats) => RecapSlide(
  colours: const [Color(0xFF15232B), _ink],
  build: (context, t) => _statSlide(
    t: t,
    label: 'You showed up',
    value: '${stats.daysActive}',
    unit: stats.daysActive == 1 ? 'day this year' : 'days this year',
    lines: [
      if (stats.busiestMonth.isNotEmpty)
        '${stats.busiestMonth} was your busiest month.',
      if (stats.daysActive >= 180)
        'That is most days. Not many people manage that.'
      else if (stats.daysActive >= 52)
        'More than once a week, all year.',
    ],
  ),
);

RecapSlide _spots(RecapStats stats) => RecapSlide(
  colours: const [Color(0xFF1E2430), _ink],
  build: (context, t) => _statSlide(
    t: t,
    label: 'Spotted',
    value: '${stats.spotsLogged}',
    unit: stats.spotsLogged == 1 ? 'vehicle logged' : 'vehicles logged',
    lines: [
      'Cars other people walked straight past.',
      if (stats.spotsLogged >= 12) 'That is more than one a month, all year.',
    ],
  ),
);

RecapSlide _group(RecapStats stats) => RecapSlide(
  colours: const [Color(0xFF1B2A26), _ink],
  build: (context, t) => _statSlide(
    t: t,
    label: 'Your corner of it',
    // The group's NAME is the headline, not the number of posts in
    // it. Which group somebody belongs to is the identity; how many
    // times they posted there is the evidence for it.
    value: stats.topGroup,
    unit: 'was your home ground',
    lines: [
      stats.topGroupPosts == 1
          ? 'You turned up there once this year.'
          : 'You turned up there ${stats.topGroupPosts} times.',
      'More than anywhere else on DriveLife.',
    ],
  ),
);

RecapSlide _events(RecapStats stats) => RecapSlide(
  colours: const [Color(0xFF14261D), _ink],
  build: (context, t) => _statSlide(
    t: t,
    label: 'You turned up',
    value: '${stats.eventsAttended}',
    unit: stats.eventsAttended == 1 ? 'event' : 'events',
    lines: [
      if (stats.favouriteEvent.isNotEmpty)
        'The last was ${stats.favouriteEvent}.',
      'Some people only ever watch. You went.',
    ],
  ),
);

RecapSlide _guess(RecapStats stats) => RecapSlide(
  colours: const [Color(0xFF2B2414), _ink],
  build: (context, t) => _statSlide(
    t: t,
    // Both daily games, counted together. Two slides saying almost
    // the same thing back to back is where a story turns into a
    // report.
    label: 'The daily games',
    // The streak is the better headline when there is one - it is the
    // number people are proud of. Without one, the count of times they
    // turned up says the same thing less sharply.
    value: stats.bestStreak > 0
        ? '${stats.bestStreak}'
        : '${stats.gamesPlayed}',
    unit: stats.bestStreak > 0 ? 'day streak' : 'times played',
    lines: [
      if (stats.bestStreak > 0)
        'You played ${stats.gamesPlayed} times and got '
            '${stats.gamesCorrect} right.'
      else
        'You got ${stats.gamesCorrect} of them right.',
      'That is ${stats.guessAccuracy}%, on four options and one go.',
    ],
  ),
);

RecapSlide _watch(RecapStats stats) => RecapSlide(
  colours: const [Color(0xFF1B2130), _ink],
  build: (context, t) => _statSlide(
    t: t,
    label: 'Time well spent',
    value: stats.watchHours,
    unit: 'hours watched',
    lines: [
      'Over ${stats.videosWatched} videos.',
      'Nobody held your attention like ${stats.topCreator}.',
    ],
  ),
);

RecapSlide _points(RecapStats stats) => RecapSlide(
  colours: const [Color(0xFF2A2212), _ink],
  seconds: 6,
  build: (context, t) => _statSlide(
    t: t,
    label: 'Points',
    value: _thousands(stats.pointsEarned),
    unit: 'earned this year',
    lines: [
      // The rank is the whole slide when it exists. Without one the
      // number still stands on its own, which is why this is a list
      // rather than a sentence with a hole in it.
      if (stats.rank != null)
        'That puts you ${_ordinal(stats.rank!)} in the ${stats.country}.',
      if (stats.rank != null)
        'Top ${stats.topPercent}% of everybody driving with us.',
    ],
  ),
);

RecapSlide _character(RecapStats stats, VoidCallback? onShare) => RecapSlide(
  colours: const [Color(0xFF3A2E14), Color(0xFF14100A)],
  seconds: 8,
  build: (context, t) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _rise(t, 0, _label('Your ${stats.year} in one line')),
      const SizedBox(height: 18),
      _rise(
        t,
        0.2,
        DlHeading(
          stats.character,
          fontSize: 54,
          height: 0.95,
          color: kRecapGold,
        ),
      ),
      const SizedBox(height: 20),
      _rise(t, 0.4, _body(stats.characterLine)),
      const SizedBox(height: 34),
      _rise(
        t,
        0.6,
        Row(
          children: [
            // ── A REAL BUTTON NOW ────────────────────────────────
            //
            // This was a Container that looked like one and did
            // nothing at all. Its own gesture detector rather than
            // relying on the player's: the whole screen is a tap
            // target for "next slide", and the inner recogniser is
            // what stops a tap on Share also advancing past it.
            // ── NO BUTTON WHEN THERE IS NOTHING TO SEND ────────
            //
            // A card carrying one figure and a lot of empty space
            // makes somebody's year look smaller than it was, which
            // is the opposite of what sharing it is for. The screen
            // passes null for those years - see RecapStats
            // .worthSharing - and the button is not drawn at all
            // rather than drawn and dead.
            if (onShare != null)
              GestureDetector(
                onTap: onShare,
                behavior: HitTestBehavior.opaque,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: kRecapGold,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.ios_share_rounded,
                        size: 17,
                        color: Colors.white,
                      ),
                      SizedBox(width: 8),
                      Text(
                        'Share your recap',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    ],
  ),
);

// ── The shape every number slide shares ──────────────────────────────

/// Label, enormous number, unit, then the sentences underneath.
///
/// One builder rather than eight, because the whole effect depends on
/// the number landing in the same place every time. Eight hand-built
/// slides drift by a few points each and the story starts to feel like
/// a slideshow of screenshots.
Widget _statSlide({
  required double t,
  required String label,
  required String value,
  required String unit,
  required List<String> lines,
}) {
  return Column(
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _rise(t, 0, _label(label)),
      const SizedBox(height: 16),
      _rise(
        t,
        0.15,
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: DlHeading(
            value,
            fontSize: 118,
            height: 0.86,
            color: Colors.white,
          ),
        ),
      ),
      const SizedBox(height: 4),
      _rise(t, 0.28, DlHeading(unit, fontSize: 30, color: kRecapGold)),
      const SizedBox(height: 26),
      for (var i = 0; i < lines.length; i++) ...[
        if (i > 0) const SizedBox(height: 12),
        _rise(t, 0.4 + (i * 0.12), _body(lines[i])),
      ],
    ],
  );
}

// ── Small pieces ─────────────────────────────────────────────────────

Widget _label(String text) => Text(
  text.toUpperCase(),
  style: const TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w800,
    letterSpacing: 1.6,
    color: Colors.white54,
  ),
);

Widget _body(String text) => Text(
  text,
  style: const TextStyle(
    fontSize: 17.5,
    height: 1.45,
    fontWeight: FontWeight.w600,
    color: Colors.white,
  ),
);

/// Content arriving from below, a beat after the thing above it.
///
/// [delay] is where in the slide's opening this piece starts, as a
/// fraction. The stagger is the entire difference between a slide that
/// appears and one that is delivered - and it is cheap: no controllers,
/// no tickers of its own, just the player's one clock reaching here.
Widget _rise(double t, double delay, Widget child) {
  // ── THE WHOLE STAGGER FITS IN THE FIRST HALF ──────────────────────
  //
  // [delay] is spaced for readability at the call site - 0, 0.15, 0.28,
  // 0.4 - and is then compressed into the opening of the slide.
  //
  // Taken literally, the last line of a three-line slide started at
  // 0.64 and finished fading at 0.99: still arriving as the slide ended.
  // On the device that read as a slide that never quite settled, and
  // the last sentence was never on screen at full strength long enough
  // to be read.
  //
  // Compressed, the whole slide is up and still by halfway, and the
  // rest of its time is spent being read rather than assembled.
  final local = (((t - (delay * 0.42)) / 0.2)).clamp(0.0, 1.0);

  // Cubic ease-out. Fast off the mark and settling at the end, which is
  // how physical things move and why linear motion reads as cheap.
  final eased = 1 - ((1 - local) * (1 - local) * (1 - local));

  return Opacity(
    opacity: local,
    child: Transform.translate(
      offset: Offset(0, 26 * (1 - eased)),
      child: child,
    ),
  );
}

String _thousands(int value) {
  final digits = value.toString();
  final out = StringBuffer();

  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
    out.write(digits[i]);
  }

  return out.toString();
}

/// "212th", "1st", "23rd".
///
/// The teens are the whole reason this is not a lookup on the last
/// digit: 11, 12 and 13 take "th" while 1, 2 and 3 do not.
String _ordinal(int value) {
  final hundreds = value % 100;

  if (hundreds >= 11 && hundreds <= 13) return '${_thousands(value)}th';

  return switch (value % 10) {
    1 => '${_thousands(value)}st',
    2 => '${_thousands(value)}nd',
    3 => '${_thousands(value)}rd',
    _ => '${_thousands(value)}th',
  };
}
