import 'package:drivelife/utils/image_decode.dart';
import 'dart:async';

import 'package:drivelife/api/search_api.dart';
import 'package:drivelife/models/driving_road.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/routes.dart';
import 'package:drivelife/screens/roads/road_detail_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

const Color _gold = Color(0xFFAE9159);

/// The route a result opens, and the arguments it opens with.
///
/// Top-level and pure so a test can push every kind through the real
/// AppRoutes.generateRoute and find out whether the screen on the
/// other end actually accepts them. That is not a theoretical worry:
/// VehicleDetailScreen takes its id as a String and the route passes
/// whatever it is given straight in, so sending the int this API
/// returns threw a type error at the moment of navigation - after the
/// tap, with the results still on screen.
///
/// Null for a kind that has no named route. Roads are the one case:
/// their screen takes a model object rather than a map.
({String name, Map<String, dynamic> arguments})? searchRouteFor(
  String kind,
  int id, {
  int? parentId,
}) => switch (kind) {
  // ── EVERY ID THAT CROSSES A ROUTE GOES AS A STRING ──────────────
  //
  // Except where the screen's own contract is an int. The ids arrive
  // from PHP as strings about as often as numbers, so the shape here
  // is chosen to match what each screen declares, not what the JSON
  // happened to hold.
  'vehicles' => (name: AppRoutes.vehicleDetail, arguments: {'garageId': '$id'}),
  'users' => (name: AppRoutes.viewProfile, arguments: {'userId': id}),
  'events' => (
    name: AppRoutes.eventDetail,
    arguments: {
      'event': {'id': id},
    },
  ),
  'venues' => (name: AppRoutes.venueDetails, arguments: {'venueId': '$id'}),
  'tracks' => (name: AppRoutes.trackDetails, arguments: {'trackId': '$id'}),
  'clubs' => (name: AppRoutes.clubDetail, arguments: {'clubId': id}),

  // ── A PHOTO NEEDS TWO IDS ───────────────────────────────────────
  //
  // Its gallery and itself. Without the gallery there is nothing to
  // open, so it returns null rather than guessing one - opening the
  // wrong gallery would be worse than the tap doing nothing.
  'photos' when parentId != null => (
    name: AppRoutes.galleryDetail,
    arguments: {'galleryId': parentId, 'photoId': id},
  ),

  _ => null,
};

/// Whether this kind is worth showing as a picture.
///
/// Everything but people. A car, a photo, an event flyer, a road - the
/// image IS most of the answer, and a bigger one answers faster than
/// its title does. People are the exception: most profiles have no
/// avatar, so a grid of them is a grid of grey circles with initials
/// underneath, which is slower to read than a list and takes four
/// times the space to say the same thing.
bool searchKindIsVisual(String kind) => kind != 'users';

IconData searchKindIcon(String kind) => switch (kind) {
  'vehicles' => Icons.directions_car_filled_rounded,
  'users' => Icons.person_rounded,
  'events' => Icons.event_rounded,
  'venues' => Icons.place_rounded,
  'tracks' => Icons.sports_score_rounded,
  'clubs' => Icons.groups_rounded,
  'roads' => Icons.route_rounded,
  'photos' => Icons.photo_library_rounded,
  _ => Icons.search_rounded,
};

/// "Sat 5 - Sun 6 Dec", or one day when the range is a single day.
///
/// Top-level and pure so it can be tested without a widget tree. The
/// wording matters: a question about "this weekend" has to come back
/// naming the actual days, or somebody cannot tell whether the app
/// agreed with them about which weekend they meant.
String searchDateRange(DateTime from, DateTime to) {
  final sameDay =
      from.year == to.year && from.month == to.month && from.day == to.day;

  if (sameDay) {
    return DateFormat('EEE d MMM').format(from);
  }

  // The month is named once when both days share it: "Sat 5 - Sun 6
  // Dec" rather than "Sat 5 Dec - Sun 6 Dec".
  final sameMonth = from.year == to.year && from.month == to.month;

  final left = DateFormat(sameMonth ? 'EEE d' : 'EEE d MMM').format(from);
  final right = DateFormat('EEE d MMM').format(to);

  return '$left - $right';
}

/// A quiet line with an icon. The screen's explanatory voice.
class SearchNote extends StatelessWidget {
  const SearchNote({required this.icon, required this.text, super.key});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1.5),
          child: Icon(icon, size: 14, color: theme.subtextColor),
        ),
        const SizedBox(width: 7),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.35,
              fontWeight: FontWeight.w500,
              color: theme.subtextColor,
            ),
          ),
        ),
      ],
    );
  }
}

/// The words that actually reached the query, as chips.
///
/// Chips rather than a sentence because the exact words matter and so
/// do the boundaries between them: "gt3" and "911" being two separate
/// terms, both required, is the thing being communicated.
class SearchedFor extends StatelessWidget {
  const SearchedFor({required this.intent, super.key});

  final SearchIntent intent;

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);
    final anyOf = intent.joiner == 'OR' && intent.keywords.length > 1;

    return Wrap(
      spacing: 7,
      runSpacing: 7,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          anyOf ? 'Matching any of' : 'Searched for',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: theme.subtextColor,
          ),
        ),
        for (final word in intent.keywords)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: _gold.withValues(alpha: theme.isDarkMode ? 0.2 : 0.14),
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: _gold.withValues(alpha: 0.42)),
            ),
            child: Text(
              word,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: theme.isDarkMode ? const Color(0xFFE7D3A8) : _gold,
              ),
            ),
          ),
      ],
    );
  }
}

/// The count, the words, and the dates.
///
/// ── WHY A RESULTS SCREEN EXPLAINS ITSELF ───────────────────────────
///
/// A box that takes a whole sentence will often answer a different
/// question from the one asked. "Photos of GT3s" searches for "gt3":
/// the rest is filler, and a GT3 owner who typed that and got nothing
/// has no way to tell whether the word "photos" was the problem, or
/// there are no GT3s, or search is broken.
///
/// So this says what it looked for before the results do. That one
/// line turns a dead end into something somebody can act on - drop a
/// word, use a model name, try the make.
///
/// It is deliberately quiet. This is an explanation, not a
/// diagnostic: the words and the dates, and nothing about routing,
/// caches or models. The admin page (dl-search-admin.php) has the
/// rest.
///
/// One block above the results rather than a note under each group,
/// because it applies to the whole search and repeating it per group
/// would be five copies of one sentence.
class SearchExplainer extends StatelessWidget {
  const SearchExplainer({required this.outcome, super.key});

  final SearchOutcome outcome;

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);
    final intent = outcome.intent;
    final total = outcome.total;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$total result${total == 1 ? '' : 's'}',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.3,
            color: theme.textColor,
          ),
        ),

        if (intent != null && intent.keywords.isNotEmpty) ...[
          const SizedBox(height: 12),
          SearchedFor(intent: intent),
        ],

        if (intent != null && intent.hasDates) ...[
          const SizedBox(height: 9),
          SearchNote(
            icon: Icons.event_rounded,
            text: searchDateRange(intent.from!, intent.to!),
          ),
        ],

        // ── WHERE IT LOOKED, AND HOW FAR ────────────────────────────
        //
        // A radius silently removes results, which makes it the one
        // thing on this screen that MUST be visible: an answer that
        // left out the meet 30 miles away looks identical to there
        // being no meet, and only this line tells them apart.
        //
        // The radius is also the model's guess when the question gave
        // no number, so somebody has to be able to see that 25 was
        // chosen for them before they can disagree with it.
        if (intent != null && intent.isLocated) ...[
          const SizedBox(height: 9),
          SearchNote(
            icon: Icons.place_rounded,
            text: 'Looked ${intent.where}.',
          ),
        ],

        // Only worth saying when something was actually left out.
        // "Nothing ignored" is not news.
        if (intent != null && intent.droppedAnything(outcome.query)) ...[
          const SizedBox(height: 9),
          const SearchNote(
            icon: Icons.filter_alt_off_rounded,
            text: 'Common words were ignored so the useful ones could match.',
          ),
        ],

        // ── SAY WHEN A FOLLOW-UP CARRIED SOMETHING FORWARD ────────
        //
        // "what about in scotland?" names no kind, so it searched
        // whatever the question before it did. That is the right
        // answer and an invisible one: unsaid, it is impossible to
        // tell from the search having simply misread the question.
        if (intent != null && intent.inherited) ...[
          const SizedBox(height: 9),
          SearchNote(
            icon: Icons.subdirectory_arrow_right_rounded,
            text: intent.labels.isEmpty
                ? 'Carried on from your last question.'
                : 'Carried on from your last question, still in '
                      '${intent.labels.join(' and ').toLowerCase()}.',
          ),
        ],

        // The fallback searches every kind because it has no idea
        // which one was meant. Without this the breadth looks like a
        // bug: ask about a car, get a heading for roads.
        if (intent != null && !intent.wasRouted) ...[
          const SizedBox(height: 9),
          const SearchNote(
            icon: Icons.travel_explore_rounded,
            text: 'We looked everywhere for this one.',
          ),
        ],
      ],
    );
  }
}

/// A group heading: what it is, how many, and any caveat.
class SearchGroupHeading extends StatelessWidget {
  const SearchGroupHeading({required this.group, super.key});

  final SearchGroup group;

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            // ── THE OVERFLOW GROUP READS QUIETER ────────────────────
            //
            // Same kind, so the same results tile and the same tap -
            // but these were OUTSIDE what was asked for, and a
            // heading in gold at full weight would make them look
            // like the answer rather than the footnote. The arrow
            // says "and then these"; the subtext colour says they
            // are not what you asked for.
            Icon(
              group.further
                  ? Icons.explore_outlined
                  : searchKindIcon(group.kind),
              size: 15,
              color: group.further ? theme.subtextColor : _gold,
            ),
            const SizedBox(width: 7),
            // Flexible, not a bare Text: these labels come from the
            // server and one of them is now "A bit further than 25
            // miles", which overflowed a 320pt phone by 96 pixels in
            // caps with letter spacing. Flexible rather than Expanded
            // so the count stays beside the label instead of being
            // pushed to the far edge.
            Flexible(
              child: Text(
                group.label.toUpperCase(),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.9,
                  color: group.further ? theme.subtextColor : theme.textColor,
                ),
              ),
            ),
            const SizedBox(width: 7),
            // The count beside the heading, not under it: with five
            // groups the useful question is "how many of each".
            Text(
              '${group.items.length}',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: theme.subtextColor,
              ),
            ),
          ],
        ),

        // Said once, under the heading that needs it: these are
        // results the radius ruled out, which is the one thing
        // somebody has to know before reading them as near.
        if (group.further) ...[
          const SizedBox(height: 3),
          Padding(
            padding: const EdgeInsets.only(left: 22),
            child: Text(
              'Outside what you asked for, but the nearest there is',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: theme.subtextColor,
              ),
            ),
          ),
        ],

        if (group.blurb.isNotEmpty) ...[
          const SizedBox(height: 3),
          Padding(
            padding: const EdgeInsets.only(left: 22),
            child: Text(
              group.blurb,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: theme.subtextColor,
              ),
            ),
          ),
        ],

        // ── THE WIDENED DATE FILTER ──────────────────────────────────
        //
        // Nothing fell inside the asked-for dates, so the server
        // dropped the filter rather than answering "none". Saying so
        // is the difference between a helpful widening and an
        // apparently broken date filter.
        if (group.relaxed) ...[
          const SizedBox(height: 7),
          Container(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            decoration: BoxDecoration(
              color: _gold.withValues(alpha: theme.isDarkMode ? 0.12 : 0.09),
              borderRadius: BorderRadius.circular(9),
            ),
            child: const SearchNote(
              icon: Icons.event_busy_rounded,
              text: 'Nothing on those dates, so these are from any date.',
            ),
          ),
        ],
      ],
    );
  }
}

/// One result, with the picture doing the talking.
///
/// ── WHY THE IMAGE IS THIS BIG ──────────────────────────────────────
///
/// The old row gave it 46 pixels, which is enough to tell a car from a
/// person and nothing else. At this size you can tell WHICH car, which
/// is the actual question somebody is asking when they search for one.
/// The text shrinks to pay for it: a title is confirmation of what the
/// picture already said, so it can afford to be smaller.
///
/// Square on purpose, and the same square for every kind. Cover photos
/// come in every shape there is, and a grid where each tile is a
/// different height reads as broken rather than as varied.
class SearchResultTile extends StatelessWidget {
  const SearchResultTile({
    required this.kind,
    required this.hit,
    this.onTap,
    super.key,
  });

  final String kind;
  final SearchHit hit;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: SearchImage(kind: kind, hit: hit, radius: 12),
            ),
            const SizedBox(height: 7),
            Padding(
              padding: const EdgeInsets.only(left: 1, right: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    hit.title,
                    // Two lines, because a title under a tile is
                    // narrow: "Volkswagen Golf GTI Clubsport" does not
                    // fit on one and truncating it to "Volkswagen
                    // Golf…" loses the part that was searched for.
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.25,
                      fontWeight: FontWeight.w700,
                      color: theme.textColor,
                    ),
                  ),
                  if (hit.subtitle.isNotEmpty) ...[
                    const SizedBox(height: 1),
                    Text(
                      hit.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                        color: theme.subtextColor,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One person, as a line rather than a tile.
///
/// A handle is the whole answer here - there is usually no photo to
/// show, and @kesh takes one line to say what a 160-pixel square of
/// grey would not say at all.
class SearchPersonRow extends StatelessWidget {
  const SearchPersonRow({required this.hit, this.onTap, super.key});

  final SearchHit hit;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Row(
            children: [
              SizedBox(
                width: 44,
                height: 44,
                child: SearchImage(kind: 'users', hit: hit, radius: 22),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      hit.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: theme.textColor,
                      ),
                    ),
                    if (hit.subtitle.isNotEmpty) ...[
                      const SizedBox(height: 1),
                      Text(
                        hit.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          color: theme.subtextColor,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: theme.subtextColor.withValues(alpha: 0.6),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The picture, or something honest in its place.
///
/// Fills whatever box it is given, so the tile decides the size and
/// this decides what goes in it. A dead URL falls back to the kind's
/// icon rather than Flutter's broken-image glyph: the result is still
/// real and still opens, it just has no photo.
class SearchImage extends StatelessWidget {
  const SearchImage({
    required this.kind,
    required this.hit,
    this.radius = 12,
    super.key,
  });

  final String kind;
  final SearchHit hit;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    final placeholder = DecoratedBox(
      decoration: BoxDecoration(
        color: theme.isDarkMode
            ? Colors.white.withValues(alpha: 0.07)
            : const Color(0xFFEFEFEF),
        borderRadius: BorderRadius.circular(radius),
      ),
      // Measured rather than guessed from the corner radius: the same
      // icon sits in a 44-pixel avatar and a 170-pixel tile, and an
      // icon that does not scale with its box looks lost in one and
      // cramped in the other.
      child: LayoutBuilder(
        builder: (_, constraints) {
          final side = constraints.biggest.shortestSide;

          return Center(
            child: Icon(
              searchKindIcon(kind),
              size: (side.isFinite ? side : 44) * 0.3,
              color: theme.subtextColor.withValues(alpha: 0.75),
            ),
          );
        },
      ),
    );

    final image = hit.image;

    if (image == null) {
      return placeholder;
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Image.network(
        image,
        // Decoded for no wider than the screen; the source can be far wider.
        cacheWidth: decodeWidthFor(context),
        fit: BoxFit.cover,
        // Sized by the parent, so width and height are deliberately
        // absent: double.infinity makes it fill the tile.
        width: double.infinity,
        height: double.infinity,
        errorBuilder: (_, _, _) => placeholder,
      ),
    );
  }
}

/// How far along one question is.
enum SearchStage {
  /// Asked, nothing back yet.
  reading,

  /// The question has been read, and the search is running.
  ///
  /// This is the only stage that can name what it is doing, because
  /// it is the only one that knows. See SearchAPI.parse.
  searching,

  /// Answered.
  done,

  /// Could not be answered.
  failed,
}

/// One question and whatever has come back for it so far.
///
/// ── A THREAD, NOT A SCREEN THAT RELOADS ────────────────────────────
///
/// Keeping the previous questions on screen is most of what makes a
/// follow-up feel like a follow-up: you can see what you asked, what
/// it thought you meant, and what it found, and ask the next thing
/// without losing any of it.
@immutable
class SearchTurn {
  const SearchTurn({
    required this.question,
    this.stage = SearchStage.reading,
    this.reading,
    this.outcome,
  });

  final String question;
  final SearchStage stage;

  /// What the fast parse made of the question, when it got back
  /// before the search did. Null means it could not be settled by
  /// words alone, which is not an error.
  final SearchIntent? reading;

  final SearchOutcome? outcome;

  SearchTurn copyWith({
    SearchStage? stage,
    SearchIntent? reading,
    SearchOutcome? outcome,
  }) => SearchTurn(
    question: question,
    stage: stage ?? this.stage,
    reading: reading ?? this.reading,
    outcome: outcome ?? this.outcome,
  );

  /// The kinds a follow-up should carry on from.
  ///
  /// Empty unless this turn actually settled on something narrow: a
  /// question that looked everywhere tells the next one nothing, and
  /// inheriting it would make every follow-up look everywhere too.
  List<String> get contextKinds {
    final intent = outcome?.intent ?? reading;

    if (intent == null || !intent.wasRouted || intent.kinds.length > 3) {
      return const [];
    }

    return intent.kinds;
  }
}

/// The question, as the person asked it.
class SearchQuestionBubble extends StatelessWidget {
  const SearchQuestionBubble({required this.question, super.key});

  final String question;

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    return Align(
      alignment: Alignment.centerRight,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 300),
        margin: const EdgeInsets.only(left: 40),
        padding: const EdgeInsets.fromLTRB(14, 9, 14, 10),
        decoration: BoxDecoration(
          color: _gold.withValues(alpha: theme.isDarkMode ? 0.22 : 0.16),
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(16),
            topRight: Radius.circular(16),
            bottomLeft: Radius.circular(16),
            bottomRight: Radius.circular(4),
          ),
        ),
        child: Text(
          question,
          style: TextStyle(
            fontSize: 14,
            height: 1.3,
            fontWeight: FontWeight.w600,
            color: theme.textColor,
          ),
        ),
      ),
    );
  }
}

/// What it is doing, while it is doing it.
///
/// ── EVERY WORD HERE IS TRUE WHEN IT IS SHOWN ───────────────────────
///
/// It would be easy, and would look the same, to cycle through
/// "Reading your question", "Searching events", "Checking dates" on a
/// timer. That version claims to search events on a question that
/// never touches them, and the first time somebody notices, nothing
/// else the screen says can be trusted either.
///
/// So this says only what it knows: a generic line until the parse
/// comes back, and the real kinds once it has.
class SearchThinking extends StatefulWidget {
  const SearchThinking({required this.turn, super.key});

  final SearchTurn turn;

  /// The line shown for a turn at this stage. Pure, so the wording can
  /// be tested without running the animation.
  static String lineFor(SearchTurn turn) {
    final reading = turn.reading;

    if (turn.stage == SearchStage.reading || reading == null) {
      return 'Reading your question';
    }

    final labels = reading.labels.isNotEmpty ? reading.labels : reading.kinds;

    if (labels.isEmpty) {
      return 'Searching';
    }

    return 'Searching ${_list(labels)}';
  }

  static String _list(List<String> parts) => switch (parts.length) {
    0 => '',
    1 => parts.first.toLowerCase(),
    2 => '${parts[0].toLowerCase()} and ${parts[1].toLowerCase()}',
    _ =>
      '${parts.take(parts.length - 1).map((p) => p.toLowerCase()).join(', ')}'
          ' and ${parts.last.toLowerCase()}',
  };

  @override
  State<SearchThinking> createState() => _SearchThinkingState();
}

class _SearchThinkingState extends State<SearchThinking>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat();

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);
    final reading = widget.turn.reading;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            AnimatedBuilder(
              animation: _pulse,
              builder: (_, _) => Row(
                children: [
                  for (var i = 0; i < 3; i++) ...[
                    if (i > 0) const SizedBox(width: 4),
                    Opacity(
                      // Staggered thirds, so the three dots read as a
                      // wave rather than blinking together.
                      opacity: 0.3 + 0.7 * _wave((_pulse.value - i / 6) % 1),
                      child: Container(
                        width: 6,
                        height: 6,
                        decoration: const BoxDecoration(
                          color: _gold,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: Text(
                SearchThinking.lineFor(widget.turn),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: theme.subtextColor,
                ),
              ),
            ),
          ],
        ),

        // The dates, once they are known. This is the single most
        // useful thing to show early: a question about "the 28th"
        // that resolved to the wrong year is obvious here and
        // invisible in a list of results.
        if (reading != null && reading.hasDates) ...[
          const SizedBox(height: 7),
          SearchNote(
            icon: Icons.event_rounded,
            text: searchDateRange(reading.from!, reading.to!),
          ),
        ],

        const SizedBox(height: 14),
        const SearchSkeleton(),
      ],
    );
  }

  /// 0 at the ends, 1 in the middle.
  static double _wave(double t) => t < 0.5 ? t * 2 : (1 - t) * 2;
}

/// Placeholder tiles, so the answer does not arrive into an empty page.
///
/// Deliberately the same shape and size as real results: the list does
/// not jump when they are replaced, which is what makes the arrival
/// read as the answer appearing rather than the page reloading.
class SearchSkeleton extends StatefulWidget {
  const SearchSkeleton({this.tiles = 4, super.key});

  final int tiles;

  @override
  State<SearchSkeleton> createState() => _SearchSkeletonState();
}

class _SearchSkeletonState extends State<SearchSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shimmer = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..repeat();

  @override
  void dispose() {
    _shimmer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    final base = theme.isDarkMode
        ? Colors.white.withValues(alpha: 0.05)
        : const Color(0xFFF1F1F1);

    final lift = theme.isDarkMode
        ? Colors.white.withValues(alpha: 0.10)
        : const Color(0xFFE4E4E4);

    Widget block(double height, double widthFactor, int step) =>
        AnimatedBuilder(
          animation: _shimmer,
          builder: (_, _) {
            final t = (_shimmer.value + step * 0.18) % 1;

            return FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: widthFactor,
              child: Container(
                height: height,
                decoration: BoxDecoration(
                  color: Color.lerp(base, lift, t < 0.5 ? t * 2 : (1 - t) * 2),
                  borderRadius: BorderRadius.circular(height > 30 ? 12 : 4),
                ),
              ),
            );
          },
        );

    Widget tile(int step) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AspectRatio(aspectRatio: 1, child: block(200, 1, step)),
        const SizedBox(height: 8),
        block(10, 0.8, step + 1),
        const SizedBox(height: 5),
        block(8, 0.5, step + 2),
      ],
    );

    return Column(
      children: [
        for (var i = 0; i < widget.tiles; i += 2) ...[
          if (i > 0) const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: tile(i)),
              const SizedBox(width: 12),
              Expanded(child: tile(i + 1)),
            ],
          ),
        ],
      ],
    );
  }
}

/// Fades and lifts its child into place, a beat after the one before.
///
/// The delay is what makes an answer read as being delivered rather
/// than simply appearing. Capped, because the tenth group arriving two
/// seconds late is not drama, it is a slow app.
class SearchReveal extends StatefulWidget {
  const SearchReveal({required this.step, required this.child, super.key});

  final int step;
  final Widget child;

  @override
  State<SearchReveal> createState() => _SearchRevealState();
}

class _SearchRevealState extends State<SearchReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _in = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
  );

  @override
  void initState() {
    super.initState();

    final delay = Duration(milliseconds: (widget.step * 70).clamp(0, 500));

    Future<void>.delayed(delay, () {
      if (mounted) {
        _in.forward();
      }
    });
  }

  @override
  void dispose() {
    _in.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final eased = CurvedAnimation(parent: _in, curve: Curves.easeOutCubic);

    return AnimatedBuilder(
      animation: eased,
      builder: (_, child) => Opacity(
        opacity: eased.value,
        child: Transform.translate(
          offset: Offset(0, 10 * (1 - eased.value)),
          child: child,
        ),
      ),
      child: widget.child,
    );
  }
}

/// What the search found, and why.
///
/// ── WHY THE GROUPS ARE NOT MERGED INTO ONE LIST ────────────────────
///
/// Because a vehicle, a person and an event are not comparable, and
/// nothing the server returns says which of them matters more. A
/// single ranked list would have to invent that ordering, and
/// inventing it badly is worse than not having it: a search for "GT3"
/// that puts one username above nine cars looks broken.
class AskResultsScreen extends StatefulWidget {
  const AskResultsScreen({required this.question, super.key});

  final String question;

  @override
  State<AskResultsScreen> createState() => _AskResultsScreenState();
}

class _AskResultsScreenState extends State<AskResultsScreen> {
  final List<SearchTurn> _turns = [];
  final TextEditingController _followUp = TextEditingController();
  final ScrollController _scroll = ScrollController();
  final FocusNode _focus = FocusNode();

  bool get _busy =>
      _turns.isNotEmpty &&
      (_turns.last.stage == SearchStage.reading ||
          _turns.last.stage == SearchStage.searching);

  @override
  void initState() {
    super.initState();
    _ask(widget.question);
  }

  @override
  void dispose() {
    _followUp.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Ask, and keep the turn up to date as the two calls land.
  ///
  /// ── BOTH REQUESTS GO AT ONCE ─────────────────────────────────────
  ///
  /// Not one after the other. The parse exists to fill the waiting
  /// time, so running it first and the search afterwards would ADD its
  /// latency to every question to pay for a nicer wait - which is the
  /// wrong trade in both directions. Fired together, it costs nothing
  /// in wall-clock and simply arrives first.
  Future<void> _ask(String question, {int? replace}) async {
    final text = question.trim();

    if (text.isEmpty || _busy) {
      return;
    }

    // Where this turn goes, and therefore which turn it follows. A
    // retry re-runs in place: appending the same question again would
    // make the thread a record of the network rather than of the
    // conversation.
    final index = replace != null && replace < _turns.length
        ? replace
        : _turns.length;

    // What the question BEFORE this one was about, so "what about in
    // scotland?" carries on rather than starting from nothing.
    final context = index == 0
        ? const <String>[]
        : _turns[index - 1].contextKinds;

    setState(() {
      final fresh = SearchTurn(question: text);

      if (index < _turns.length) {
        _turns[index] = fresh;
      } else {
        _turns.add(fresh);
      }
    });

    _toBottom();

    void update(SearchTurn Function(SearchTurn) change) {
      if (!mounted || index >= _turns.length) {
        return;
      }

      setState(() => _turns[index] = change(_turns[index]));
    }

    final answer = SearchAPI.ask(text, context: context);

    unawaited(
      SearchAPI.parse(text, context: context).then((reading) {
        // Only if the answer is not already in: a parse that arrives
        // second would otherwise replace a finished turn with a
        // loading one.
        if (reading == null || _turns.length <= index) {
          return;
        }

        update(
          (turn) => turn.stage == SearchStage.reading
              ? turn.copyWith(stage: SearchStage.searching, reading: reading)
              : turn,
        );

        _toBottom();
      }),
    );

    final outcome = await answer;

    update(
      (turn) => turn.copyWith(
        stage: outcome.ok ? SearchStage.done : SearchStage.failed,
        outcome: outcome,
      ),
    );

    // ── AND THEN IT STAYS WHERE IT IS ───────────────────────────────
    //
    // Deliberately no scroll here. The question and the first results
    // are already in view from the scroll above, and the answer grows
    // downward from there - so leaving the offset alone is what puts
    // somebody at the TOP of what they asked for.
    //
    // Scrolling to the bottom instead landed on the last tile of the
    // last group, which with twenty-four results per kind is a long
    // way past the answer. Worse, it is the one moment somebody is
    // definitely reading: a jump the instant the results appear takes
    // the screen away from them, and the only way back is to scroll
    // up through everything they were shown.
  }

  void _send() {
    final text = _followUp.text.trim();

    if (text.isEmpty || _busy) {
      return;
    }

    HapticFeedback.selectionClick();
    _followUp.clear();
    _ask(text);
  }

  /// Bring a question that was just asked into view.
  ///
  /// Only while a turn is still loading - once the answer is in, the
  /// screen stays where the reader left it. See the note where the
  /// outcome lands.
  ///
  /// After a frame, because the thing being scrolled to does not exist
  /// until the list has been laid out with it in.
  void _toBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) {
        return;
      }

      // ── ONLY WHILE IT IS STILL LOADING ──────────────────────────
      //
      // Checked HERE rather than at the call sites, because what
      // matters is the stage when the scroll actually runs, not when
      // it was asked for. Both callers ask while the turn is loading
      // and both are right to - but the parse and the answer can come
      // back in either order, and when the parse lands second the
      // scroll it queued arrives on a finished turn and jumps the
      // reader to the bottom of the results.
      //
      // That is the exact jump this is meant to prevent, and removing
      // the call after the answer was not enough to stop it.
      if (!_busy) {
        return;
      }

      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      );
    });
  }

  /// Open whatever was tapped.
  ///
  /// The named routes and their argument shapes live in
  /// searchRouteFor() so they can be tested against the real router;
  /// roads are pushed directly because their screen takes a model
  /// object rather than a map of arguments.
  void _open(String kind, SearchHit hit) {
    HapticFeedback.selectionClick();

    if (kind == 'roads') {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => RoadDetailScreen(road: DrivingRoad(id: hit.id)),
        ),
      );

      return;
    }

    final route = searchRouteFor(kind, hit.id, parentId: hit.parentId);

    if (route == null) {
      return;
    }

    Navigator.pushNamed(context, route.name, arguments: route.arguments);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    return Scaffold(
      backgroundColor: theme.backgroundColor,
      appBar: AppBar(
        backgroundColor: theme.backgroundColor,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back_rounded, color: theme.textColor),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: Text(
          'Ask DriveLife',
          style: TextStyle(
            fontSize: 15.5,
            fontWeight: FontWeight.w700,
            color: theme.textColor,
          ),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView.builder(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
                itemCount: _turns.length,
                itemBuilder: (_, i) => _turnView(theme, _turns[i], i),
              ),
            ),
            _composer(theme),
          ],
        ),
      ),
    );
  }

  Widget _turnView(ThemeProvider theme, SearchTurn turn, int index) => Padding(
    padding: EdgeInsets.only(top: index == 0 ? 0 : 26),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SearchQuestionBubble(question: turn.question),
        const SizedBox(height: 16),
        switch (turn.stage) {
          SearchStage.reading ||
          SearchStage.searching => SearchThinking(turn: turn),
          SearchStage.failed => SearchProblem(
            failure: turn.outcome?.failure ?? SearchFailure.offline,
            onRetry: () => _ask(turn.question, replace: index),
          ),
          SearchStage.done => _answer(theme, turn),
        },
      ],
    ),
  );

  Widget _answer(ThemeProvider theme, SearchTurn turn) {
    final outcome = turn.outcome;

    if (outcome == null) {
      return const SizedBox.shrink();
    }

    if (outcome.empty) {
      return SearchReveal(
        step: 0,
        child: SearchNothing(
          outcome: outcome,
          // The word in front of the question the person actually
          // asked, not of whatever the box happens to hold now.
          onTry: (word) => _ask('$word ${turn.question}'),
        ),
      );
    }

    var step = 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SearchReveal(
          step: step++,
          child: SearchExplainer(outcome: outcome),
        ),

        for (final group in outcome.groups) ...[
          const SizedBox(height: 20),
          SearchReveal(
            step: step++,
            child: SearchGroupHeading(group: group),
          ),
          const SizedBox(height: 10),
          // Revealed as one block per group rather than per tile: a
          // grid whose halves arrive separately reads as a layout
          // settling, not as an answer landing.
          SearchReveal(
            step: step++,
            child: Column(children: _results(group)),
          ),
        ],
      ],
    );
  }

  /// One group's results, laid out the way that kind deserves.
  List<Widget> _results(SearchGroup group) {
    if (!searchKindIsVisual(group.kind)) {
      return [
        for (final hit in group.items)
          SearchPersonRow(hit: hit, onTap: () => _open(group.kind, hit)),
      ];
    }

    // ── A HAND-BUILT GRID, NOT A GridView ───────────────────────────
    //
    // This list already scrolls, so a GridView here needs shrinkWrap
    // and a fixed childAspectRatio - and a fixed ratio is exactly what
    // a tile with one or two lines of title cannot promise. Rows of
    // two size themselves to their tallest tile instead, which is why
    // a long title wraps rather than overflowing.
    final rows = <Widget>[];

    for (var i = 0; i < group.items.length; i += 2) {
      final left = group.items[i];
      final right = i + 1 < group.items.length ? group.items[i + 1] : null;

      rows.add(
        Padding(
          padding: EdgeInsets.only(top: i == 0 ? 0 : 16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: SearchResultTile(
                  kind: group.kind,
                  hit: left,
                  onTap: () => _open(group.kind, left),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                // An odd number of results leaves a hole rather than
                // stretching the last tile to twice the width of
                // every other one.
                child: right == null
                    ? const SizedBox.shrink()
                    : SearchResultTile(
                        kind: group.kind,
                        hit: right,
                        onTap: () => _open(group.kind, right),
                      ),
              ),
            ],
          ),
        ),
      );
    }

    return rows;
  }

  /// Where the next question is typed.
  ///
  /// The hint says "Ask another question", not "Ask a follow-up": a
  /// follow-up sounds like it has to be about the last answer, and the
  /// box takes anything. Carrying context forward is something the
  /// screen does quietly when it helps, not a rule people have to know.
  ///
  /// Disabled while a question is in flight rather than queued: two
  /// answers arriving in an order nobody chose is worse than waiting a
  /// moment, and the context a question inherits comes from the turn
  /// before it - which does not exist yet.
  Widget _composer(ThemeProvider theme) {
    final ready = !_busy;

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      decoration: BoxDecoration(
        color: theme.backgroundColor,
        border: Border(
          top: BorderSide(
            color: theme.isDarkMode
                ? Colors.white.withValues(alpha: 0.08)
                : const Color(0xFFE8E8E8),
          ),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: theme.isDarkMode
                    ? Colors.white.withValues(alpha: 0.06)
                    : const Color(0xFFF2F2F2),
                borderRadius: BorderRadius.circular(22),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: _followUp,
                focusNode: _focus,
                enabled: ready,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _send(),
                style: TextStyle(fontSize: 14.5, color: theme.textColor),
                decoration: InputDecoration(
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 12),
                  hintText: ready ? 'Ask another question' : 'Searching...',
                  hintStyle: TextStyle(
                    fontSize: 14.5,
                    color: theme.subtextColor,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 9),
          // Listens to the field so the button is live only when there
          // is something to send - a send button that does nothing is
          // a button that teaches people not to trust buttons.
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _followUp,
            builder: (_, value, _) {
              final can = ready && value.text.trim().isNotEmpty;

              return Material(
                color: can ? _gold : theme.subtextColor.withValues(alpha: 0.22),
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: can ? _send : null,
                  child: const SizedBox(
                    width: 42,
                    height: 42,
                    child: Icon(
                      Icons.arrow_upward_rounded,
                      size: 20,
                      color: Colors.white,
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

/// Found nothing.
///
/// ── IT HAS TO SURVIVE BEING NESTED ─────────────────────────────────
///
/// This used to be a whole page, so it was a ListView. Now it is one
/// answer inside a thread that is itself a ListView - and a scrollable
/// inside a scrollable on the same axis has no bounded height, which
/// is a crash rather than a layout quirk. A Column cannot make that
/// mistake.
///
/// The most useful thing here is not sympathy, it is the words it
/// searched for. The usual cause is that the distinctive word was not
/// the one the person thought mattered, and seeing "gt3" after typing
/// "photos of GT3s" explains the result immediately.
class SearchNothing extends StatelessWidget {
  const SearchNothing({required this.outcome, this.onTry, super.key});

  final SearchOutcome outcome;

  /// Ask again, scoped to one kind. Null hides the pills entirely.
  ///
  /// Takes the server's own routing word rather than the kind id -
  /// "people", not "users" - because that is what re-asking actually
  /// does: it puts the word in front of the question and lets the
  /// same deterministic table that reads every other question read
  /// this one. No new parameter, no second code path, and nothing to
  /// deploy.
  final void Function(String kindWord)? onTry;

  /// What to offer, and the word that routes to it.
  ///
  /// Only kinds that were NOT already searched. A question that
  /// looked everywhere and found nothing cannot be helped by looking
  /// in one of the places it already looked, and offering it anyway
  /// is the kind of suggestion that teaches people to ignore
  /// suggestions.
  static const Map<String, (String, String)> _kinds = {
    'users': ('People', 'people'),
    'vehicles': ('Cars', 'cars'),
    'events': ('Events', 'events'),
    'venues': ('Venues', 'venues'),
    'roads': ('Roads', 'roads'),
  };

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);
    final intent = outcome.intent;
    final words = intent?.keywords ?? const <String>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(
              Icons.search_off_rounded,
              size: 19,
              color: theme.subtextColor.withValues(alpha: 0.75),
            ),
            const SizedBox(width: 8),
            Text(
              'Nothing found',
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w800,
                color: theme.textColor,
              ),
            ),
          ],
        ),

        if (words.isNotEmpty) ...[
          const SizedBox(height: 12),
          SearchedFor(intent: intent!),
          const SizedBox(height: 12),
          Text(
            words.length > 1
                // Several words, all required: the likeliest fix is
                // asking for less.
                ? 'Nothing matches all of those at once. Try just one of '
                      'them, or a make and model.'
                : 'Nothing matches that. Try a make and model, a '
                      'registration, or a username.',
            style: TextStyle(
              fontSize: 13.5,
              height: 1.5,
              fontWeight: FontWeight.w500,
              color: theme.subtextColor,
            ),
          ),
        ] else ...[
          const SizedBox(height: 10),
          Text(
            'Those were all common words, so there was nothing specific '
            'to look for. Try a make, a model or a place name.',
            style: TextStyle(
              fontSize: 13.5,
              height: 1.5,
              fontWeight: FontWeight.w500,
              color: theme.subtextColor,
            ),
          ),
        ],

        if (intent != null && intent.hasDates) ...[
          const SizedBox(height: 12),
          SearchNote(
            icon: Icons.event_rounded,
            text:
                'Dates searched: '
                '${searchDateRange(intent.from!, intent.to!)}',
          ),
        ],

        ..._elsewhere(theme),
      ],
    );
  }

  /// "Were you after a person?" - quietly.
  ///
  /// The routing is a guess when the question names no kind, and a
  /// wrong guess is indistinguishable from nothing existing: one word
  /// routed to Events finds nothing, the same word routed to People
  /// finds them. This is the only affordance that tells those two
  /// apart, so it exists - but it is an aside, not an answer, and it
  /// is drawn as one.
  List<Widget> _elsewhere(ThemeProvider theme) {
    final handler = onTry;

    if (handler == null) {
      return const [];
    }

    final searched = outcome.intent?.kinds.toSet() ?? const <String>{};
    final rest = _kinds.entries
        .where((entry) => !searched.contains(entry.key))
        .toList();

    // Everything was already looked at, so there is nowhere to point.
    if (rest.isEmpty) {
      return const [];
    }

    return [
      const SizedBox(height: 16),
      Text(
        'Were you looking for',
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: theme.subtextColor.withValues(alpha: 0.8),
        ),
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 7,
        runSpacing: 7,
        children: [
          for (final entry in rest)
            _Pill(
              label: entry.value.$1,
              onTap: () => handler(entry.value.$2),
              theme: theme,
            ),
        ],
      ),
    ];
  }
}

/// One quiet suggestion.
///
/// Outlined rather than filled, and in the subtext colour: it sits
/// under an answer that found nothing, where anything with weight
/// would read as a result.
class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.onTap, required this.theme});

  final String label;
  final VoidCallback onTap;
  final ThemeProvider theme;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: theme.subtextColor.withValues(alpha: 0.28),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: theme.textColor.withValues(alpha: 0.85),
            ),
          ),
        ),
      ),
    );
  }
}

/// Could not answer at all.
///
/// Left-aligned and compact rather than centred on the page: it is one
/// turn in a conversation now, not the whole screen, and a block of
/// centred text in the middle of a thread reads as the app having
/// given up on everything rather than on this one question.
class SearchProblem extends StatelessWidget {
  const SearchProblem({
    required this.failure,
    required this.onRetry,
    super.key,
  });

  final SearchFailure failure;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    final (String title, String line) = switch (failure) {
      SearchFailure.offline => (
        'No connection',
        'Search needs the internet. Check your signal and try again.',
      ),
      SearchFailure.unavailable => (
        'Search is unavailable',
        'We could not reach search just now. Please try again shortly.',
      ),
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(
              Icons.cloud_off_rounded,
              size: 19,
              color: theme.subtextColor.withValues(alpha: 0.75),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                  color: theme.textColor,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          line,
          style: TextStyle(
            fontSize: 13.5,
            height: 1.45,
            fontWeight: FontWeight.w500,
            color: theme.subtextColor,
          ),
        ),
        const SizedBox(height: 6),
        TextButton(
          onPressed: onRetry,
          style: TextButton.styleFrom(
            padding: EdgeInsets.zero,
            minimumSize: const Size(0, 36),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: const Text(
            'Try again',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: _gold,
            ),
          ),
        ),
      ],
    );
  }
}
