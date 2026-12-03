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
  'vehicles' => (
    name: AppRoutes.vehicleDetail,
    arguments: {'garageId': '$id'},
  ),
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

        // Only worth saying when something was actually left out.
        // "Nothing ignored" is not news.
        if (intent != null && intent.droppedAnything(outcome.query)) ...[
          const SizedBox(height: 9),
          const SearchNote(
            icon: Icons.filter_alt_off_rounded,
            text: 'Common words were ignored so the useful ones could match.',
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
            Icon(searchKindIcon(group.kind), size: 15, color: _gold),
            const SizedBox(width: 7),
            Text(
              group.label.toUpperCase(),
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.9,
                color: theme.textColor,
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
  SearchOutcome? _outcome;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _search();
  }

  Future<void> _search() async {
    setState(() => _loading = true);

    final outcome = await SearchAPI.ask(widget.question);

    if (!mounted) {
      return;
    }

    setState(() {
      _outcome = outcome;
      _loading = false;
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
          widget.question,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 15.5,
            fontWeight: FontWeight.w700,
            color: theme.textColor,
          ),
        ),
      ),
      body: _body(theme),
    );
  }

  Widget _body(ThemeProvider theme) {
    if (_loading) {
      return const Center(
        child: SizedBox(
          width: 26,
          height: 26,
          child: CircularProgressIndicator(strokeWidth: 2.4, color: _gold),
        ),
      );
    }

    final outcome = _outcome;

    if (outcome == null || !outcome.ok) {
      return _problem(theme, outcome?.failure ?? SearchFailure.offline);
    }

    if (outcome.empty) {
      return _nothing(theme, outcome);
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 40),
      children: [
        SearchExplainer(outcome: outcome),
        const SizedBox(height: 22),

        for (final group in outcome.groups) ...[
          SearchGroupHeading(group: group),
          const SizedBox(height: 10),
          ..._results(group),
          const SizedBox(height: 26),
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

  /// Found nothing.
  ///
  /// The most useful thing here is not sympathy, it is the words it
  /// searched for. The usual cause is that the distinctive word was
  /// not the one the person thought mattered, and seeing "gt3" after
  /// typing "photos of GT3s" explains the result immediately.
  Widget _nothing(ThemeProvider theme, SearchOutcome outcome) {
    final intent = outcome.intent;
    final words = intent?.keywords ?? const <String>[];

    return ListView(
      padding: const EdgeInsets.fromLTRB(28, 40, 28, 40),
      children: [
        Icon(
          Icons.search_off_rounded,
          size: 34,
          color: theme.subtextColor.withValues(alpha: 0.7),
        ),
        const SizedBox(height: 16),
        Text(
          'Nothing found',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w800,
            color: theme.textColor,
          ),
        ),

        if (words.isNotEmpty) ...[
          const SizedBox(height: 14),
          SearchedFor(intent: intent!),
          const SizedBox(height: 16),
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
          const SizedBox(height: 12),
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
          const SizedBox(height: 14),
          SearchNote(
            icon: Icons.event_rounded,
            text: 'Dates searched: '
                '${searchDateRange(intent.from!, intent.to!)}',
          ),
        ],

        const SizedBox(height: 26),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: () => Navigator.of(context).maybePop(),
            style: TextButton.styleFrom(padding: EdgeInsets.zero),
            child: const Text(
              'Ask something else',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: _gold,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _problem(ThemeProvider theme, SearchFailure failure) {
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

    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(36, 0, 36, 60),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.cloud_off_rounded,
              size: 34,
              color: theme.subtextColor.withValues(alpha: 0.7),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: theme.textColor,
              ),
            ),
            const SizedBox(height: 7),
            Text(
              line,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.45,
                fontWeight: FontWeight.w500,
                color: theme.subtextColor,
              ),
            ),
            const SizedBox(height: 20),
            TextButton(
              onPressed: _search,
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
        ),
      ),
    );
  }
}
