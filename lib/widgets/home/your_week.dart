import 'package:drivelife/screens/create-post/create_post_screen.dart';
import 'package:drivelife/api/places_api.dart';
import 'package:drivelife/main.dart' show BottomNavProvider;
import 'package:drivelife/models/venue_model.dart';
import 'package:drivelife/screens/clubs/open_club_creator.dart';
import 'package:drivelife/api/guess_api.dart';
import 'package:drivelife/api/recap_config_api.dart';
import 'package:drivelife/widgets/home/app_update_tile.dart';
import 'package:drivelife/widgets/home/watch_strip.dart';
import 'package:drivelife/api/trivia_api.dart';
import 'package:drivelife/api/car_vote_api.dart';
import 'package:drivelife/api/posts_api.dart';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:drivelife/models/user_model.dart' show LastLocation;
import 'package:drivelife/api/events_api.dart';
import 'package:drivelife/api/garage_api.dart';
import 'package:drivelife/api/garage_reminders_service.dart';
import 'package:drivelife/screens/garage/add_vehicle_screen.dart';
import 'package:drivelife/providers/points_provider.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:drivelife/routes.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// The "Your week" tab.
///
/// Three things and nothing else, which is the point of it — this is a
/// standing summary, not a feed. Posts live in Latest and Following.
///
///   1. Your current vehicle, the most-liked one
///   2. Its next reminder, if there is one
///   3. The next five events near you
///
/// Built as a sliver because the whole of PostsScreen is one
/// CustomScrollView: the header, the selector and whichever tab is on
/// show are all slivers in the same scroll, which is what stopped the
/// chrome from being rebuilt every time somebody changed tab.
class YourWeekPanel extends StatefulWidget {
  /// The signed-in person, for their garage.
  final int userId;

  /// Takes the user to the Events section of Home.
  final VoidCallback? onSeeAllEvents;

  /// Where the user is, from their profile's last_location.
  ///
  /// Used to work out how far each event is, since the events endpoint
  /// returns coordinates but no distance. Null when the profile has
  /// never recorded a position — the events still list, without the
  /// mileage and in the server's own order.
  final LastLocation? from;

  const YourWeekPanel({
    super.key,
    required this.userId,
    this.onSeeAllEvents,
    this.from,
  });

  @override
  State<YourWeekPanel> createState() => YourWeekPanelState();
}

/// One spotted car, as the Recent spots list needs it.
///
/// `rarity` is the LEGENDARY / EPIC badge in the design. Spots are to
/// get a status we set, and nothing carries one yet — see
/// docs/spots-backend-notes.md — so it is null today and the badge is
/// simply not drawn.
class RecentSpot {
  final String postId;
  final String vehicle;
  final String spotterName;
  final String? image;
  final String? rarity;

  const RecentSpot({
    required this.postId,
    required this.vehicle,
    required this.spotterName,
    this.image,
    this.rarity,
  });
}

/// One car on the Your garage row: the vehicle row the garage API
/// sent, and the next thing due on it.
///
/// The reminder travels with the vehicle rather than beside it in a
/// second list, because the card shows them together and a list whose
/// indices have to line up with another list is a bug waiting for
/// somebody to sort one of them.
class GarageCar {
  final Map<String, dynamic> vehicle;

  /// The soonest outstanding reminder, or null. Always null on a dream
  /// car, which has nothing to remind anybody about.
  final Map<String, dynamic>? reminder;

  /// A car they want, not one they have.
  final bool isDream;

  const GarageCar({
    required this.vehicle,
    required this.reminder,
    required this.isDream,
  });
}

class YourWeekPanelState extends State<YourWeekPanel> {
  /// The dark card on a light page.
  ///
  /// ── AND A LIGHTER ONE ON A DARK PAGE ────────────────────────────
  ///
  /// #111113 is a deliberate near-black that stands out against a
  /// white feed. On a #121212 page it is the SAME colour as the page,
  /// so the card vanished - no edge, no shape, just text floating on
  /// nothing.
  ///
  /// A card has to be lighter than what it sits on, whichever way
  /// round the theme is. #232326 keeps the same cool, almost-neutral
  /// cast as the original rather than reading as a grey patch.
  static const Color _cardBlackLight = Color(0xFF111113);
  static const Color _cardBlackDark = Color(0xFF232326);

  static Color _card(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? _cardBlackDark
      : _cardBlackLight;
  static const Color _cardInner = Color(0xFF232326);

  /// The loading-block and image-placeholder grey.
  ///
  /// #EDEDED reads as a gap in the light feed and as a flashbulb on a
  /// #121212 page - and a placeholder is the FIRST thing drawn, so that
  /// flash is what dark mode opens with. The same two values the theme
  /// defines for skeletons; a static helper because the methods that
  /// draw placeholders take no provider.
  static Color _skel(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? const Color(0xFF2A2A2A)
      : const Color(0xFFEDEDED);

  /// Every car in the garage, owned ones first, each with its own next
  /// reminder already looked up.
  ///
  /// The whole list rather than the single most-liked one it used to
  /// be: the section is a slider now, and a slider needs something to
  /// slide.
  List<GarageCar> _cars = const [];
  List<Map<String, dynamic>> _events = const [];

  /// Today's puzzle, or null when none is scheduled.
  GuessGame? _guess;
  TriviaGame? _trivia;

  /// The car vote, when one is running.
  ///
  /// Null most of the year, and the banner draws nothing then. Not
  /// part of the Future.wait below on purpose: a season is live for
  /// about three weeks a year, and making every home open wait on a
  /// round trip that usually answers "no season" would make the page
  /// slower in order to show nothing.
  VoteToday? _vote;

  /// Whether there is a recap to offer, and what to call it.
  ///
  /// Hidden until the server says otherwise. A tile that appears
  /// because a request failed is a tile nobody chose to show.
  RecapConfig _recap = RecapConfig.hidden;

  /// Recently spotted cars. Empty hides the section — the tile that
  /// invites somebody to log one stays either way, because an empty
  /// list is exactly when the invitation matters most.
  List<RecentSpot> _spots = const [];

  /// Venues, nearest first. Empty hides the section.
  List<Venue> _venues = const [];

  bool _loading = true;

  /// How many times this panel has loaded. Handed to WatchStrip as its
  /// refresh token, so a pull-to-refresh reloads the videos with
  /// everything else without this having to hold a key on its State.
  int _loads = 0;

  /// Whether WatchStrip has anything to show. It reports this itself,
  /// because the spacing before it lives out here - see the call site.
  bool _watchReady = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(YourWeekPanel oldWidget) {
    super.didUpdateWidget(oldWidget);

    // Whose garage this is can change AFTER the first build.
    //
    // The shell builds this panel before the profile has finished
    // loading, so the first build gets whoever was signed in last —
    // which, right after a profile switch, is the previous account.
    // UserProvider lands a moment later and rebuilds us with the right
    // id, but a State keeps its data across a rebuild, so without this
    // the cards went on showing the other account's car until somebody
    // pulled to refresh. Which is exactly what they had to do.
    if (oldWidget.userId != widget.userId) {
      _load();
      return;
    }

    // Where they are also arrives AFTER the first build, on a brand
    // new account.
    //
    // A profile that has never recorded a position comes back with
    // last_location absent, so [from] is null, so the first _load()
    // skips the distance sort entirely and the five events are
    // whichever the country had next. That is the "these are not near
    // me" a new member sees on their first homepage.
    //
    // UserProvider._setupLocation asks for the permission, gets a fix
    // and rebuilds us with a real position a moment later - but a
    // State keeps its data across a rebuild, so without this the panel
    // held the unsorted list until somebody pulled to refresh.
    //
    // A reload rather than a re-sort of what is already here: the
    // venues in this panel are ranked on a distance the SERVER worked
    // out, from the position it had stored when the request went,
    // which was no position at all.
    if (LastLocation.moved(oldWidget.from, widget.from)) _load();
  }

  /// Reload everything. Called by the screen's pull-to-refresh.
  Future<void> refresh() => _load();

  /// Just the game. Cheaper than _load for the one thing that
  /// changes when somebody comes back from playing it.
  /// Today's trivia, for the tile beside the guess card.
  ///
  /// Its own request rather than part of the big Future.wait below,
  /// for the same reason the guess game has one: coming back from
  /// having played changes what the tile says, and reloading the
  /// whole panel to find that out would refetch the garage and the
  /// events as well.
  Future<void> _loadTrivia() async {
    final game = await TriviaAPI.today();

    if (!mounted) return;

    setState(() => _trivia = game);
  }

  Future<void> _loadGuess() async {
    final game = await GuessAPI.today();
    if (!mounted) return;

    setState(() => _guess = game);
  }

  /// The car vote, fetched after the panel has drawn rather than
  /// before it.
  Future<void> _loadVote() async {
    final next = await CarVoteAPI.today();

    if (!mounted) return;

    setState(() => _vote = next.hasSeason ? next : null);
  }

  /// Sections held back for now.
  ///
  /// Hidden rather than removed: each is finished, wired and working,
  /// and the open question is what the home page should LEAD with, not
  /// whether these should exist. Flipping one back to true restores both
  /// its section and the fetch behind it.
  static const bool _showSpots = false;
  static const bool _showVenues = false;

  /// The "Run a club?" invitation at the foot of the page.
  static const bool _showRunAClub = false;

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _loads++;
      });
    }

    // Together rather than one after another. The garage and the events
    // have nothing to do with each other, and run in series this panel
    // waits for the sum of two round trips before it draws anything.
    final results = await Future.wait([
      _loadVehicleAndReminder(),
      _loadEvents(),
      GuessAPI.today(),
      RecapConfigAPI.get(),
      // Beside the guess game, not after it. Hanging this off
      // _loadGuess was the bug: that one only runs on the way BACK
      // from the guess screen, so on a cold open the trivia tile had
      // nothing to draw and hid itself.
      TriviaAPI.today(),
      // Skipped while their sections are hidden. These were two of the
      // five round trips this panel waits on before it draws anything,
      // and fetching what nothing renders would make the page slower in
      // order to show less.
      //
      // Still occupying their slots, so the result indexes below do not
      // shift when a section comes back — an empty future is cheaper to
      // read than an index that means something different depending on
      // a flag.
      _showVenues ? _loadVenues() : Future.value(const <Venue>[]),
      _showSpots ? _loadSpots() : Future.value(const <RecentSpot>[]),
    ]);

    if (!mounted) return;

    setState(() {
      _cars = results[0] as List<GarageCar>;
      _events = results[1] as List<Map<String, dynamic>>;
      _guess = results[2] as GuessGame?;
      _recap = results[3] as RecapConfig;
      _trivia = results[4] as TriviaGame?;
      _venues = results[5] as List<Venue>;
      _spots = results[6] as List<RecentSpot>;
      _loading = false;
    });

    // Deliberately not awaited. The panel is already on screen by
    // now, and the vote banner appears when it lands -- which is the
    // right trade for something that is absent most of the year.
    if (_voteTileOn) _loadVote();
  }

  /// Every car in the garage, each with its next reminder.
  ///
  /// One method because the reminder lookups need the vehicles' ids, so
  /// they cannot run in parallel with the garage call even though they
  /// can run in parallel with the events.
  Future<List<GarageCar>> _loadVehicleAndReminder() async {
    try {
      final garage = await GarageAPI.getUserGarage(widget.userId) ?? const [];

      final all = garage
          .whereType<Map>()
          .map((v) => Map<String, dynamic>.from(v))
          .toList();

      // Owned first, dreamed of second.
      //
      // A car somebody actually has is the one with reminders against
      // it and the one they came to look at. A dream car still belongs
      // in their garage, but it must never come before a real one, and
      // its card has to say which it is or the subtitle would be
      // promising to remind somebody about a car they do not own.
      //
      // Most liked within each shelf, so somebody with four cars leads
      // with the one the app has most to say about rather than
      // whichever the database happened to return first.
      final current = all.where(_isCurrent).toList()
        ..sort((a, b) => _likes(b).compareTo(_likes(a)));
      final dreams = all.where(_isDreamCar).toList()
        ..sort((a, b) => _likes(b).compareTo(_likes(a)));

      // Reminders for the owned ones only, and all at once.
      //
      // A dream car has nothing to remind anybody about, so asking
      // would be a wasted request. In parallel because they are
      // independent: a garage of four would otherwise be four round
      // trips end to end before the section could draw.
      //
      // shortcut: one request per owned vehicle, so a garage of ten is
      // ten requests on every home load. Fold the next reminder into
      // the garage payload if that starts to show.
      final reminders = await Future.wait(current.map(_nextReminder));

      return [
        for (var i = 0; i < current.length; i++)
          GarageCar(
            vehicle: current[i],
            reminder: reminders[i],
            isDream: false,
          ),
        for (final dream in dreams)
          GarageCar(vehicle: dream, reminder: null, isDream: true),
      ];
    } catch (e) {
      debugPrint('[YourWeek] garage failed: $e');
      return const [];
    }
  }

  /// A car they want, not one they have. primary_car == '2'.
  static bool _isDreamCar(Map<String, dynamic> vehicle) =>
      vehicle['primary_car']?.toString() == '2';

  /// Currently owned, and not a dream car.
  ///
  /// Mirrors _shelfFor in garage_list_screen.dart: primary_car == '2' is
  /// the dream-car flag and is checked first, because a dream car has no
  /// owned_until and would otherwise read as current.
  static bool _isCurrent(Map<String, dynamic> vehicle) {
    if (vehicle['primary_car']?.toString() == '2') return false;

    final until = vehicle['owned_until']?.toString().trim().toLowerCase();
    return until == null || until.isEmpty || until == 'present';
  }

  static int _likes(Map<String, dynamic> vehicle) {
    final raw = vehicle['likes'];
    return raw is int ? raw : int.tryParse('$raw') ?? 0;
  }

  /// The soonest reminder still in the future.
  ///
  /// Past ones are dropped rather than shown in red: this card is a
  /// glance at what is coming, and "upcoming reminder" followed by a
  /// date from last March is worse than showing nothing.
  Future<Map<String, dynamic>?> _nextReminder(
    Map<String, dynamic> vehicle,
  ) async {
    final id = vehicle['id']?.toString();
    if (id == null || id.isEmpty) return null;

    try {
      final reminders = await ReminderApiService.fetchReminders(id);
      final now = DateTime.now();

      final upcoming =
          reminders
              .where(ReminderApiService.isOutstanding)
              .map((r) => (reminder: r, due: _dueDate(r)))
              .where((r) => r.due != null && r.due!.isAfter(now))
              .toList()
            ..sort((a, b) => a.due!.compareTo(b.due!));

      return upcoming.isEmpty ? null : upcoming.first.reminder;
    } catch (e) {
      debugPrint('[YourWeek] reminders failed: $e');
      return null;
    }
  }

  static DateTime? _dueDate(Map<String, dynamic> reminder) {
    for (final key in ['due_date', 'date', 'reminder_date', 'next_due']) {
      final raw = reminder[key]?.toString();
      if (raw == null || raw.isEmpty) continue;

      final parsed = DateTime.tryParse(raw);
      if (parsed != null) return parsed;
    }
    return null;
  }

  /// The two things to do today, side by side.
  ///
  /// The game is only there when one is scheduled; logging a spot
  /// always is. So the row is a pair most days and a single full-width
  /// tile on the days it is not, rather than a gap where the game
  /// would have been.
  /// How much taller than wide each tile is.
  ///
  /// The design measures 138 x 150 (1.087); this is a touch taller
  /// again, which reads better with the smaller type inside.
  ///
  /// A ratio rather than a fixed height, because tile WIDTH depends on
  /// the screen — two earlier constants were wrong in opposite
  /// directions, 168 too tall on a small phone and 148 landscape on a
  /// large one.
  static const double _tileAspect = 1.18;

  /// The gap between the two tiles.
  static const double _tileGap = 12.0;

  /// The two things to do today, side by side.
  ///
  /// The height comes from the WIDTH the row is given rather than a
  /// constant, so the tiles keep the design's proportions from a small
  /// phone to a tablet instead of being right on exactly one device.
  Widget _playRow(ThemeProvider theme) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final paired = (constraints.maxWidth - _tileGap) / 2;
        final height = paired * _tileAspect;

        // ── TWO GAMES, NOT A GAME AND AN ERRAND ──────────────────
        //
        // This pair used to be Guess the car and Log a spot. Trivia
        // takes the second slot because the two are the same KIND of
        // thing - open it, do it, come back tomorrow - and a row of
        // two dailies reads as a place to go rather than as two
        // unrelated buttons.
        //
        // Logging a spot is still reachable from the camera and the
        // create menu, which is where somebody who has just seen
        // something goes anyway.
        final hasGuess = _guess != null;
        final hasTrivia = _trivia != null;

        // On a day with nothing scheduled the one that IS there takes
        // the full width - but keeps the PAIRED height, because
        // scaling it to a full-width tile would make a banner half the
        // screen tall.
        if (!hasGuess && !hasTrivia) {
          return SizedBox(height: height, child: _logSpotTile(theme));
        }

        if (!hasTrivia) {
          return SizedBox(height: height, child: _guessCard(theme));
        }

        if (!hasGuess) {
          return SizedBox(height: height, child: _triviaTile(theme));
        }

        return SizedBox(
          height: height,
          child: Row(
            children: [
              Expanded(child: _guessCard(theme)),
              const SizedBox(width: _tileGap),
              Expanded(child: _triviaTile(theme)),
            ],
          ),
        );
      },
    );
  }

  /// "Your 2026 Recap is ready."
  ///
  /// Deliberately the loudest thing in the section: gold on black with
  /// the year set large, because it is live for a few weeks a year and
  /// competes with a daily game that is there every day.
  /// Is there a car vote worth a row on the home page?
  ///
  /// Any live season, not only one with something outstanding. That is
  /// deliberate, and it is a reversal: the first version hid itself
  /// once both of the day's votes were cast, which also hid the only
  /// way into the bracket from the home screen. Somebody who has voted
  /// and wants to see where their car is would have had nowhere to tap.
  ///
  /// A season is live for about three weeks a year, so this is not a
  /// permanent fixture, and the subtitle changes with the state rather
  /// than saying the same thing every day.
  /// There is a season worth a line on the home screen.
  ///
  /// Not simply "a season exists". The server keeps serving the last
  /// finished one so the winner survives the night of the final, and
  /// a season runs about three weeks a year - so without the staleness
  /// check this tile would carry last year's result for the other
  /// forty-nine weeks, which is worse than no tile at all.
  /// Whether the home screen carries the vote tile at all.
  ///
  /// shortcut: off at the user's request while the vote format
  /// settles. Set it true to bring the tile back - nothing else was
  /// taken out.
  static const bool _voteTileOn = false;

  bool get _voteBannerWanted {
    if (!_voteTileOn) return false;

    final season = _vote?.season;

    return season != null && !season.isStale;
  }

  /// "Two cars are up" -- the car vote, when there is something to do.
  Widget _voteBanner(ThemeProvider theme) {
    const gold = Color(0xFFAE9159);

    final vote = _vote;
    final season = vote?.season;

    if (vote == null || season == null) return const SizedBox.shrink();

    final open = vote.open.length;
    final words = season.words;

    // "Car vote" or "Photo vote". The tile is the same tile either
    // way -- see VoteWords.
    final feature = '${words.oneUpper} vote';

    final String title;
    final String subtitle;

    if (open > 0) {
      title = open == 1 ? 'One vote today' : '$open votes today';
      subtitle = 'Head to head. Pick a winner before 8pm.';
    } else if (season.canEnter) {
      title = 'Enter your ${words.one}';
      subtitle =
          '${season.entries} in so far. '
          '${season.size} make the bracket.';
    } else if (season.winner != null) {
      title = 'Your ${words.one} of the year';
      subtitle = season.winner!.name;
    } else if (season.isTakingEntries) {
      title = feature;
      subtitle = season.myEntry == null
          ? 'Entries have closed. The bracket is drawn soon.'
          : 'You are in. The bracket is drawn soon.';
    } else if (vote.matchups.isEmpty) {
      // A rest day. There are two in an 18-day season and they are not
      // a gap -- a round cannot follow the one that feeds it by a
      // single day, because a day is a different stretch of real time
      // in different places.
      title = feature;
      subtitle = 'No vote today. Back tomorrow.';
    } else {
      title = feature;
      subtitle = 'Voted. The result is in at 8pm.';
    }

    return Material(
      color: _card(context),
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () async {
          await Navigator.pushNamed(context, AppRoutes.carVote);

          // Coming back from having voted changes what this says, so
          // it re-reads rather than leaving the old count up.
          if (mounted) await _loadVote();
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: gold.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  words.isPhotos
                      ? Icons.photo_camera_rounded
                      : Icons.account_tree_rounded,
                  color: gold,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DlHeading(
                      title,
                      fontSize: 20,
                      color: Colors.white,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Colors.white.withValues(alpha: 0.7),
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: gold, size: 26),
            ],
          ),
        ),
      ),
    );
  }

  Widget _recapBanner(ThemeProvider theme) {
    const gold = Color(0xFFAE9159);

    return Material(
      color: _card(context),
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.pushNamed(context, AppRoutes.recap),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: gold.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.auto_awesome_rounded,
                  color: gold,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Both lines come from the server, so the
                    // wording can change with the season without a
                    // release - "Your 2026 Recap" becomes "Your 2027
                    // Recap" in a text box.
                    DlHeading(
                      _recap.title,
                      fontSize: 20,
                      color: Colors.white,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _recap.subtitle,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Colors.white.withValues(alpha: 0.7),
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: gold, size: 26),
            ],
          ),
        ),
      ),
    );
  }

  /// An invitation to log a spot.
  ///
  /// A photograph behind it rather than the flat grey it used to be:
  /// the tile is asking for a picture of a car, and showing one says
  /// that faster than the words do.
  ///
  /// Everything on top is white over a scrim, because the artwork is
  /// fixed but not plain — text straight onto it would be legible in
  /// the dark corners and not in the sky.
  /// Daily trivia, shaped like the guess card beside it.
  ///
  /// ── WHY THERE IS NO PHOTOGRAPH ──────────────────────────────────
  ///
  /// The guess tile is a cropped picture of a car because the picture
  /// IS the puzzle. Trivia's puzzle is a sentence the app is not
  /// allowed to have yet - the server withholds the question until the
  /// ten seconds start, so there is nothing here to show and nothing
  /// that could stand in for it honestly.
  ///
  /// So it is built rather than photographed: the same black card, the
  /// same two pills, and the category once there is one to name. Never
  /// the question, even after it has been answered - this tile sits on
  /// the home screen where somebody else can read it over a shoulder.
  Widget _triviaTile(ThemeProvider theme) {
    final game = _trivia;
    if (game == null) return const SizedBox.shrink();

    return Material(
      color: _card(context),
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () async {
          await Navigator.pushNamed(context, AppRoutes.trivia);
          // Coming back from a go changes what this tile says, so it
          // re-reads rather than showing the state it opened with.
          if (mounted) await _loadTrivia();
        },
        child: SizedBox.expand(
          child: Stack(
            fit: StackFit.expand,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [const Color(0xFF26201A), _card(context)],
                  ),
                ),
              ),

              // Oversized and clipped, sitting behind the text. A
              // question mark is the one mark that says "trivia"
              // without a word of explanation.
              Positioned(
                right: -18,
                bottom: -26,
                child: IgnorePointer(
                  child: Icon(
                    Icons.question_mark_rounded,
                    size: 150,
                    color: theme.primaryColor.withValues(alpha: 0.10),
                  ),
                ),
              ),

              Positioned(
                top: 12,
                left: 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: theme.primaryColor,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Text(
                    'DAILY',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.8,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),

              Positioned(
                top: 12,
                right: 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    _triviaStatus(game),
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),

              Positioned(
                left: 16,
                right: 16,
                bottom: 14,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const DlHeading(
                      'Daily trivia',
                      fontSize: 18,
                      color: Colors.white,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _triviaLine(game),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: Colors.white.withValues(alpha: 0.72),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// The pill: whether there is anything to do.
  static String _triviaStatus(TriviaGame game) {
    if (game.isClosed) {
      if (!game.answered) return 'Missed';

      return game.myCorrect == true ? 'Correct' : 'Wrong';
    }

    if (game.answered) return 'Answered';

    // Revealed and not answered, on an open game: they walked away
    // mid-question. The clock ran out without them.
    if (game.ranOut) return 'Out of time';

    if (!game.isOpen) {
      return game.opensLabel.isEmpty
          ? 'Not open yet'
          : 'Opens ${game.opensLabel}';
    }

    return '${game.seconds}s to play';
  }

  /// The line under the title. Never the question itself.
  static String _triviaLine(TriviaGame game) {
    final category = game.category.trim();

    if (category.isNotEmpty && (game.revealed || game.isClosed)) {
      return '#${game.number} · $category';
    }

    final played = game.playCount;

    if (played <= 0) return '#${game.number} · be the first';

    return '#${game.number} · $played played';
  }

  Widget _logSpotTile(ThemeProvider theme) {
    return Material(
      color: _card(context),
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () async {
          await Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => const CreatePostScreen(startAsSpot: true),
            ),
          );
          if (mounted) await _load();
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image.asset(
              'assets/spot1.jpg',
              fit: BoxFit.cover,
              // A missing or unreadable asset must not take the home
              // page down — the tile still works as a dark card.
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),

            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [Color(0xE6000000), Color(0x40000000)],
                ),
              ),
            ),

            // Bottom-left, exactly like the game card beside it. The
            // camera-in-a-circle that used to sit at the top is gone:
            // the design has no icon, the photograph already says what
            // the tile is about, and the two tiles only read as a pair
            // when they are built the same way.
            Positioned(
              left: 16,
              right: 16,
              bottom: 14,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const DlHeading(
                    'Log a spot',
                    fontSize: 18,
                    color: Colors.white,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Seen something rare?',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade300),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// One spotted car.
  Widget _spotRow(ThemeProvider theme, RecentSpot spot) {
    return InkWell(
      onTap: () => Navigator.pushNamed(
        context,
        AppRoutes.postDetail,
        arguments: {'postId': spot.postId},
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(9),
              child: Container(
                // 56x44, from the design. The old 74x56 made each row
                // tall enough that three spots filled the screen.
                width: 56,
                height: 44,
                color: theme.skeletonColor,
                child: (spot.image ?? '').isEmpty
                    ? Icon(
                        Icons.directions_car_outlined,
                        size: 22,
                        color: theme.subtextColor,
                      )
                    : CachedNetworkImage(
                        imageUrl: spot.image!,
                        fit: BoxFit.cover,
                        memCacheWidth: 900,
                        errorWidget: (_, _, _) => const SizedBox.shrink(),
                      ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    spot.vehicle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: theme.textColor,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    spot.spotterName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      color: theme.subtextColor,
                    ),
                  ),
                ],
              ),
            ),
            if (spot.rarity != null) ...[
              const SizedBox(width: 10),
              _rarityBadge(theme, spot.rarity!),
            ],
          ],
        ),
      ),
    );
  }

  /// LEGENDARY, EPIC, and whatever else the statuses turn out to be.
  ///
  /// Two styles only: the top status is black, everything else is
  /// gold. Written against the NAME rather than a list of known
  /// values, so a status nobody has told this widget about still draws
  /// as a badge instead of disappearing.
  Widget _rarityBadge(ThemeProvider theme, String rarity) {
    final top = rarity.toUpperCase() == 'LEGENDARY';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: top ? _card(context) : theme.primaryColor,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        rarity.toUpperCase(),
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.7,
          color: top ? theme.primaryColor : Colors.white,
        ),
      ),
    );
  }

  /// Venues near this person, as cards.
  ///
  /// This was six group pills. Cards rather than pills because a venue
  /// is somewhere you might actually go and a photo of it is most of
  /// what makes you want to — a group is a name and a number, which is
  /// all a pill can hold, and a venue is not.
  ///
  /// Horizontal rather than wrapped, for the same reason: a card wide
  /// enough to show a photo properly is most of the screen, and six of
  /// them stacked would be the whole page. The next card peeking past
  /// the edge is what says there are more.
  Widget _venuesNearYou(ThemeProvider theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: DlHeading(
                'Venues near you',
                fontSize: 22,
                color: theme.textColor,
              ),
            ),
            TextButton(
              // The Map destination, by name. A bare 2 here is exactly
              // what sent "Find Events" to the map once before — see
              // BottomNavProvider.
              onPressed: () => context.read<BottomNavProvider>().setIndex(
                BottomNavProvider.discover,
              ),
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                'All venues',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: theme.primaryColor,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),

        SizedBox(
          height: _venueCardHeight,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            // The panel already pads its sides, and a horizontal list
            // inside that padding cannot let a card run to the edge. The
            // padding is cancelled here and re-applied per card instead,
            // so the row scrolls edge to edge and the last card is not
            // stranded in a gutter.
            padding: EdgeInsets.zero,
            clipBehavior: Clip.none,
            itemCount: _venues.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, i) => _venueCard(theme, _venues[i]),
          ),
        ),
      ],
    );
  }

  /// Image, name, where it is and how far.
  ///
  /// Height is fixed because a horizontal ListView has no other way to
  /// size itself, so the parts have to add up: 112 of photo, 12 of
  /// padding, the two lines of text, and 12 again underneath.
  static const double _venueCardWidth = 216;
  static const double _venueCardHeight = 180;

  Widget _venueCard(ThemeProvider theme, Venue venue) {
    final place = venue.venueLocation.trim();
    final miles = venue.distance.round();

    // "Sherburn in Elmet · 12 mi", or just one of them when that is all
    // there is. Joined rather than concatenated so a missing place does
    // not leave a leading separator.
    final meta = [
      if (place.isNotEmpty) place,
      if (miles > 0) '$miles mi',
    ].join(' · ');

    return SizedBox(
      width: _venueCardWidth,
      child: Material(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => Navigator.pushNamed(
            context,
            AppRoutes.venueDetails,
            arguments: {'venueId': venue.id},
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: 112,
                width: double.infinity,
                child: venue.coverImage.isNotEmpty
                    ? CachedNetworkImage(
                        imageUrl: venue.coverImage,
                        fit: BoxFit.cover,
                        memCacheWidth: 900,
                        placeholder: (_, _) =>
                            Container(color: theme.skeletonColor),
                        errorWidget: (_, _, _) => _venuePlaceholder(),
                      )
                    : _venuePlaceholder(),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      venue.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.2,
                        color: theme.textColor,
                      ),
                    ),
                    if (meta.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        meta,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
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
      ),
    );
  }

  Widget _venuePlaceholder() {
    return Container(
      color: _skel(context),
      child: Icon(
        Icons.place_outlined,
        size: 26,
        color: Theme.of(context).hintColor,
      ),
    );
  }

  /// An invitation to start a club, at the foot of the page.
  ///
  /// Last on purpose. It is the one thing here addressed to a minority
  /// — most people are not going to run anything — so it sits below
  /// everything that is for everybody, where it reads as an offer
  /// rather than a demand for attention.
  ///
  /// Quiet by design too: a grey card, not a gold one. The sections
  /// above are about this person's own week, and an advertisement
  /// competing with them would be the loudest thing on a page it has
  /// the least claim to.
  Widget _runAClub(ThemeProvider theme) {
    return Material(
      color: theme.surfaceColor,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => openClubCreator(context),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: theme.cardColor,
                  borderRadius: BorderRadius.circular(14),
                ),
                alignment: Alignment.center,
                child: Icon(
                  Icons.verified_user_outlined,
                  size: 26,
                  color: theme.textColor,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Not a DlHeading. Headings here are uppercase, and
                    // "RUN A CLUB?" shouts a question nobody asked.
                    Text(
                      'Run a club?',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: theme.textColor,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Verified page, RSVP calendar, run routes and '
                      'members-only chat',
                      style: TextStyle(
                        fontSize: 14.5,
                        height: 1.35,
                        color: theme.subtextColor,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.chevron_right, size: 22, color: theme.subtextColor),
            ],
          ),
        ),
      ),
    );
  }

  /// The last few cars anybody spotted.
  ///
  /// THE SWAP POINT. Nothing reads spots back yet: create-post writes
  /// `spotted_vehicle` and no endpoint selects it, so there is no feed
  /// to ask. Returning empty is therefore not a placeholder, it is the
  /// truth — there are no spots to show — and the section correctly
  /// hides itself until a feed exists.
  ///
  /// See docs/spots-backend-notes.md for the endpoint this wants.
  Future<List<RecentSpot>> _loadSpots() async {
    try {
      final spots = await PostsAPI.recentSpots(limit: 3);

      return spots.map((spot) {
        final user = spot['user'];
        final name = user is Map ? (user['short_name'] ?? user['name']) : null;

        return RecentSpot(
          postId: '${spot['post_id']}',
          vehicle: (spot['spotted_vehicle'] ?? '').toString(),
          spotterName: (name ?? '').toString(),
          image: spot['image'] as String?,
          // Null for everything today — nothing stores a rarity yet, and
          // the badge simply is not drawn when it is absent.
          rarity: spot['rarity'] as String?,
        );
      }).toList();
    } catch (e) {
      debugPrint('[YourWeek] spots failed: $e');
      return const [];
    }
  }

  /// Groups near enough to turn up to.
  ///
  /// 'near-me' rather than the whole country, because this section is
  /// the one place on the page about a thing you would physically go
  /// to. The server applies the radius from the user's last location
  /// and orders by engagement, so these are the nearby groups with
  /// something actually happening in them.
  ///
  /// Six, because they are pills on a wrap: more than that is a
  /// paragraph of chips, and the last row ends up a ragged orphan.
  /// How many venues to look at before picking the nearest few.
  ///
  /// Same reasoning as [_eventSearchWindow]: the server does not order by
  /// distance, so the nearest one is not necessarily the first one back.
  static const int _venueSearchWindow = 40;

  /// How many end up on screen.
  static const int _venueCount = 6;

  /// The nearest venues in the user's country.
  ///
  /// Asked for NATIONALLY and then sorted here, rather than asked for
  /// within a radius. [_loadEvents] has the same note and it was learned
  /// the same way: a radius left everybody outside a city looking at an
  /// empty section, which says "there are no venues" when it means
  /// "none within 25 miles". Country-wide always has something in it,
  /// and sorting by distance keeps the section honest about being "near
  /// you".
  ///
  /// 'national' is a 2000-mile radius server-side rather than no radius
  /// at all — see dl_radius_for_location(). That covers the UK many
  /// times over and clips the United States, so a user in Las Vegas
  /// still cannot see the east coast. Fine for the nearest six, and the
  /// same cap this section would hit if it ever wanted the furthest.
  Future<List<Venue>> _loadVenues() async {
    try {
      final result = await VenueApiService.getTrendingVenues(
        page: 1,
        limit: _venueSearchWindow,
        location: 'national',
      );

      if (result == null || result['data'] == null) return const [];

      final venues = VenuesResponse.fromJson(result).data
          // A venue with no distance cannot be placed in a list whose
          // whole claim is proximity, and sorts to the front as 0.
          .where((venue) => venue.distance > 0)
          .toList();

      venues.sort((a, b) => a.distance.compareTo(b.distance));

      return venues.take(_venueCount).toList();
    } catch (e) {
      debugPrint('[YourWeek] venues failed: $e');
      return const [];
    }
  }

  /// How many upcoming events to look at before picking the five.
  ///
  /// The five nearest in the whole country cannot be asked for: the
  /// server orders by date and knows nothing about distance, so the
  /// nearest one might be the fortieth it returns. This is the window
  /// that gets searched — wide enough that the answer is almost always
  /// really the nearest five, small enough to stay one cheap request.
  static const int _eventSearchWindow = 60;

  /// The five nearest events in the user's country, in date order.
  ///
  /// Two different orderings, and they are not in conflict: distance
  /// decides WHICH five (there is no point offering somebody an event
  /// four hundred miles away), and the date decides what order they are
  /// read in, because a list of things to go to that jumps backwards
  /// and forwards through the calendar cannot be planned against.
  ///
  /// Country-wide rather than 'near-me': the radius was leaving people
  /// outside the big cities with an empty section, which says "nothing
  /// is happening" when it means "nothing is happening within 25 miles".
  Future<List<Map<String, dynamic>>> _loadEvents() async {
    try {
      final response = await EventsAPI.getEvents(
        page: 1,
        limit: _eventSearchWindow,
        dateFilter: 'upcoming',
      );

      final data = (response?['data'] as List<dynamic>?) ?? const [];

      final events = data
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();

      // Nearest first, for real now.
      //
      // The server returns no distance on an event, which is why this
      // used to be a sort that could never fire. It DOES return the
      // event's latitude and longitude though, and the user's own
      // position is on their profile — so the distance is something to
      // work out rather than something to wait to be told.
      final from = widget.from;

      if (from != null) {
        for (final event in events) {
          final miles = _milesFrom(from, event);
          if (miles != null) event['distance'] = miles;
        }

        events.sort((a, b) => _distance(a).compareTo(_distance(b)));
      }

      // Whichever five came out of that, read in date order. Without a
      // location to measure from there is no distance pass at all and
      // these are simply the next five, which is already what the
      // server sent.
      final nearest = events.take(5).toList()
        ..sort((a, b) {
          final left = _parseEventDate(a['start_date']);
          final right = _parseEventDate(b['start_date']);

          // An unparseable date sinks rather than scrambling the rest.
          if (left == null) return right == null ? 0 : 1;
          if (right == null) return -1;

          return left.compareTo(right);
        });

      return nearest;
    } catch (e) {
      debugPrint('[YourWeek] events failed: $e');
      return const [];
    }
  }

  /// How far an event is, in miles, or null if it has no coordinates.
  ///
  /// Haversine — great-circle distance on a sphere. Flat-earth
  /// Pythagoras on latitude and longitude is a common shortcut and it is
  /// wrong by a factor that grows with latitude, because a degree of
  /// longitude is only as wide as a degree of latitude at the equator.
  /// At UK latitudes it is about 0.6 as wide, so the shortcut overstates
  /// east-west distance by roughly 60%.
  static double? _milesFrom(LastLocation from, Map<String, dynamic> event) {
    final lat = _toDouble(event['latitude']);
    final lng = _toDouble(event['longitude']);

    if (lat == null || lng == null) return null;
    if (lat == 0 && lng == 0) return null; // Null Island, i.e. unset.

    const earthRadiusMiles = 3958.8;

    double radians(double deg) => deg * math.pi / 180;

    final dLat = radians(lat - from.latitude);
    final dLng = radians(lng - from.longitude);

    final a =
        math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(radians(from.latitude)) *
            math.cos(radians(lat)) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);

    return earthRadiusMiles * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }

  /// Test seams for the two pieces of arithmetic on this screen.
  ///
  /// A wrong haversine does not throw — it returns a plausible number
  /// and quietly puts the events in the wrong order, which is the kind
  /// of bug that only shows up when somebody drives to the wrong one.
  @visibleForTesting
  static double? debugMilesFrom(LastLocation from, Map<String, dynamic> e) =>
      _milesFrom(from, e);

  @visibleForTesting
  static String? debugDistanceLabel(Map<String, dynamic> e) =>
      _distanceLabel(e);

  /// The other piece of arithmetic: days to the next reminder.
  ///
  /// Off by one here is the same class of bug — it does not throw, it
  /// just tells somebody their MOT is a day further away than it is.
  @visibleForTesting
  static String debugCarSubtitle(GarageCar car) => _carSubtitle(car);

  static double? _toDouble(dynamic value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value);
    return null;
  }

  static double _distance(Map<String, dynamic> event) {
    final raw = event['distance'];
    if (raw is num) return raw.toDouble();
    return double.tryParse('$raw') ?? double.infinity;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    return SliverToBoxAdapter(
      child: Padding(
        // Generous at the bottom, for two reasons that compound.
        //
        // A plain gap at the foot now, because this panel is no longer
        // the end of anything.
        //
        // It used to carry 160 plus the safe area, for two reasons that
        // both belonged to Your week being a TAB of its own: the
        // floating bottom bar sat over its last card, and with the other
        // tabs offstage this panel WAS the entire scroll extent, so
        // short content left the page unscrollable and the floating
        // header with no gesture to respond to.
        //
        // It is the head of Latest now, with the feed below it. The feed
        // is the scroll extent and the feed's last post is what has to
        // clear the bar — posts_screen pads for that. Keeping 160 here
        // just put a hand's width of white between the Run a club tile
        // and the first post.
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // No greeting, and no country chip beside it. "Hey, Mark"
            // and a flag told somebody two things they already knew,
            // and spent the top of the page doing it - the garage is
            // the first thing now.

            // No search box here any more. It is the magnifier in the
            // For You pill row instead - see _searchButton in
            // posts_screen.dart. Two ways in to the same screen, one
            // of them a box the size of a card, made the home screen
            // read as though there were two different searches.

            // ── ABOVE THE LOADING GATE, DELIBERATELY ──────────────
            //
            // Outside the `if (_loading)` below, so it does not wait
            // on the garage and the events to arrive. It owns its own
            // request and draws nothing at all when there is nothing
            // to say, which is nearly always - see AppUpdateTile.
            //
            // First thing under the greeting when it does appear,
            // because an announcement that has to be scrolled to is
            // not an announcement.
            const AppUpdateTile(),

            if (_loading)
              _skeleton()
            else ...[
              _garageSection(theme),

              // Events first, Get involved after. Swapped back: what is
              // on soon is the more useful of the two to see at a glance,
              // and the daily game is still there a scroll later.
              const SizedBox(height: 28),
              _eventsSection(theme),

              // Straight after the events, and before the creators.
              // The heading makes the daily game read as something to
              // join in with rather than another card in the same list
              // as the events above it - which only works while it is
              // next to them.
              const SizedBox(height: 28),
              DlHeading('Get involved', fontSize: 22, color: theme.textColor),
              const SizedBox(height: 10),

              // Above the tiles, full width, and only in season. A
              // recap is a once-a-year thing and belongs at the top of
              // the section while it is live - squeezed in beside the
              // daily game it would read as another permanent feature.
              if (_recap.usable) ...[
                _recapBanner(theme),
                const SizedBox(height: 10),
              ],

              _playRow(theme),

              // Under the two daily games, not beside them: the vote
              // is a season rather than a daily, and a third tile in
              // that row would make all three smaller for something
              // that is only there a few weeks a year. Draws nothing
              // at all unless there is something to do.
              if (_voteBannerWanted) ...[
                const SizedBox(height: 10),
                _voteBanner(theme),
              ],

              // Creators and their latest videos, under the things
              // there are to join in with. It owns its own two
              // requests and draws nothing at all until they land, so
              // nothing above it waits - see the note on WatchStrip.
              //
              // The gap is inside the strip's own empty case rather
              // than here: 28 points of nothing is what a section
              // that hid itself used to leave behind.
              if (_watchReady) const SizedBox(height: 28),
              WatchStrip(
                theme: theme,
                onSeeAll: () => context.read<BottomNavProvider>().setIndex(
                  BottomNavProvider.watch,
                ),
                refreshToken: _loads,
                onReady: (ready) {
                  if (!mounted || ready == _watchReady) return;

                  setState(() => _watchReady = ready);
                },
              ),

              if (_showSpots && _spots.isNotEmpty) ...[
                const SizedBox(height: 26),
                DlHeading('Recent spots', fontSize: 22, color: theme.textColor),
                const SizedBox(height: 6),
                for (final spot in _spots) _spotRow(theme, spot),
              ],

              if (_showVenues && _venues.isNotEmpty) ...[
                const SizedBox(height: 28),
                _venuesNearYou(theme),
              ],

              if (_showRunAClub) ...[
                const SizedBox(height: 14),
                _runAClub(theme),
              ],
            ],
          ],
        ),
      ),
    );
  }

  // ── Your garage ────────────────────────────────────────────────────

  /// The heading, and then either the cars or the invitation to add
  /// one.
  ///
  /// The heading sits outside the card now, matching Upcoming events
  /// below it. It used to be a gold label INSIDE the card, which meant
  /// the one section on the page with something of the reader's own in
  /// it was also the one that did not announce itself the way the rest
  /// of the page does.
  Widget _garageSection(ThemeProvider theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Two loose Flexibles pushed apart, not Expanded and a button.
        //
        // Expanded beside a Flexible splits the row in half by flex
        // factor and keeps the halves whether or not the children fill
        // them — which parked Add vehicle at the midpoint with a gap
        // to its right. Loose means each takes only the width it
        // needs, spaceBetween puts the slack between them, and neither
        // can overflow because each is still capped at its share.
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              // 22, the same as every other section heading on this
              // page. It was 26 for a while, to mark the one section
              // about something of the reader's own, but a heading a
              // size larger than the one below it reads as a mistake
              // rather than as emphasis.
              child: DlHeading(
                'Your garage',
                fontSize: 22,
                color: theme.textColor,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            // Only once there is a garage. On an empty one the card
            // below is already one big Add button, and there is
            // nothing to manage yet.
            if (_cars.isNotEmpty)
              Flexible(
                child: TextButton(
                  // The Garage TAB, not a pushed copy of it. Adding is
                  // one of the things you go there to do, and the row
                  // below already offers it on an empty garage.
                  //
                  // Switching the bar rather than sliding a screen
                  // over it keeps one garage: a pushed copy left the
                  // bar highlighting Home with a back arrow over it,
                  // and backing out of it landed somewhere the tab
                  // would not have.
                  onPressed: () => context.read<BottomNavProvider>().setIndex(
                    BottomNavProvider.garage,
                  ),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    'Manage',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                      color: theme.primaryColor,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        _garageBody(theme),
      ],
    );
  }

  /// How tall a garage card is, the empty one included.
  ///
  /// Fixed, because a horizontal ListView has no other way to size
  /// itself — the same reason the venue row carries a number. The
  /// photograph takes whatever the strip underneath does not, so at a
  /// large text size the words win and the picture gives way.
  ///
  /// 240 and not the 196 it started at: at 196 the photograph was
  /// barely taller than the two lines of words under it, which made a
  /// card of somebody's car read as a list row with a picture on it.
  static const double _garageCardHeight = 240;

  Widget _garageBody(ThemeProvider theme) {
    if (_cars.isEmpty) {
      return SizedBox(height: _garageCardHeight, child: _emptyGarage(theme));
    }

    // One car gets the full width. There is nothing to slide to, and a
    // card stopping short of the edge would be promising a second one.
    if (_cars.length == 1) {
      return SizedBox(
        height: _garageCardHeight,
        child: _garageCard(theme, _cars.first),
      );
    }

    return SizedBox(
      height: _garageCardHeight,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        // The panel pads its own sides, and a horizontal list inside
        // that padding cannot let a card reach the edge. Cancelled
        // here so the row scrolls edge to edge — the same trick the
        // venues row uses.
        padding: EdgeInsets.zero,
        clipBehavior: Clip.none,
        itemCount: _cars.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, i) => SizedBox(
          // Short of the full width on purpose: the sliver of the next
          // card showing past the edge is what says the row scrolls.
          width: MediaQuery.of(context).size.width * 0.78,
          child: _garageCard(theme, _cars[i]),
        ),
      ),
    );
  }

  /// One car: its photograph, what it is, and what is due on it.
  Widget _garageCard(ThemeProvider theme, GarageCar car) {
    final garageId = car.vehicle['id']?.toString();

    return Material(
      color: _card(context),
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: garageId == null
            ? null
            : () => Navigator.pushNamed(
                context,
                AppRoutes.vehicleDetail,
                arguments: {'garageId': garageId},
              ),
        child: Column(
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _vehiclePhoto(car.vehicle),
                  Positioned(
                    top: 10,
                    right: 10,
                    // Says which shelf this came from. Without it the
                    // row would present a car somebody only wishes
                    // they owned exactly like the one on their drive.
                    child: _shelfBadge(car.isDream ? 'Dream' : 'Current'),
                  ),
                ],
              ),
            ),
            _garageStrip(
              theme,
              title: _vehicleName(car.vehicle),
              subtitle: _carSubtitle(car),
            ),
          ],
        ),
      ),
    );
  }

  /// What the card says under the name.
  ///
  /// Days rather than a date: "Next reminder due in 24 days" is the
  /// thing somebody acts on, and a date makes them do the subtraction
  /// themselves. Only owned cars have reminders at all.
  static String _carSubtitle(GarageCar car) {
    if (car.isDream) return 'Dream car';

    final due = car.reminder == null ? null : _dueDate(car.reminder!);
    if (due == null) return 'No reminders set';

    final now = DateTime.now();
    final days = DateTime(
      due.year,
      due.month,
      due.day,
    ).difference(DateTime(now.year, now.month, now.day)).inDays;

    // _nextReminder only keeps ones still ahead, so this does not have
    // to word the overdue case — but a reminder due later today lands
    // on 0, and "due in 0 days" is not something anybody says.
    if (days <= 0) return 'Next reminder due today';
    if (days == 1) return 'Next reminder due tomorrow';

    return 'Next reminder due in $days days';
  }

  /// "Current" or "Dream", over the photograph.
  Widget _shelfBadge(String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        // Dark rather than tinted: it sits on a photograph that could
        // be any colour, and a translucent black is the one fill that
        // keeps white type readable over all of them.
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: Colors.white,
        ),
      ),
    );
  }

  /// The strip along the bottom of a garage card: two lines and a
  /// chevron. Shared, so the empty card and a real one are the same
  /// shape and the section does not change height when the first car
  /// is added.
  Widget _garageStrip(
    ThemeProvider theme, {
    required String title,
    required String subtitle,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 10, 14),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // Body face, not the condensed heading one. A vehicle
                // name is DATA — "Ford Mustang Mach 1 Auto 5.0L
                // Petrol" — not a title the screen is announcing, and
                // condensed capitals cost it the mixed case that tells
                // the trim apart from the model.
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16.5,
                    height: 1.2,
                    fontWeight: FontWeight.w900,
                    letterSpacing: -0.1,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, color: theme.subtextColor),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Icon(Icons.chevron_right, size: 22, color: theme.primaryColor),
        ],
      ),
    );
  }

  /// The card when there is no vehicle at all.
  ///
  /// Not a hidden section. An empty garage is the state the app most
  /// wants to change, and a card that simply is not there says nothing
  /// about what the screen could do once it is filled.
  ///
  /// The points are on the card rather than in the body copy because
  /// "+500 points" is the reason that survives being skim-read.
  Widget _emptyGarage(ThemeProvider theme) {
    return Material(
      color: _card(context),
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: _addVehicle,
        child: Column(
          children: [
            Expanded(
              child: Stack(
                children: [
                  Center(
                    child: Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: theme.primaryColor, width: 2),
                      ),
                      child: Icon(
                        Icons.add,
                        size: 28,
                        color: theme.primaryColor,
                      ),
                    ),
                  ),
                  Positioned(
                    top: 10,
                    right: 10,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: theme.primaryColor,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        // From the server, not written out. This label
                        // and the reward it promises were two separate
                        // numbers once, and when the rewards were cut
                        // this one still said 500.
                        '+${context.watch<PointsProvider>().rules.amountFor('vehicle_added')} points',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: _card(context),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            _garageStrip(
              theme,
              title: 'Add your first vehicle',
              subtitle: 'The car you drive, or your dream car',
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _addVehicle() async {
    final added = await Navigator.of(context).push<dynamic>(
      MaterialPageRoute(builder: (_) => const AddVehicleScreen()),
    );

    // Only on a result. AddVehicleScreen returns null when it is backed
    // out of, and reloading then would be a request for nothing.
    if (added != null && mounted) await _load();
  }

  /// The photograph across the top of a card.
  Widget _vehiclePhoto(Map<String, dynamic> vehicle) {
    final url = vehicle['cover_photo']?.toString();

    if (url == null || url.isEmpty) {
      return ColoredBox(
        color: _cardInner,
        child: const Center(
          child: Icon(
            Icons.directions_car_outlined,
            color: Colors.white24,
            size: 42,
          ),
        ),
      );
    }

    return CachedNetworkImage(
      imageUrl: url,
      // Drawn no wider than a phone. Without this it decoded the
      // full-size photograph to fill a card — the single biggest waste
      // on this screen.
      memCacheWidth: 900,
      fit: BoxFit.cover,
      placeholder: (_, _) => const ColoredBox(color: _cardInner),
      errorWidget: (_, _, _) => const ColoredBox(color: _cardInner),
    );
  }

  static String _vehicleName(Map<String, dynamic> vehicle) {
    final parts = [
      vehicle['make'],
      vehicle['model'],
      vehicle['variant'],
    ].map((p) => p?.toString().trim()).where((p) => p != null && p.isNotEmpty);

    final name = parts.join(' ');
    return name.isEmpty ? 'Your vehicle' : name;
  }

  Widget _eventsSection(ThemeProvider theme) {
    if (_events.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: DlHeading(
                'Upcoming events',
                fontSize: 22,
                color: theme.textColor,
              ),
            ),
            if (widget.onSeeAllEvents != null)
              GestureDetector(
                onTap: widget.onSeeAllEvents,
                child: Text(
                  'All events',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: theme.primaryColor,
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),

        // No fixed height, because every fixed height here was wrong.
        //
        // A horizontal ListView hands each card exactly the height of
        // its parent: too large left dead space inside the card's
        // border, too small overflowed. Computing it from font sizes
        // and a line-height factor got closer and was still out by a
        // few pixels, because the real line height comes from the
        // font's own metrics and is not something to predict from the
        // outside.
        //
        // IntrinsicHeight asks the cards instead. The row becomes as
        // tall as the tallest of them, which is right by construction
        // at any text scale and leaves the cards aligned with each
        // other. It costs an extra layout pass over five items, which
        // is nothing — it would be the wrong trade for a long list, and
        // this list is five.
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < _events.length; i++) ...[
                  if (i > 0) const SizedBox(width: 12),
                  _eventCard(theme, _events[i]),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  static const double _imageHeight = 140;

  Widget _eventCard(ThemeProvider theme, Map<String, dynamic> event) {
    final start = _parseEventDate(event['start_date']);

    return SizedBox(
      width: 232,
      child: Material(
        color: theme.backgroundColor,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => Navigator.pushNamed(
            context,
            AppRoutes.eventDetail,
            arguments: {'event': event},
          ),
          child: Container(
            decoration: BoxDecoration(
              border: Border.all(color: theme.dividerColor),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Stack(
                  children: [
                    _eventImage(event),
                    if (start != null)
                      Positioned(
                        top: 10,
                        left: 10,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            _whenLabel(start),
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF111113),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${event['title'] ?? 'Untitled event'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.2,
                          color: theme.textColor,
                        ),
                      ),
                      const SizedBox(height: 3),

                      // The location gets its own line and is allowed to
                      // be cut off. "Caffeine & Machine, Ettington" was
                      // sharing one line with the date and the mileage,
                      // and since it comes first it ate both — the two
                      // facts that decide whether you can go.
                      Text(
                        _location(event),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          color: theme.subtextColor,
                        ),
                      ),
                      const SizedBox(height: 5),

                      // Date and distance, on a line of their own so
                      // nothing can push them off it.
                      Row(
                        children: [
                          Icon(
                            Icons.calendar_today_outlined,
                            size: 12.5,
                            color: theme.primaryColor,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            start == null ? 'Date TBA' : _dateLabel(start),
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: theme.textColor,
                            ),
                          ),
                          if (_distanceLabel(event) != null) ...[
                            const SizedBox(width: 10),
                            Icon(
                              Icons.place_outlined,
                              size: 13,
                              color: theme.primaryColor,
                            ),
                            const SizedBox(width: 3),
                            Text(
                              _distanceLabel(event)!,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: theme.textColor,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _eventImage(Map<String, dynamic> event) {
    final url = event['thumbnail']?.toString();

    if (url == null || url.isEmpty) {
      return Container(height: _imageHeight, width: 232, color: _cardInner);
    }

    return CachedNetworkImage(
      imageUrl: url,
      height: _imageHeight,
      width: 232,
      fit: BoxFit.cover,
      placeholder: (_, _) => Container(
        height: _imageHeight,
        width: 232,
        color: _skel(context),
      ),
      errorWidget: (_, _, _) => Container(
        height: _imageHeight,
        width: 232,
        color: const Color(0xFFEDEDED),
      ),
    );
  }

  /// "Sat 9am" for this week, a date beyond it.
  ///
  /// A weekday is only useful while it is unambiguous. Past six days
  /// "Sat" could be either of two Saturdays, and the date is the thing
  /// that actually tells somebody when to turn up.
  static String _whenLabel(DateTime start) {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

    final now = DateTime.now();
    final daysAway = start
        .difference(DateTime(now.year, now.month, now.day))
        .inDays;

    final hour = start.hour % 12 == 0 ? 12 : start.hour % 12;
    final suffix = start.hour < 12 ? 'am' : 'pm';
    final time = start.minute == 0
        ? '$hour$suffix'
        : '$hour:${start.minute.toString().padLeft(2, '0')}$suffix';

    if (daysAway < 7) return '${days[start.weekday - 1]} $time';

    return '${start.day}/${start.month} $time';
  }

  /// An event's start, whatever shape the API sent it in.
  ///
  /// NOT DateTime.tryParse, which is what this used and why every card
  /// read "Date TBA". The events endpoint sends "01/26/2026 18:00" —
  /// slash-separated, space before the time, and MONTH FIRST. tryParse
  /// wants ISO-8601 and returns null for all of it.
  ///
  /// Month first is the part worth being careful about: read as
  /// day-first, 01/26 throws (there is no month 26) but 05/06 silently
  /// becomes the wrong day. See DateHelpers.formatEventDate, which is
  /// where this format is already handled for the events screen.
  static DateTime? _parseEventDate(dynamic raw) {
    final text = raw?.toString().trim();
    if (text == null || text.isEmpty) return null;

    // ISO first, so this keeps working if the API is ever fixed.
    final iso = DateTime.tryParse(text);
    if (iso != null) return iso;

    final parts = text.split(' ');
    final date = parts[0].split('/');
    if (date.length != 3) return null;

    final month = int.tryParse(date[0]);
    final day = int.tryParse(date[1]);
    final year = int.tryParse(date[2]);

    if (month == null || day == null || year == null) return null;
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;

    var hour = 0;
    var minute = 0;

    if (parts.length > 1) {
      final time = parts[1].split(':');
      hour = int.tryParse(time[0]) ?? 0;
      if (time.length > 1) minute = int.tryParse(time[1]) ?? 0;
    }

    return DateTime(year, month, day, hour, minute);
  }

  @visibleForTesting
  static DateTime? debugParseEventDate(dynamic raw) => _parseEventDate(raw);

  static String _location(Map<String, dynamic> event) {
    final location = event['location']?.toString().trim();
    return location == null || location.isEmpty ? 'Location TBA' : location;
  }

  /// "Sat 1 Nov", with the year only when it is not this one.
  ///
  /// Separate from the chip over the photograph, which carries the day
  /// and the time. This is the calendar date, which is what somebody
  /// checks against their own week.
  static String _dateLabel(DateTime d) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];

    final year = d.year == DateTime.now().year ? '' : ' ${d.year}';
    return '${d.day} ${months[d.month - 1]}$year';
  }

  /// "14 mi", or null when there is nothing to say.
  ///
  /// Under ten miles keeps one decimal: the difference between 2 and 7
  /// miles decides whether you go, and both round to "a few". Above
  /// that the rounding stops mattering.
  static String? _distanceLabel(Map<String, dynamic> event) {
    final raw = event['distance'];
    if (raw is! num) return null;

    final miles = raw.toDouble();
    if (miles.isNaN || miles.isInfinite) return null;

    return miles < 10
        ? '${miles.toStringAsFixed(1)} mi'
        : '${miles.round()} mi';
  }

  /// The daily game, under the events row.
  ///
  /// Nothing at all when no game is scheduled. An empty frame saying
  /// "no game today" is a worse answer than silence — it draws the eye
  /// to an absence the user cannot do anything about.
  Widget _guessCard(ThemeProvider theme) {
    final game = _guess;
    if (game == null) return const SizedBox.shrink();

    return Material(
      color: _card(context),
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () async {
          await Navigator.pushNamed(context, AppRoutes.guess);
          // Coming back from a guess changes what this card says, so
          // it re-reads rather than showing yesterday's state.
          if (mounted) await _loadGuess();
        },
        // No height of its own: the card fills whatever _playRow gives
        // it. It used to carry a second copy of the number, which meant
        // the row and the card could disagree — and only one of them
        // could win.
        child: SizedBox.expand(
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Guarded, like the other two images on this panel.
              // CachedNetworkImage treats an empty string as a URL to
              // fetch and throws "No host specified in URI", which
              // takes the whole screen down rather than leaving one
              // grey rectangle.
              if (game.image.trim().isEmpty)
                const ColoredBox(color: _cardInner)
              else
                CachedNetworkImage(
                  imageUrl: game.image,
                  fit: BoxFit.cover,
                  placeholder: (_, _) => const ColoredBox(color: _cardInner),
                  errorWidget: (_, _, _) => const ColoredBox(color: _cardInner),
                ),

              // Dark from the bottom up, so the title reads over
              // whatever the photograph happens to be.
              const Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.black26, Colors.black87],
                        stops: [0.3, 1],
                      ),
                    ),
                  ),
                ),
              ),

              Positioned(
                top: 12,
                left: 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: theme.primaryColor,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Text(
                    'DAILY',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.8,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),

              // What the card is FOR: whether there is anything to do.
              // A closing time on a game already guessed would invite
              // a tap that cannot change anything.
              Positioned(
                top: 12,
                right: 12,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    _guessStatus(game),
                    style: const TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                ),
              ),

              Positioned(
                left: 16,
                right: 16,
                bottom: 14,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // 20, matching Log a spot. At 24 the two tiles had
                    // different-sized titles, which is the first thing
                    // the eye picks up on a pair.
                    const DlHeading(
                      'Guess the car',
                      fontSize: 18,
                      color: Colors.white,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      // "#214 · 3 guesses" — which game it is and how
                      // many people have played it.
                      //
                      // In place of "+500 points if you get it right",
                      // which said the same thing every single day and
                      // so stopped being read. A guess count changes,
                      // and a number that moves is a reason to look.
                      //
                      // The answer still wins once the game has closed:
                      // at that point the only thing anybody wants from
                      // this card is what the car was.
                      game.isClosed
                          ? 'Answer: ${game.answer ?? 'revealed'}'
                          : _guessSubtitle(game),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey.shade300,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// "#214 · 3 guesses".
  ///
  /// The number is dropped if the server has not sent one, rather than
  /// printing "#0" — an old build talking to an updated server is the
  /// normal case during a rollout, and so is the reverse.
  ///
  /// "guess" singular at one, because "1 guesses" on the first play of
  /// the day is the sort of thing people screenshot.
  static String _guessSubtitle(GuessGame game) {
    final guesses = game.guessCount == 1
        ? '1 guess'
        : '${game.guessCount} guesses';

    return game.number > 0 ? '#${game.number} · $guesses' : guesses;
  }

  static String _guessStatus(GuessGame game) {
    if (game.isClosed) {
      if (!game.hasPlayed) return 'Missed';
      return game.myCorrect == true ? 'Correct' : 'Wrong';
    }

    if (game.hasPlayed) return 'Guessed';

    // ── THE HOURS COME FROM THE GAME ─────────────────────────────
    //
    // These were "Opens 7am" and "Closes 7pm", written out. The hours
    // live on each puzzle's row and are set when it is scheduled, so
    // moving the game to 8am and 8pm left this badge insisting on 7 -
    // see the note at the top of guess_screen.dart.
    //
    // Without a time the badge says the state alone, which is what it
    // is really for: whether there is anything to do.
    if (!game.isOpen) {
      return game.opensLabel.isEmpty
          ? 'Not open yet'
          : 'Opens ${game.opensLabel}';
    }

    return game.closesLabel.isEmpty ? 'Open' : 'Closes ${game.closesLabel}';
  }

  /// Grey bars in the shape of what is coming.
  ///
  /// The shape matters more than the shimmer: a spinner in the middle of
  /// the page tells you to wait, where blocks the size of the card tell
  /// you what you are waiting for and stop the layout jumping when it
  /// lands.
  Widget _skeleton() {
    Widget bar(double height, double width, [double radius = 10]) => Container(
      height: height,
      width: width,
      decoration: BoxDecoration(
        color: _skel(context),
        borderRadius: BorderRadius.circular(radius),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Your garage: its heading, then the card. Both, and at the
        // card's real height — a 96pt placeholder under a section that
        // draws 196 made the whole page jump when the garage landed.
        bar(22, 180),
        const SizedBox(height: 10),
        bar(_garageCardHeight, double.infinity, 16),
        const SizedBox(height: 28),
        bar(22, 210),
        const SizedBox(height: 14),
        Row(
          children: [
            bar(200, 232, 14),
            const SizedBox(width: 12),
            Expanded(child: bar(200, double.infinity, 14)),
          ],
        ),
      ],
    );
  }
}
