import 'package:drivelife/utils/image_decode.dart';
import 'package:drivelife/widgets/media/tagged_photos_grid.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:drivelife/api/garage_reminders_service.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/widgets/profile/profile_avatar.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:drivelife/routes.dart';
import 'package:drivelife/providers/user_provider.dart';
import 'package:drivelife/services/user_service.dart';
import 'package:drivelife/screens/garage/add_vehicle_screen.dart';
import 'package:drivelife/screens/garage/mods/upgrades_screen.dart';
import 'package:drivelife/screens/garage/mods/add_mods_screen.dart';
import 'package:drivelife/screens/garage/add_reminders.dart';
import 'package:drivelife/utils/reminder_terms.dart';
import 'package:intl/intl.dart';
import 'package:drivelife/screens/create-post/create_post_screen.dart';
import 'package:drivelife/providers/upload_post_provider.dart';
import 'package:drivelife/screens/garage/documents_screen.dart';
import 'package:drivelife/screens/garage/photos_screen.dart';
import 'package:drivelife/api/garage_documents_api.dart';
import 'package:drivelife/screens/garage/view_reminders.dart';
import 'package:drivelife/widgets/garage/owned_dates.dart';
import 'package:drivelife/widgets/image_viewer_screen.dart';
import 'package:drivelife/utils/navigation_helper.dart';
import 'package:drivelife/api/events_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:drivelife/widgets/nav/dl_haptics.dart';
import 'package:drivelife/api/roads_api.dart';
import 'package:drivelife/config/feature_flags.dart';
import 'package:drivelife/models/driving_road.dart';
import 'package:drivelife/widgets/garage/vehicle_roads_section.dart';
import 'package:drivelife/widgets/garage/vehicle_share_card.dart';
import 'package:drivelife/widgets/garage/vehicle_upgrades_tab.dart';
import 'package:provider/provider.dart';
import '../../api/garage_api.dart';

/// The page's black, and the two tones that sit on it.
///
/// Top-level rather than statics on the State, because the chips, the mod
/// cards and the upgrade list are separate classes in this file and all
/// three need the same three values.
///
/// _pageBlack is the HERO's black, not the page's. The page below it is
/// white: an all-black vehicle screen read as a different app from every
/// other one, and the black belongs to the photographs rather than to
/// the screen they are on.
///
/// It doubles as the label colour on the white buttons under the
/// gallery, which keeps the page down to one black.
///
/// There was a _panel (0xFF161618) here for a dark fill on those
/// buttons. They are white now, so it went — a named colour nothing
/// uses is a thing the next person has to decide whether to apply.
const Color _pageBlack = Color(0xFF0B0B0B);

/// A light surface for the things further down the white page: the
/// skeleton's bars, the grid's tiles, the mod cards.
const Color _lightPanel = Color(0xFFF4F4F4);
const Color _lightHairline = Color(0xFFE6E6E6);

/// Secondary text on white.
const Color _mutedText = Color(0xFF8A8A8A);

/// Public so AccountManager.switchAccount can empty it. What is cached
/// against a vehicle id is answered for whoever asked — is_liked, and
/// whether the owner-only actions show — so it does not survive a change
/// of who that is.
class VehicleCache {
  static final Map<String, Map<String, dynamic>> _cache = {};
  static final List<String> _lruKeys = [];
  static const int _maxSize = 10;

  static Map<String, dynamic>? get(String id) => _cache[id];

  /// Forget every vehicle.
  ///
  /// For an account switch. A vehicle id is the same for everybody, but
  /// what is cached against it is not: is_liked and the owner-only
  /// actions are answered for whoever asked.
  static void clearAll() {
    _cache.clear();
    _lruKeys.clear();
  }

  static void put(String id, Map<String, dynamic> data) {
    if (_cache.containsKey(id)) {
      _lruKeys.remove(id);
    } else if (_lruKeys.length >= _maxSize) {
      final oldest = _lruKeys.removeAt(0);
      _cache.remove(oldest);
    }
    _cache[id] = data;
    _lruKeys.add(id);
  }

  static void invalidate(String id) {
    _cache.remove(id);
    _lruKeys.remove(id);
  }
}

class VehicleDetailScreen extends StatefulWidget {
  final String garageId;

  /// Who follows whom. Injectable only so a test can follow somebody
  /// without a network; nothing in the app passes it.
  final UserService? userService;

  /// Reminders to draw instead of fetching them.
  ///
  /// For tests, the same way RemindersScreen takes an initialFeed. The
  /// gold card at the top of the owner's page has two states and the
  /// interesting one - a date, a count and two buttons on one card -
  /// cannot be reached at all without a server answering, which is why
  /// it is the half that kept going wrong.
  @visibleForTesting
  final List<Map<String, dynamic>>? initialReminders;

  const VehicleDetailScreen({
    super.key,
    required this.garageId,
    this.userService,
    this.initialReminders,
  });

  @override
  State<VehicleDetailScreen> createState() => _VehicleDetailScreenState();
}

class _VehicleDetailScreenState extends State<VehicleDetailScreen>
    with SingleTickerProviderStateMixin {
  Map<String, dynamic>? _vehicle;

  /// Whether this person has pressed like, and how many people like it.
  ///
  /// Held rather than read from _vehicle on every build, because the toggle
  /// moves them before the server has answered.
  bool _liked = false;
  int _likes = 0;
  bool _likeBusy = false;

  /// Whether this person follows the vehicle's OWNER, and whether a
  /// toggle is in flight.
  ///
  /// The owner, not the car. Nothing in the app follows a vehicle, and
  /// the vehicle payload carries no follow state of any kind - this is
  /// seeded from the session user's own following list, which is the
  /// same list the profile screen reads. So following somebody here
  /// shows as Following on their profile without a reload, and the two
  /// screens cannot disagree about it.
  bool _following = false;
  bool _followBusy = false;

  late final UserService _userService = widget.userService ?? UserService();
  List<dynamic> _mods = [];
  bool _loading = true;
  bool _isFromCache = false;
  late TabController _tabController;
  int _overdueOrDueCount = 0;

  /// The vehicle's reminders, as the server last gave them.
  ///
  /// Held rather than counted and thrown away, because the owner's
  /// panel shows the next one due — its words, its date and its Done
  /// button — and not only how many there are.
  List<Map<String, dynamic>> _reminders = const [];

  /// Set while the DVLA lookup is in flight, so the prompt's button
  /// can say so and cannot be tapped twice.
  bool _fillingDvla = false;

  /// True while a Done tap is with the server.
  bool _reminderBusy = false;

  /// Whether the ticked items on the profile checklist are open.
  ///
  /// Shut by default: the card is there to say what is left, and the
  /// ticks are a record somebody asks for rather than the answer to
  /// the question the heading poses.
  /// Whether the Finish your profile list is open.
  ///
  /// Shut by default: the row says how many are left, which is the
  /// part somebody reads every visit, and the six lines under it are
  /// the part they read once.
  bool _checklistOpen = false;

  /// What the Photos tab counted, or null until it has loaded.
  ///
  /// Reported up rather than worked out here: the tab merges three
  /// sources this screen does not fetch, and a number guessed from the
  /// gallery alone would disagree with the grid under it.
  int? _photoCount;

  /// How many documents this vehicle has, or null until the fetch
  /// lands. Null is a real state the tile has to draw: owner-only
  /// paperwork is a separate request from the vehicle.
  int? _documentCount;

  /// MOT or Inspection, tax or registration — whichever pair is the
  /// right one where this person is. The reminders screen reads the
  /// same thing, so the card here and the list there cannot disagree.
  late final ReminderTerms _terms = ReminderTerms.of(context);

  /// Whether the owner is looking at their own car the way everybody
  /// else sees it.
  ///
  /// A flag on this screen rather than a second route: the page, its
  /// photographs and its reminders are all loaded already, and pushing
  /// a copy would fetch the lot again to show the same car.
  bool _publicPreview = false;

  /// Is this the owner, signed in as themselves?
  bool get _isOwner => isVehiclePublisher();

  /// Should the owner's tools be on screen?
  ///
  /// Everything owner-only reads this rather than [_isOwner], so the
  /// public preview strips the lot — the add-photo chip, long-press to
  /// delete a photograph, the add tiles in the tabs — in one place
  /// instead of each tab being told separately to forget who it is.
  bool get _ownerTools => _isOwner && !_publicPreview;

  /// The roads this vehicle has been down.
  ///
  /// Loaded once here and handed to both the preview above the tabs
  /// and the tab itself, so the two cannot disagree — which they would
  /// the first time one of them refreshed and the other did not.
  List<DrivingRoad> _roads = const [];

  /// ── THE TAB COUNT, IN ONE PLACE ─────────────────────────────────
  ///
  /// The TabController's length, the Tab list and the TabBarView's
  /// children all have to agree, and a mismatch is an exception rather
  /// than a layout problem. This is the one number they all read.
  ///
  /// Two. Roads is not one of them: it is a strip above the tabs that
  /// draws nothing unless this car has roads against it, and "See all"
  /// opens the list on its own page. A third tab that is empty on
  /// every car but a handful is a worse way of saying the same thing.
  static const int _tabCount = 2;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: _tabCount, vsync: this);
    attachTabHaptics(_tabController);

    // Try to load from cache first
    final cached = VehicleCache.get(widget.garageId);
    if (cached != null) {
      setState(() {
        _vehicle = cached;
        _readLikes(cached);
        _readFollowing();
        _loading = false;
        _isFromCache = true;
      });
    }

    _loadVehicle();

    // Seeded, or fetched. Never both: a test that supplies reminders
    // has no server to answer the fetch, and the failure would clear
    // what it supplied.
    final seeded = widget.initialReminders;

    if (seeded != null) {
      _reminders = seeded;
    } else {
      _loadReminderBadge();
    }

    _loadRoads();
  }

  /// Not awaited with the vehicle, and not part of it.
  ///
  /// A failure here is an empty list, which is what most vehicles have
  /// anyway — so nothing on this page waits for it and nothing breaks
  /// without it. See the note on the endpoint in roads.php for why
  /// this is a roads call rather than something the garage payload
  /// carries.
  Future<void> _loadRoads() async {
    if (!FeatureFlags.drivingRoads) return;

    final roads = await RoadsAPI.forVehicle(int.tryParse(widget.garageId) ?? 0);

    if (!mounted) return;

    setState(() => _roads = roads);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  /// Seeds the like state from a loaded vehicle.
  ///
  /// Only while no toggle is in flight: the optimistic flip has already
  /// moved these, and a response arriving from the cache or a refresh in
  /// between would snap the button back under the user's finger.
  void _readLikes(Map<String, dynamic>? vehicle) {
    if (vehicle == null || _likeBusy) return;

    _liked = vehicle['is_liked'] == true;

    final raw = vehicle['likes'];
    _likes = raw is int ? raw : int.tryParse('$raw') ?? 0;
  }

  /// "Ford Mustang Mach 1" - make, model and variant as one car.
  ///
  /// One copy, because the build sheet names the car in its heading
  /// and an upgrade's page names it on the Fitted to card, and two
  /// screens quoting the same car differently is a bug nobody reports.
  String get _vehicleName => [
    _vehicle?['make'],
    _vehicle?['model'],
    _vehicle?['variant'],
  ].whereType<String>().where((p) => p.trim().isNotEmpty).join(' ');

  /// The id of whoever owns this vehicle, or null.
  ///
  /// Off the vehicle row, not the owner block: the API builds that block
  /// from name, handle and avatar and never puts an id in it. Same
  /// reasoning as _openOwnerProfile, which learnt it the hard way.
  int? get _ownerId {
    final id = int.tryParse('${_vehicle?['owner_id'] ?? ''}'.trim());

    return id == null || id <= 0 ? null : id;
  }

  /// Seeds the follow state from the session user's following list.
  ///
  /// Same guard as the likes: an optimistic flip has already moved it,
  /// and a payload arriving from the cache or a refresh in between
  /// would snap the button back under the user's finger.
  void _readFollowing() {
    if (_followBusy) return;

    final ownerId = _ownerId;

    if (ownerId == null) {
      _following = false;
      return;
    }

    final following = Provider.of<UserProvider>(
      context,
      listen: false,
    ).user?.following;

    // The list holds ids as strings and this one is an int, so they are
    // compared as numbers rather than as text: "12" and 12 are the same
    // person, and a stray space in the list would make them not be.
    _following =
        following != null &&
        following.any((id) => int.tryParse(id.trim()) == ownerId);
  }

  Future<void> _loadVehicle() async {
    final vehicle = await GarageAPI.getGarageById(widget.garageId);
    final mods = await GarageAPI.getVehicleMods(widget.garageId);

    // Before the preload, not after it.
    //
    // _preloadModImages needs a context, and both calls above are
    // round trips - so leaving this screen before it finished loading
    // had precacheImage ask a dead State for its context, which
    // throws "this widget has been unmounted" rather than failing
    // quietly. Opening a vehicle, backing out and changing tab was
    // enough to do it.
    if (!mounted) return;

    if (mods != null) _preloadModImages(mods);

    if (vehicle != null) {
      VehicleCache.put(widget.garageId, vehicle);
    }

    setState(() {
      // A refresh that did not answer leaves the page as it was.
      //
      // null is "the call failed", which offline is most of the time,
      // and this screen opens on its cached copy - so assigning null
      // here replaced a perfectly good vehicle page with "Vehicle not
      // found", which reads as the car having been deleted. With
      // nothing cached there is nothing to keep, and null still falls
      // through to the not-found state.
      if (vehicle != null || _vehicle == null) _vehicle = vehicle;
      _mods = mods ?? _mods;
      _loading = false;
      _isFromCache = false;
      _readLikes(vehicle);
      _readFollowing();
    });

    _loadDocuments();
  }

  /// Everything the owner's page shows, fetched again.
  ///
  /// All three, because they come from three endpoints and a pull is
  /// somebody saying the page is wrong - not saying which part of it.
  Future<void> _refreshOwnerView() async {
    await Future.wait([_loadVehicle(), _loadReminderBadge(), _loadDocuments()]);
  }

  /// How much paperwork is on this vehicle, for the Documents tile.
  ///
  /// Owner-only and not part of the vehicle payload, so it is its own
  /// request - and only ever made by the owner, because it is a 403 for
  /// anybody else. A failure leaves the count null and the tile says
  /// nothing rather than zero, which would be a claim.
  Future<void> _loadDocuments() async {
    if (!_isOwner) return;

    try {
      final feed = await GarageDocumentsApi.fetch(widget.garageId);
      if (!mounted) return;

      setState(() => _documentCount = feed.documents.length);
    } catch (e) {
      debugPrint('[VehicleDetail] documents: $e');
    }
  }

  /// Warms the image cache for the upgrade photographs.
  ///
  /// Callers check [mounted] first: this reads `context`, so there is
  /// no safe way to call it from a State that has gone.
  void _preloadModImages(List<dynamic> mods) {
    for (final mod in mods) {
      if (mod['image'] != null && mod['image'].isNotEmpty) {
        precacheImage(CachedNetworkImageProvider(mod['image']), context);
      }
    }
  }

  Widget _buildSkeleton() {
    return CustomScrollView(
      slivers: [
        SliverAppBar(
          expandedHeight: 270,
          pinned: true,
          automaticallyImplyLeading: false,
          // Grey on white. It was black behind grey blocks, which is a
          // loading state that looks like a different screen rather than
          // like the one arriving — the page it stands in for is white.
          backgroundColor: Colors.white,
          flexibleSpace: FlexibleSpaceBar(
            background: Container(color: _lightPanel),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Container(
                  height: 30,
                  width: 200,
                  decoration: BoxDecoration(
                    color: _lightPanel,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(
                    3,
                    (i) => Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Container(
                        height: 28,
                        width: 80,
                        decoration: BoxDecoration(
                          color: _lightPanel,
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Container(
                  height: 60,
                  decoration: BoxDecoration(
                    color: _lightPanel,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: List.generate(
                    4,
                    (i) => Column(
                      children: [
                        Container(
                          height: 24,
                          width: 60,
                          decoration: BoxDecoration(
                            color: _lightPanel,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Container(
                          height: 16,
                          width: 40,
                          decoration: BoxDecoration(
                            color: _lightPanel,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  bool isVehiclePublisher() {
    final ownerId = _vehicle?['owner_id']?.toString();
    final userProvider = Provider.of<UserProvider>(context, listen: false);
    final currentUserId = userProvider.user?.id.toString();

    if (currentUserId == null) return false;
    if (ownerId == null || ownerId != currentUserId) {
      return false;
    }

    return true;
  }

  /// Shares this vehicle.
  ///
  /// ── A CARD, NOT A LINK ─────────────────────────────────────────
  ///
  /// This sent a title and a URL. The trouble with a URL is that it is
  /// a promise: whoever receives it has to believe there is something
  /// worth tapping through to, in a thread where nothing else is asking
  /// them to leave. A photograph of the car, with its name and its
  /// numbers on it, IS the thing — and the link still rides along
  /// underneath it.
  ///
  /// The sheet shows the card before it goes anywhere, and still offers
  /// the plain link, which is what somebody pasting into a forum
  /// actually wants. See [VehicleShareSheet].
  ///
  /// The link itself is unchanged: `/vehicle/:id`, the same shape as
  /// the post, event, venue and gallery links the app already sends,
  /// which DeepLinkHandler routes back to this screen.
  void _shareVehicle() {
    final vehicle = _vehicle;

    if (vehicle == null) return;

    final theme = Provider.of<ThemeProvider>(context, listen: false);

    final coverPhoto = '${vehicle['cover_photo'] ?? ''}';

    VehicleShareSheet.show(
      context,
      vehicle: Map<String, dynamic>.from(vehicle),
      garageId: widget.garageId,
      accent: theme.primaryColor,
      // The photograph being looked at, which is page zero of the
      // gallery rather than whatever the cover column happens to hold.
      // They are usually the same and occasionally are not.
      photo: _galleryImages(coverPhoto, coverPhoto.trim().isNotEmpty).first,
    );
  }

  /// Like this vehicle.
  ///
  /// Shown to everyone including the owner: liking your own car is harmless
  /// and hiding the control makes the row jump about depending on whose
  /// page you are on.
  ///
  /// Says what pressing it does, and deliberately carries no count.
  ///
  /// The count is the number of PEOPLE who like this car by any route —
  /// pressing the button, or liking a post of it. So somebody who had
  /// already liked a photo of this car is already counted, and pressing
  /// Like does not move the total by one. It moved, optimistically, and
  /// then snapped back when the server answered with the same number: a
  /// button that visibly undoes itself.
  ///
  /// That is much more likely on somebody else's car than your own, which
  /// is why it looked like a bug that only affected other people's
  /// vehicles. The total is in the stats row instead, where it reads as a
  /// fact about the car rather than a tally of this button.
  ///
  /// [compact] is the non-owner's row, where this is the heart and the
  /// number beside a full-width Follow rather than a button of its own.
  /// It sheds the word and keeps the count: "Like" would be the only
  /// label on the row that names its own verb, and the two buttons
  /// cannot both be the wide one.
  Widget _buildLikeButton(ThemeProvider theme, {bool compact = false}) {
    final liked = _liked;

    final button = OutlinedButton.icon(
      // The owner can press it too. It was inert for them, on the
      // grounds that a self-like inflates the leaderboard — but a
      // vehicle's likers already counted anybody who liked a POST
      // tagged to the car, owner included, so the rule only ever
      // applied to this one button. Being the single like nobody
      // could cast, it read as a broken button rather than a rule.
      onPressed: _likeBusy ? null : _toggleLike,
      icon: Icon(
        liked ? Icons.favorite : Icons.favorite_border,
        size: 19,
        color: liked ? theme.primaryColor : _pageBlack,
      ),
      // The count, which is the point of the button for everybody
      // except the person tapping it. The label used to be just
      // "Like"/"Liked" — so the number a vehicle had lived nowhere on
      // its own page, and the owner, who sees this button and cannot
      // tap it meaningfully, had nothing to read at all.
      label: Text(
        compact
            ? _formatLikes(_likes)
            : _likes == 0
            ? (liked ? 'Liked' : 'Like')
            : '${_formatLikes(_likes)} '
                  '${_likes == 1 ? 'like' : 'likes'}',
        // One line. Capped in width, a long count would otherwise
        // wrap and make this button taller than the one beside it.
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
      ),
      style: OutlinedButton.styleFrom(
        foregroundColor: _pageBlack,
        backgroundColor: Colors.white,
        // Pinned, so the owner's inert button does not grey itself
        // out. It is not disabled in the "try again later" sense —
        // it is a count that happens not to be tappable, and the
        // default disabled styling makes it look broken.
        disabledForegroundColor: _pageBlack,
        disabledBackgroundColor: Colors.white,
        side: BorderSide(
          // Gold once liked, and a hairline otherwise. White on white
          // has no edge of its own, so unlike the dark fill this was
          // before, it needs the border to read as a button at all.
          color: liked ? theme.primaryColor : _lightHairline,
        ),
        padding: compact
            ? const EdgeInsets.symmetric(horizontal: 16, vertical: 13)
            : const EdgeInsets.symmetric(vertical: 13),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );

    // Compact takes its width from the number, so a car with four
    // figures of likes still fits it and Follow takes the rest.
    return compact ? button : SizedBox(width: double.infinity, child: button);
  }

  /// Follow the person who owns this vehicle.
  ///
  /// ── THE OWNER, NOT THE CAR ─────────────────────────────────────
  ///
  /// It sits on a vehicle's page, so what it follows has to be
  /// unmistakable: there is no such thing as following a vehicle in
  /// this app, and this follows whoever owns it - the same person whose
  /// handle is in the hero directly above. That is what the person icon
  /// is for; the word on its own would be read as following the car.
  ///
  /// Goes through the same endpoint and updates the same provider list
  /// as the button on that person's profile, so the two are one piece
  /// of state rather than two.
  ///
  /// Gold while they are not followed, because it is the thing to do on
  /// somebody else's car; white with a tick once they are, so the row
  /// stops shouting at somebody who has already done it.
  Widget _buildFollowButton(ThemeProvider theme) {
    final following = _following;

    return SizedBox(
      width: double.infinity,
      child: ElevatedButton.icon(
        onPressed: _followBusy ? null : _toggleFollow,
        icon: Icon(
          following ? Icons.check_rounded : Icons.person_add_alt_1,
          size: 18,
        ),
        label: Text(
          following ? 'Following' : 'Follow',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700),
        ),
        style: ElevatedButton.styleFrom(
          backgroundColor: following ? Colors.white : theme.primaryColor,
          foregroundColor: _pageBlack,
          // Pinned, so the half second a toggle is in flight does not
          // grey out the button that was just pressed - the press
          // already moved the label, which is the feedback.
          disabledBackgroundColor: following
              ? Colors.white
              : theme.primaryColor,
          disabledForegroundColor: _pageBlack,
          elevation: 0,
          side: BorderSide(
            color: following ? _lightHairline : theme.primaryColor,
          ),
          padding: const EdgeInsets.symmetric(vertical: 13),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      ),
    );
  }

  /// "1,284", or "48.2k" once there are enough that the digits stop
  /// being read individually.
  ///
  /// Thousands separated rather than abbreviated up to 10,000: on a
  /// vehicle's own page the exact number is the interesting part, and
  /// "1.3k" throws away the difference between 1,284 and 1,349. The
  /// leaderboard abbreviates earlier because it is comparing rows.
  static String _formatLikes(int n) {
    if (n >= 10000) {
      final k = n / 1000;
      return '${k.toStringAsFixed(k >= 100 ? 0 : 1)}k';
    }

    final digits = '$n';
    final out = StringBuffer();

    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
      out.write(digits[i]);
    }

    return out.toString();
  }

  Future<void> _toggleLike() async {
    // Optimistic. A like is cheap and reversible, and waiting a round trip
    // to see it register is the difference between a button that feels
    // connected and one that feels broken.
    final wasLiked = _liked;
    final wasLikes = _likes;

    setState(() {
      _liked = !wasLiked;
      _likes = (wasLikes + (wasLiked ? -1 : 1)).clamp(0, 1 << 30);
      _likeBusy = true;
    });

    final result = await GarageAPI.toggleVehicleLike(widget.garageId);

    if (!mounted) return;

    setState(() {
      _likeBusy = false;

      if (result == null) {
        // Put it back. Null is "the call failed", which is not the same as
        // a successful unlike.
        _liked = wasLiked;
        _likes = wasLikes;
      } else {
        _liked = result.liked;
        _likes = result.likes;

        // The cached copy still holds what the server said when the page
        // loaded. Leaving it stale means coming back to this vehicle shows
        // the button un-pressed until the network answers — and tapping it
        // in that window un-likes instead of liking.
        final cached = VehicleCache.get(widget.garageId);
        if (cached != null) {
          cached['is_liked'] = result.liked;
          cached['likes'] = result.likes;
        }
      }
    });

    if (result == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not save that. Try again.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  /// Follows or unfollows the owner.
  ///
  /// Optimistic, like the heart beside it: the endpoint is a toggle and
  /// a round trip to watch the word change is the difference between a
  /// button that feels connected and one that feels broken.
  ///
  /// The provider list is updated as well as the local flag, because
  /// that list is what the owner's profile screen reads - without it,
  /// following somebody here and then opening their page would offer to
  /// follow them again.
  Future<void> _toggleFollow() async {
    final ownerId = _ownerId;
    final currentUserId = Provider.of<UserProvider>(
      context,
      listen: false,
    ).user?.id;

    if (ownerId == null || currentUserId == null) return;

    // heavyImpact, the same as the button on the profile screen: it is
    // the same action and should not feel like a different one here.
    HapticFeedback.heavyImpact();

    final wasFollowing = _following;

    setState(() {
      _following = !wasFollowing;
      _followBusy = true;
    });

    final ok = await _userService.followUser(ownerId, currentUserId);

    if (!mounted) return;

    final provider = Provider.of<UserProvider>(context, listen: false);

    setState(() {
      _followBusy = false;

      if (!ok) {
        // Put it back. A failure is not a successful unfollow.
        _following = wasFollowing;
      } else if (_following) {
        provider.addFollowing('$ownerId');
      } else {
        provider.removeFollowing('$ownerId');
      }
    });

    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Could not save that. Try again.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _openEditor() async {
    final result = await NavigationHelper.navigateTo(
      context,
      AddVehicleScreen(vehicle: _vehicle),
    );

    if (result == null || !mounted) return;

    VehicleCache.invalidate(widget.garageId);

    if (result == 'deleted') {
      Navigator.pop(context, 'deleted');
    } else {
      _loadVehicle();
    }
  }

  Future<void> _openUpgrades() async {
    final result = await NavigationHelper.navigateTo(
      context,
      UpgradesScreen(
        garageId: widget.garageId,
        mods: _mods,
        onModsChanged: _loadVehicle,
        isOwner: _ownerTools,
        // The build sheet names the car and quotes its power. Both
        // live on the vehicle record this screen already has, so they
        // are handed over rather than fetched again.
        vehicleName: _vehicleName,
        vehicleBhp: _vehicle?['vehicle_bhp']?.toString(),
      ),
    );

    if (result != null) _loadVehicle();
  }

  Future<void> _openReminders() async {
    final result = await NavigationHelper.navigateTo(
      context,
      RemindersScreen(garageId: widget.garageId),
    );

    if (result != null) _loadVehicle();
  }

  /// Opens the cover photo full screen.
  ///
  /// The app's own ImageViewerScreen — the same black, zoomable page the
  /// gallery, the shop and the profile use — rather than a Dialog of its
  /// own, so pinching and dismissing work the way they do everywhere else.
  /// True while photographs are on their way to Cloudflare.
  bool _uploadingGallery = false;

  /// Add photographs to this vehicle's gallery.
  ///
  /// The picking, resizing and uploading is pickAndAddVehiclePhotos,
  /// shared with the Photos screen - this screen only owns the spinner
  /// its button wears while that runs.
  ///
  /// What lands here becomes the cover. The only way in is the camera
  /// on the cover photograph itself, so somebody using it means that
  /// photograph - not another row in a gallery they cannot see from
  /// here. The Photos screen, which can see the gallery, still adds to
  /// the end.
  Future<void> _addGalleryPhotos() async {
    setState(() => _uploadingGallery = true);

    String stored(Map<String, dynamic> row) => '${row['image'] ?? ''}'.trim();

    final before = _photos.map(stored).toSet();

    var gallery = await pickAndAddVehiclePhotos(
      context,
      garageId: widget.garageId,
      alreadyHave: _photos.length,
    );

    if (gallery != null) {
      final added = gallery
          .map(stored)
          .where((image) => image.isNotEmpty && !before.contains(image))
          .toList();

      if (added.isNotEmpty) {
        // The cover is simply the first photograph - see
        // setGalleryOrder, which is why there is no separate call for
        // it. A failed reorder keeps the upload and leaves the cover
        // alone, which is the right half to keep.
        gallery =
            await GarageAPI.setGalleryOrder(
              garageId: widget.garageId,
              order: [
                added.first,
                for (final row in gallery)
                  if (stored(row).isNotEmpty && stored(row) != added.first)
                    stored(row),
              ],
            ) ??
            gallery;
      }
    }

    if (!mounted) return;

    setState(() {
      _uploadingGallery = false;
      if (gallery != null) _vehicle?['gallery'] = gallery;
    });
  }

  /// Every photograph, and what can be done to them.
  Future<void> _openPhotos() async {
    final updated =
        await NavigationHelper.navigateTo<List<Map<String, dynamic>>>(
          context,
          PhotosScreen(garageId: widget.garageId, photos: _photos),
        );

    if (!mounted || updated == null) return;

    // Taken from the screen that changed them rather than refetched:
    // it has just had the server's answer to every edit it made.
    setState(() => _vehicle?['gallery'] = updated);
  }

  /// The owner's paperwork for this vehicle.
  Future<void> _openDocuments() async {
    final count = await NavigationHelper.navigateTo<int>(
      context,
      DocumentsScreen(garageId: widget.garageId, vehicleName: _vehicleName),
    );

    if (!mounted || count == null) return;

    setState(() => _documentCount = count);
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  /// Every photograph of this vehicle, in order.
  ///
  /// The server merges them now — dl_garage_photos puts the cover first
  /// and flags it — so this no longer prepends anything. It used to,
  /// and doing both would show the cover twice.
  ///
  /// The cover still lives in its own column underneath; `is_cover` on
  /// the first entry is what says so, and what removing it has to
  /// consult.
  List<Map<String, dynamic>> get _photos =>
      ((_vehicle?['gallery'] as List?) ?? const [])
          .map((row) => Map<String, dynamic>.from(row as Map))
          .where((row) => '${row['url'] ?? ''}'.trim().isNotEmpty)
          .toList();

  /// Just the URLs, for the gallery widget.
  ///
  /// Never empty, so it always has one page to draw and the dots take
  /// themselves away at one.
  /// What to call this vehicle in prose.
  ///
  /// Make, model and variant, the same three the hero title shows, so
  /// the composer's banner names the car the way the page above it just
  /// did. Falls back to the registration, then to nothing — the caller
  /// decides what to do with an empty string, because "a vehicle" and
  /// "your vehicle" are not interchangeable.
  String _vehicleDisplayName() {
    final parts = ['make', 'model', 'variant']
        .map((key) => '${_vehicle?[key] ?? ''}'.trim())
        .where((part) => part.isNotEmpty)
        .toList();

    if (parts.isNotEmpty) return parts.join(' ');

    return '${_vehicle?['registration'] ?? ''}'.trim();
  }

  List<String> _galleryImages(String coverPhoto, bool hasCover) {
    final urls = _photos.map((row) => '${row['url']}'.trim()).toList();

    // Falls back to the cover column for a vehicle whose API response
    // predates the merge — an app that updated before the server did
    // would otherwise show no photograph at all.
    if (urls.isEmpty && hasCover && coverPhoto.trim().isNotEmpty) {
      return [coverPhoto.trim()];
    }

    return urls.isEmpty ? const [''] : urls;
  }

  /// Open the gallery full screen, on the one that was tapped.
  void _openGalleryAt(int index, String coverPhoto, bool hasCover) {
    final images = _galleryImages(
      coverPhoto,
      hasCover,
    ).where((url) => url.isNotEmpty).toList();

    if (images.isEmpty) return;

    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ImageViewerScreen(
          images: images,
          initialIndex: index.clamp(0, images.length - 1),
        ),
      ),
    );
  }

  /// The black the hero sits on.
  ///
  /// Named because two things have to agree on it exactly: the panel the
  /// name and stats sit on, and the last stop of the gradient over the
  /// photo. When they were two literals one of them was 0xCC and the other
  /// 0xFF, which drew a hard line across the bottom of every cover photo.
  /// Reading the same constant twice is cheaper than remembering to.

  ///
  /// NOT the swiped gallery any more. It took 300 points at the top of
  /// the public page to say what one thumbnail says, and it pushed the
  /// thing a visitor actually acts on - the owner, the like, the
  /// follow - below the fold. The photographs are a tab now, which is
  /// where somebody who wants to look through them goes anyway.
  ///
  /// [owner] decides two things and nothing else: whether the
  /// thumbnail opens the Photos screen or the viewer, and whether the
  /// camera button is on it.
  /// The header, for both who is looking.
  ///
  /// NOT the swiped gallery any more. It took 300 points at the top of
  /// the public page to say what one thumbnail says, and it pushed the
  /// thing a visitor actually acts on - the owner, the like, the
  /// follow - below the fold. The photographs are a tab now, which is
  /// where somebody who wants to look through them goes anyway.
  ///
  /// [owner] decides two things and nothing else: whether the
  /// thumbnail opens the Photos screen or the viewer, and whether the
  /// camera button is on it.
  Widget _buildCompactHero(ThemeProvider theme, {required bool owner}) {
    final make = '${_vehicle?['make'] ?? ''}'.trim();
    final model = '${_vehicle?['model'] ?? ''}'.trim();
    final variant = '${_vehicle?['variant'] ?? ''}'.trim();
    final name = [make, model, variant].where((p) => p.isNotEmpty).join(' ');

    final owned = _heroSubtitle;

    return ColoredBox(
      color: _pageBlack,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _heroBar(),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 31, down from the public hero's 35. That
                          // size was set against a full-bleed
                          // photograph with nothing beside it; here
                          // the name shares the row with a thumbnail
                          // and has about two thirds of the width.
                          DlHeading(
                            name.isEmpty ? 'Vehicle' : name,
                            fontWeight: FontWeight.w900,
                            color: Colors.white,
                            fontSize: 31,
                            height: 1.05,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          if (owned != null) ...[
                            const SizedBox(height: 9),
                            Text(
                              owned,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.65),
                                fontSize: 13.5,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 14),
                    _buildHeroThumb(theme, owner: owner),
                  ],
                ),
                const SizedBox(height: 20),
                Divider(color: Colors.white.withValues(alpha: 0.14), height: 1),
                const SizedBox(height: 16),
                _heroStats(theme),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Back and share, over the black.
  ///
  /// Plain icons, not the circles the public hero uses. Those are
  /// there to be legible on top of a photograph; there is no
  /// photograph under these.
  Widget _heroBar() {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        6,
        MediaQuery.paddingOf(context).top + 4,
        6,
        0,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          IconButton(
            onPressed: () => Navigator.pop(context),
            tooltip: 'Back',
            icon: const Icon(
              Icons.arrow_back_ios_new_rounded,
              color: Colors.white,
              size: 20,
            ),
          ),
          IconButton(
            onPressed: _shareVehicle,
            tooltip: 'Share vehicle',
            icon: const Icon(
              Icons.ios_share_rounded,
              color: Colors.white,
              size: 21,
            ),
          ),
        ],
      ),
    );
  }

  /// A car somebody wants rather than one they have.
  ///
  /// `primary_car == '2'`, the same reading the garage list sorts its
  /// Dream shelf by. Checked before anything else about ownership: a
  /// dream car has no owned_until and would otherwise read as current.
  bool get _isDream => '${_vehicle?['primary_car'] ?? ''}'.trim() == '2';

  /// The cover, small, with the camera that adds to it.
  ///
  /// Two targets on purpose: the photograph opens the Photos screen,
  /// which is where the cover is chosen and one is deleted, and the
  /// camera goes straight to the picker. They are the two things
  /// somebody tapping a thumbnail of their own car means, and they are
  /// not the same thing.
  /// How big the thumbnail is. One constant: it is a square, and the
  /// photograph inside it has to be asked for at the same number.
  static const double _thumbSide = 118;

  Widget _buildHeroThumb(ThemeProvider theme, {required bool owner}) {
    final photos = _photos;

    final url = photos.isNotEmpty
        ? '${photos.first['url'] ?? ''}'.trim()
        : '${_vehicle?['cover_photo'] ?? ''}'.trim();

    return SizedBox(
      width: _thumbSide,
      height: _thumbSide,
      // The camera hangs off the corner, so the Stack must not clip it.
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          GestureDetector(
            // The owner's thumbnail is a way in to managing the
            // photographs; a visitor's is simply the photograph, so it
            // opens the viewer on it.
            onTap: owner
                ? _openPhotos
                : () => _openGalleryAt(
                    0,
                    '${_vehicle?['cover_photo'] ?? ''}',
                    true,
                  ),
            child: Container(
              width: _thumbSide,
              height: _thumbSide,
              decoration: BoxDecoration(
                color: const Color(0xFF1C1C1C),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: theme.primaryColor, width: 2),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: url.isEmpty
                    ? Icon(
                        Icons.directions_car_filled_outlined,
                        color: theme.primaryColor.withValues(alpha: 0.6),
                        size: 34,
                      )
                    : CachedNetworkImage(
                        imageUrl: url,
                        // Decoded for no wider than the screen; the source can be far wider.
                        memCacheWidth: decodeWidthFor(context),
                        fit: BoxFit.cover,
                        width: _thumbSide,
                        height: _thumbSide,
                        errorWidget: (_, _, _) => Icon(
                          Icons.directions_car_filled_outlined,
                          color: theme.primaryColor.withValues(alpha: 0.6),
                          size: 34,
                        ),
                      ),
              ),
            ),
          ),
          if (owner)
            Positioned(
              right: -6,
              bottom: -6,
              child: GestureDetector(
                // Inert while a batch is running: a second picker over
                // the first would have the two racing to write the same
                // gallery.
                onTap: _uploadingGallery ? null : _addGalleryPhotos,
                child: Container(
                  width: 36,
                  height: 36,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: theme.primaryColor,
                    shape: BoxShape.circle,
                    // A ring in the page's own black, so the circle
                    // reads as sitting on the photograph rather than
                    // being part of it.
                    border: Border.all(color: _pageBlack, width: 3),
                  ),
                  child: _uploadingGallery
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: _pageBlack,
                          ),
                        )
                      : const Icon(
                          Icons.photo_camera_rounded,
                          size: 17,
                          color: _pageBlack,
                        ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ── A car nobody owns ──────────────────────────────────────────────

  /// The dream hero: the photograph, centred, and what the car is.
  ///
  /// ── WHY THIS IS NOT THE OTHER HERO ────────────────────────────────
  ///
  /// The owned hero answers "what is mine and what is due on it": a
  /// name on the left, a thumbnail on the right, upgrades counted. A
  /// dream car has no reminders, no paperwork and no upgrades - it is
  /// a picture and three numbers, and the picture is the point. So it
  /// gets the middle of the page rather than a corner of it, and the
  /// third figure is 0-62 where the owned one counts what is fitted.
  Widget _buildDreamHero(ThemeProvider theme, {required bool owner}) {
    final make = '${_vehicle?['make'] ?? ''}'.trim();
    final model = '${_vehicle?['model'] ?? ''}'.trim();
    final variant = '${_vehicle?['variant'] ?? ''}'.trim();
    final name = [make, model, variant].where((p) => p.isNotEmpty).join(' ');

    final cover = '${_vehicle?['cover_photo'] ?? ''}'.trim();
    final photos = _photos;
    final url = photos.isNotEmpty
        ? '${photos.first['url'] ?? ''}'.trim()
        : cover;

    return ColoredBox(
      color: _pageBlack,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _heroBar(),
          Padding(
            padding: const EdgeInsets.fromLTRB(52, 6, 52, 0),
            child: GestureDetector(
              // The owner's photograph is a way in to managing the
              // gallery; a visitor's is simply the photograph.
              onTap: owner ? _openPhotos : () => _openGalleryAt(0, cover, true),
              child: AspectRatio(
                aspectRatio: 4 / 3,
                child: Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFF1C1C1C),
                    borderRadius: BorderRadius.circular(26),
                    border: Border.all(color: theme.primaryColor, width: 2),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(24),
                    child: url.isEmpty
                        ? Icon(
                            Icons.directions_car_filled_outlined,
                            color: theme.primaryColor.withValues(alpha: 0.6),
                            size: 44,
                          )
                        : CachedNetworkImage(
                            imageUrl: url,
                            // Decoded for no wider than the screen; the source can be far wider.
                            memCacheWidth: decodeWidthFor(context),
                            fit: BoxFit.cover,
                            width: double.infinity,
                            errorWidget: (_, _, _) => Icon(
                              Icons.directions_car_filled_outlined,
                              color: theme.primaryColor.withValues(alpha: 0.6),
                              size: 44,
                            ),
                          ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Center(
            child: Container(
              key: const ValueKey('dream-badge'),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
              decoration: BoxDecoration(
                color: theme.primaryColor.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(100),
              ),
              child: DlHeading(
                'Dream vehicle',
                fontSize: 12.5,
                color: theme.primaryColor,
                letterSpacing: 1.3,
              ),
            ),
          ),
          const SizedBox(height: 14),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: DlHeading(
              name.isEmpty ? 'Vehicle' : name,
              fontWeight: FontWeight.w900,
              color: Colors.white,
              fontSize: 32,
              height: 1.05,
              maxLines: 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 22),
            child: Column(
              children: [
                Divider(color: Colors.white.withValues(alpha: 0.14), height: 1),
                const SizedBox(height: 16),
                // 0-62 in place of UPGRADES. Nobody has fitted anything
                // to a car they do not own, and a column reading 0 on
                // every dream car in the app says nothing at all.
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: _HeroStat(
                          label: 'POWER',
                          value: _statValue(_vehicle?['vehicle_bhp']),
                          unit: 'bhp',
                          accent: theme.primaryColor,
                          centred: true,
                        ),
                      ),
                      _heroDivider(),
                      Expanded(
                        child: _HeroStat(
                          label: 'TOP SPEED',
                          value: _statValue(_vehicle?['vehicle_top_speed']),
                          unit: 'mph',
                          accent: theme.primaryColor,
                          centred: true,
                        ),
                      ),
                      _heroDivider(),
                      Expanded(
                        child: _HeroStat(
                          label: '0-62 MPH',
                          value: _statValue(_vehicle?['vehicle_062']),
                          unit: 'sec',
                          accent: theme.primaryColor,
                          centred: true,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Whose dream it is, and the three things to do about it.
  ///
  /// The same seam as the owned page - black above, the white panel's
  /// rounded corner below - and the same card on it, so the two pages
  /// are recognisably one app.
  Widget _buildDreamPanel(ThemeProvider theme, {required bool owner}) {
    return Stack(
      children: [
        Positioned.fill(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Expanded(
                flex: 3,
                child: ColoredBox(
                  key: ValueKey('dream-seam-black'),
                  color: _pageBlack,
                ),
              ),
              Expanded(
                flex: 7,
                child: Container(
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.vertical(
                      top: Radius.circular(26),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _buildOwnerCard(
            theme,
            subtitle: 'Dream garage',
            actions: _buildDreamActions(theme, owner: owner),
          ),
        ),
      ],
    );
  }

  /// The count, the one thing this person can do, and the photographs.
  ///
  /// Three buttons of the same height whatever they hold: the like is
  /// an OutlinedButton and the other two are _VehicleActions, which
  /// are built to different heights, and a row of three where one is
  /// five points shorter reads as a mistake.
  Widget _buildDreamActions(ThemeProvider theme, {required bool owner}) {
    // A visitor gets what every other public vehicle page gives them:
    // the count, and Follow where there is somebody to follow.
    //
    // No Photos button. The grid is immediately below this card, so a
    // third of the row was being spent on a button that pointed at
    // what was already on screen - and unlike the owner's, it opened
    // nothing they could not reach by scrolling.
    if (!owner) return _buildActionBlock(theme);

    return SizedBox(
      height: 50,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: _buildLikeButton(theme, compact: true)),
          const SizedBox(width: 10),
          Expanded(
            child: _VehicleAction(
              icon: Icons.edit_outlined,
              label: 'Edit',
              accent: theme.primaryColor,
              onTap: _openEditor,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            // The owner's Photos is not the visitor's: it opens the
            // screen where the cover is chosen and one is deleted,
            // which is not the same thing as looking at them.
            child: _VehicleAction(
              icon: Icons.photo_library_outlined,
              label: 'Photos',
              accent: theme.primaryColor,
              onTap: _openPhotos,
            ),
          ),
        ],
      ),
    );
  }

  /// "PHOTOS", and how many, over the grid.
  ///
  /// A heading rather than the tab row the owned page has, because
  /// there is only one thing under it: a dream car has no upgrades to
  /// put in a second tab.
  Widget _photosHeader() {
    final count = _photoCount;

    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
      child: Row(
        children: [
          const DlHeading('Photos', fontSize: 22, color: _pageBlack),
          const Spacer(),
          if (count != null)
            Text(
              count == 1 ? '1 photo' : '$count photos',
              style: const TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
                color: _mutedText,
              ),
            ),
        ],
      ),
    );
  }

  /// The dream page: hero, card, and every photograph of the car.
  ///
  /// A NestedScrollView for the same reason the public page is one -
  /// the grid below scrolls the header off - but with no tab bar,
  /// since there is only one thing to show.

  Widget _buildDreamBody(
    ThemeProvider theme,
    dynamic coverPhoto,
    bool hasCoverPhoto,
  ) {
    final owner = _ownerTools;

    return NestedScrollView(
      headerSliverBuilder: (context, innerBoxIsScrolled) => [
        SliverToBoxAdapter(child: _buildDreamHero(theme, owner: owner)),
        SliverToBoxAdapter(child: _buildDreamPanel(theme, owner: owner)),
        SliverToBoxAdapter(child: _photosHeader()),
      ],
      body: _VehiclePhotosTab(
        garageId: widget.garageId,
        // No "Add photos" under a dream car's grid. It posts a photo of
        // a car you own, and this is one you do not - the photographs
        // here came from the car's own page, not a camera roll.
        isOwner: false,
        vehicleName: _vehicleDisplayName(),
        vehicleImage: _galleryImages(
          coverPhoto ?? '',
          hasCoverPhoto,
        ).firstWhere((url) => url.isNotEmpty, orElse: () => ''),
        gallery: _galleryImages(
          coverPhoto ?? '',
          hasCoverPhoto,
        ).where((url) => url.isNotEmpty).toList(),
        onOpenGallery: (i) =>
            _openGalleryAt(i, coverPhoto ?? '', hasCoverPhoto),
        onCount: (n) {
          if (mounted && n != _photoCount) {
            setState(() => _photoCount = n);
          }
        },
      ),
    );
  }

  /// Power, top speed and upgrades, in three columns.
  ///
  /// IntrinsicHeight so the rules between them run the full height of
  /// the tallest column at any text size, rather than to a number
  /// somebody typed.
  Widget _heroStats(ThemeProvider theme) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _HeroStat(
              label: 'POWER',
              value: _statValue(_vehicle?['vehicle_bhp']),
              unit: 'bhp',
              accent: theme.primaryColor,
            ),
          ),
          _heroDivider(),
          Expanded(
            child: _HeroStat(
              label: 'TOP SPEED',
              value: _statValue(_vehicle?['vehicle_top_speed']),
              unit: 'mph',
              accent: theme.primaryColor,
            ),
          ),
          _heroDivider(),
          Expanded(
            child: _HeroStat(
              label: 'UPGRADES',
              value: '${_mods.length}',
              unit: 'fitted',
              accent: theme.primaryColor,
            ),
          ),
        ],
      ),
    );
  }

  Widget _heroDivider() => Container(
    width: 1,
    // 14, not 4. At 4 the rule sat almost against TOP SPEED's T and
    // UPGRADES' U, which read as the label being clipped rather than as
    // a column boundary. The gap has to be wider than the space inside
    // the words or the eye groups the rule with the text beside it.
    margin: const EdgeInsets.symmetric(horizontal: 14),
    color: Colors.white.withValues(alpha: 0.14),
  );

  /// A stat's number, or an em dash. Zero means "not recorded" on every one
  /// of these fields, so printing it would claim a 0bhp car.
  static String _statValue(dynamic raw) {
    final value = raw is num ? raw : num.tryParse('${raw ?? ''}');

    if (value == null || value == 0) return '—';

    return value == value.roundToDouble() ? '${value.round()}' : '$value';
  }

  /// "Owned since Mar 2019", or "Owned Mar 2019 - Sept 2023" once the
  /// car is a past one. Null when there is no usable date.
  ///
  /// Through OwnedDates so the card and this page cannot disagree; they
  /// each had their own copy, and both said "since" for a car that had
  /// been sold.
  String? get _ownedSince => OwnedDates.label(
    ownedSince: _vehicle?['owned_since'],
    ownedUntil: _vehicle?['owned_until'],
    primaryCar: _vehicle?['primary_car'],
  );

  /// What the car has done, and when that was read.
  ///
  /// THE DATE IS NOT OPTIONAL. An undated mileage ages into a claim:
  /// "45,000 miles" is a fact the day it is read and a guess two years
  /// later, and this page is the one place somebody would quote it
  /// from. Null when there is no reading, which is most vehicles until
  /// somebody fills it in.
  String? get _mileageLabel {
    final miles = int.tryParse('${_vehicle?['mileage'] ?? ''}') ?? 0;

    if (miles <= 0) return null;

    final reading = '${NumberFormat.decimalPattern().format(miles)} miles';
    final taken = DateTime.tryParse(
      '${_vehicle?['mileage_date'] ?? ''}'.trim(),
    );

    if (taken == null) return reading;

    // Only said when the reading is not from this year. On a figure
    // somebody entered last week the date is noise; on one from three
    // MOTs ago it is the whole point.
    if (taken.year == DateTime.now().year) return reading;

    return '$reading in ${DateFormat('MMM y').format(taken)}';
  }

  /// The line under the vehicle's name.
  String? get _heroSubtitle {
    final parts = [
      if (_ownedSince != null) _ownedSince!,
      if (_mileageLabel != null) _mileageLabel!,
    ];

    return parts.isEmpty ? null : parts.join('  \u00b7  ');
  }

  /// The block under the gallery on the public page: the heart with its
  /// count, and Follow taking the rest of the row — the two things a
  /// visitor can do about somebody else's car, which are to say they
  /// like it and to follow the person who built it.
  ///
  /// Signed out, or on a vehicle with no usable owner id, Follow would
  /// have nobody to follow, so the like button goes back to being the
  /// whole row.
  ///
  /// The owner never sees this on their own view — their panel is
  /// [_buildOwnerPanel]. They do see it in the public preview, minus
  /// Follow: the only person it could follow there is themselves.
  Widget _buildActionBlock(ThemeProvider theme) {
    final signedIn =
        Provider.of<UserProvider>(context, listen: false).user?.id != null;

    if (!signedIn || _ownerId == null || _publicPreview) {
      return _buildLikeButton(theme);
    }

    return LayoutBuilder(
      builder: (context, constraints) => Row(
        children: [
          // Capped rather than left to its own width. The heart takes
          // the width of the number inside it, and on a 320pt phone at
          // the largest text setting a five-figure count would leave
          // Follow with a sliver - this keeps the wide button wide and
          // shortens the count instead.
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: constraints.maxWidth * 0.42),
            child: _buildLikeButton(theme, compact: true),
          ),
          const SizedBox(width: 10),
          Expanded(child: _buildFollowButton(theme)),
        ],
      ),
    );
  }

  /// Edit and Public — the owner's row.
  ///
  /// Add photo has left it too: the camera on the cover photograph
  /// does that, and does it where somebody can see what they are
  /// replacing.
  ///
  /// Upgrades and Reminders have left it: each has a section of its own
  /// below, with what is actually due or fitted on it rather than a
  /// button that only says the words. The overdue dot went with them —
  /// the reminders card itself shows how late a thing is now, in red,
  /// which is the warning that dot was standing in for.
  Widget _buildOwnerActions(ThemeProvider theme) {
    return Row(
      children: [
        Expanded(
          child: _VehicleAction(
            icon: Icons.edit_outlined,
            label: 'Edit',
            accent: theme.primaryColor,
            onTap: _openEditor,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _VehicleAction(
            icon: Icons.visibility_outlined,
            label: 'Public',
            accent: theme.primaryColor,
            onTap: () => setState(() => _publicPreview = true),
          ),
        ),
      ],
    );
  }

  // ── The owner's panel ──────────────────────────────────────────────

  /// Everything below the hero on the owner's own view: what is due,
  /// the four places their car's record lives, their three tools, and
  /// what is still missing.
  ///
  /// The tabs are not here. They are what Public shows, because they
  /// are the public page - a grid of posts and a list of upgrades is
  /// what a visitor came for, and the owner's own questions are
  /// "what's due" and "what's left to fill in".
  Widget _buildOwnerPanel(ThemeProvider theme) {
    final items = _profileItems();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The reminder card sits across the seam: the hero's black
        // behind its top half, the white panel's rounded corner behind
        // its bottom. Two Expanded halves behind the card rather than
        // a measured offset, so it lands on the join at any text size
        // and whichever of the two states it is in.
        Stack(
          children: [
            Positioned.fill(
              // stretch, and it is not a detail. A Column's default
              // cross alignment is centre, and neither half below has
              // a child to be as wide as - so both collapsed to zero
              // width and painted nothing at all. The card then sat
              // on the page's own white, which reads as the card
              // being stacked under the header rather than laid
              // across the join.
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 3 to 7: the card hangs a third of itself over the
                  // black and the rest over the white, which is where
                  // the design puts the join.
                  const Expanded(
                    flex: 3,
                    child: ColoredBox(
                      key: ValueKey('owner-seam-black'),
                      color: _pageBlack,
                    ),
                  ),
                  Expanded(
                    flex: 7,
                    child: Container(
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.vertical(
                          top: Radius.circular(26),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: _buildReminderCard(theme),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Under the reminder card, because it is about the same
              // thing: the card says what is due, and this says two of
              // the dates are missing and offers to find them.
              if (_dvlaPromptWanted) ...[
                _buildDvlaPrompt(theme),
                const SizedBox(height: 12),
              ],
              _buildOwnerTiles(theme),
              const SizedBox(height: 12),
              _buildOwnerActions(theme),

              // Gone entirely once all six are ticked, rather than
              // sitting there saying so. A finished checklist is a
              // permanent reminder of a job already done.
              if (items.any((i) => !i.done)) ...[
                const SizedBox(height: 12),
                _buildProfileChecklist(theme, items),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// Whose car it is, and the two things a visitor can do about it.
  ///
  /// The same seam as the owner's reminder card - black above, the
  /// white panel's rounded corner below - because it is the same join
  /// and the card is what covers it. What sits on it differs: the
  /// owner gets what is due, a visitor gets who to follow.
  Widget _buildPublicPanel(ThemeProvider theme) {
    return Stack(
      children: [
        Positioned.fill(
          // stretch for the same reason as the owner's: a Column's
          // default cross alignment is centre, and a ColoredBox with
          // no child collapses to nothing at all.
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Expanded(
                flex: 3,
                child: ColoredBox(
                  key: ValueKey('public-seam-black'),
                  color: _pageBlack,
                ),
              ),
              Expanded(
                flex: 7,
                child: Container(
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.vertical(
                      top: Radius.circular(26),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _buildOwnerCard(theme),
        ),
      ],
    );
  }

  /// Whose car it is, and what to do about it.
  ///
  /// [subtitle] is what sits under the handle and [actions] what sits
  /// under the row; the dream page passes both, because the card is
  /// the same card and only its two bottom halves differ.
  Widget _buildOwnerCard(
    ThemeProvider theme, {
    String subtitle = 'Owner',
    Widget? actions,
  }) {
    final owner = _vehicle?['owner'];
    final handle = owner is Map ? '${owner['username'] ?? ''}'.trim() : '';
    // 'profile_image' FIRST, because that is the key get_garage_by_id
    // actually sends. This read 'avatar' alone, which that endpoint has
    // never returned - so every owner on every vehicle page drew the
    // fallback, including the ones with a photograph. Both are read
    // because the two spellings are both live across the API (see
    // gallery_tag.dart, which does the same), and a block arriving
    // under the other one should still draw a face.
    final avatar = owner is Map
        ? '${owner['profile_image'] ?? owner['avatar'] ?? ''}'.trim()
        : '';

    return Container(
      key: const ValueKey('public-owner-card'),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1F000000),
            blurRadius: 22,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            onTap: _openOwnerProfile,
            // The whole row, not just the handle: a 44pt avatar and a
            // chevron either side of a word are both pointing at the
            // same place, and only the word being tappable is the kind
            // of thing nobody finds twice.
            behavior: HitTestBehavior.opaque,
            child: Row(
              children: [
                ProfileAvatar(imageUrl: avatar, radius: 23),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        handle.isEmpty ? 'Owner' : '@$handle',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: _pageBlack,
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (handle.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: const TextStyle(
                            color: _mutedText,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const Icon(
                  Icons.chevron_right_rounded,
                  color: Color(0xFFBDBDBD),
                  size: 26,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          actions ?? _buildActionBlock(theme),
        ],
      ),
    );
  }

  /// One tab's label, with what is in it beside the word.
  ///
  /// The count is the reason to open a tab, and it is the one thing
  /// the word does not say. Grey whether or not the tab is selected:
  /// it is a figure, not part of the title.
  Tab _countTab(String label, int? count) {
    return Tab(
      // Scaled down rather than ellipsised: "Upgrades 3" is wider than
      // half a 320pt phone at the largest text size, and "Upgrad... 3"
      // is a worse answer than the same label a point smaller.
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // No style: the TabBar's own labelStyle is what makes the
            // selected one black and the rest grey, and setting one here
            // would take that away.
            Text(label),
            if (count != null) ...[
              const SizedBox(width: 7),
              Text(
                '$count',
                style: const TextStyle(
                  color: Color(0xFF9A9A9A),
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// The four places this car's record lives, two to a row.
  ///
  /// Each says what is in it, not what it is: "3 fitted" and "4 saved"
  /// are the reason to open one, and a grid of four nouns is a menu
  /// nobody reads twice.
  ///
  /// IntrinsicHeight rather than a grid with a stated cell height: the
  /// subtitle wraps at a large text size, and a number somebody typed
  /// for the height is four points short of the truth exactly then.
  Widget _buildOwnerTiles(ThemeProvider theme) {
    final due = _openReminderRows.length;
    final docs = _documentCount;

    return Column(
      children: [
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _OwnerTile(
                  icon: Icons.notifications_none_rounded,
                  label: 'Reminders',
                  value: due == 0
                      ? 'None yet'
                      : due == 1
                      ? '1 upcoming'
                      : '$due upcoming',
                  accent: theme.primaryColor,
                  onTap: _openReminders,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _OwnerTile(
                  icon: Icons.build_outlined,
                  label: 'Upgrades',
                  value: _mods.isEmpty ? 'None yet' : '${_mods.length} fitted',
                  accent: theme.primaryColor,
                  onTap: _mods.isEmpty ? _openAddUpgrade : _openUpgrades,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _OwnerTile(
                  icon: Icons.description_outlined,
                  label: 'Documents',
                  // Null is "not fetched", which is not "none": a
                  // count of zero against somebody's insurance
                  // certificate is the one wrong thing this can say.
                  value: docs == null
                      ? 'Private to you'
                      : docs == 0
                      ? 'None yet'
                      : '$docs saved',
                  accent: theme.primaryColor,
                  onTap: _openDocuments,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _OwnerTile(
                  icon: Icons.photo_library_outlined,
                  label: 'Photos',
                  value: _photos.isEmpty
                      ? 'None yet'
                      : _photos.length == 1
                      ? '1 added'
                      : '${_photos.length} added',
                  accent: theme.primaryColor,
                  onTap: _openPhotos,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// The strip along the bottom while the owner is previewing.
  ///
  /// At the bottom, not the top: the hero runs under the status bar and
  /// a banner over it would cover the photograph the preview exists to
  /// show. It is also the only thing on screen saying this is a preview,
  /// so it stays put rather than scrolling away.
  Widget _buildPreviewBar(ThemeProvider theme) {
    return SafeArea(
      top: false,
      child: Container(
        height: 62,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: const BoxDecoration(
          color: _pageBlack,
          border: Border(top: BorderSide(color: Color(0xFF242424))),
        ),
        child: Row(
          children: [
            const Icon(
              Icons.visibility_outlined,
              size: 18,
              color: Color(0xFF9E9E9E),
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'This is what everyone else sees',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFFBFBFBF),
                ),
              ),
            ),
            const SizedBox(width: 10),
            TextButton(
              onPressed: _leavePreview,
              style: TextButton.styleFrom(
                foregroundColor: theme.primaryColor,
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              child: const Text(
                'Done',
                style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Back to the owner's own view, with the tabs put back to the first
  /// one so the next preview does not open halfway along.
  void _leavePreview() {
    if (!_publicPreview) return;

    _tabController.index = 0;
    setState(() => _publicPreview = false);
  }

  // ── Reminders ──────────────────────────────────────────────────────

  /// Outstanding reminders, soonest first.
  ///
  /// Done ones are kept by the server rather than deleted, so they are
  /// filtered here — the same rule the reminders screen applies, via
  /// the same shared predicate.
  List<Map<String, dynamic>> get _openReminderRows {
    final rows = _reminders.where(ReminderApiService.isOutstanding).toList();

    rows.sort((a, b) {
      final x = _reminderDate(a);
      final y = _reminderDate(b);

      if (x == null) return 1;
      if (y == null) return -1;

      return x.compareTo(y);
    });

    return rows;
  }

  static DateTime? _reminderDate(Map<String, dynamic> r) =>
      DateTime.tryParse((r['reminder_date'] ?? '').toString());

  /// Whole days from today to the due date. Negative is overdue.
  ///
  /// Both ends flattened to midnight first: subtracting two DateTimes
  /// truncates, so something due tomorrow afternoon measured from this
  /// morning comes out as 0 — "due today" for something that is not.
  static int _daysUntil(DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    return DateTime(date.year, date.month, date.day).difference(today).inDays;
  }

  /// Is this car missing a date the DVLA could fill in?
  ///
  /// All four have to be true: it is a British-registered car, we know
  /// its plate, and at least one of its MOT and tax reminders is not
  /// there. A car with both already in needs no prompt, and a car
  /// somewhere the DVLA has never heard of must not be offered one.
  ///
  /// Matched on the same words ReminderTerms matches on, because
  /// reminder_type is free text: a car whose MOT reminder is stored as
  /// "Inspection" has one, and must not be offered a second.
  bool get _dvlaPromptWanted {
    if (!_terms.uk) return false;
    if (_isDream) return false;

    final reg = '${_vehicle?['registration'] ?? ''}'.trim();
    if (reg.isEmpty) return false;

    var hasMot = false;
    var hasTax = false;

    for (final r in _reminders) {
      final type = '${r['reminder_type'] ?? ''}';

      if (ReminderTerms.isInspection(type)) hasMot = true;
      if (ReminderTerms.isTax(type)) hasTax = true;
    }

    return !hasMot || !hasTax;
  }

  /// Fill the two dates in from DVLA records.
  ///
  /// Every refusal comes back from the server as a sentence rather
  /// than an error -- no key, not a British plate, no record of it --
  /// so there is one path here and the toast says whichever happened.
  Future<void> _fillFromDvla() async {
    if (_fillingDvla) return;

    setState(() => _fillingDvla = true);

    final result = await ReminderApiService.fillFromDvla(widget.garageId);

    if (!mounted) return;

    setState(() {
      _fillingDvla = false;

      // The server sends the vehicle's reminders back with the answer,
      // so the card and the checklist redraw without a second request.
      if (result.ok && result.reminders.isNotEmpty) {
        _reminders = result.reminders
            .whereType<Map>()
            .map((r) => Map<String, dynamic>.from(r))
            .toList();
      }
    });

    _toast(result.message);
  }

  /// The box that offers to look the two dates up.
  ///
  /// Quiet rather than gold: the card above it is the one that costs
  /// money if it is ignored, and this is an offer to save typing. It
  /// disappears the moment both dates are in, by its own condition and
  /// not by being dismissed -- there is nothing to dismiss once the
  /// job it describes is done.
  Widget _buildDvlaPrompt(ThemeProvider theme) {
    return Container(
      key: const ValueKey('dvla-prompt'),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: _lightHairline),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: theme.primaryColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              Icons.event_available_rounded,
              size: 20,
              color: theme.primaryColor,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Add your MOT and tax dates',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF111111),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'We can read them from DVLA records.',
                  style: TextStyle(
                    fontSize: 12,
                    color: Colors.black.withValues(alpha: 0.55),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            height: 34,
            child: TextButton(
              onPressed: _fillingDvla ? null : _fillFromDvla,
              style: TextButton.styleFrom(
                backgroundColor: theme.primaryColor,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: _fillingDvla
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.black,
                      ),
                    )
                  : const Text(
                      'Add',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  /// What is due next, or an invitation to say what is.
  ///
  /// Gold and first, because it is the one thing on this page that is
  /// about to cost somebody money if they miss it. Nothing due is a
  /// card too, not a gap - a vehicle with no reminders is the one most
  /// in need of being told it could have some.
  Widget _buildReminderCard(ThemeProvider theme) {
    final next = _openReminderRows.isEmpty ? null : _openReminderRows.first;

    return Container(
      key: const ValueKey('owner-reminder-card'),
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
      decoration: BoxDecoration(
        color: theme.primaryColor,
        borderRadius: BorderRadius.circular(24),
        // Lifted off both backgrounds. Half of this card is gold on
        // black and half is gold on white, and without a shadow the
        // white half has no edge at all - which is the other half of
        // why it read as stacked rather than laid over the join.
        boxShadow: const [
          BoxShadow(
            color: Color(0x1F000000),
            blurRadius: 22,
            offset: Offset(0, 10),
          ),
        ],
      ),
      child: next == null ? _reminderInvite(theme) : _reminderDue(theme, next),
    );
  }

  Widget _reminderInvite(ThemeProvider theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              width: 52,
              height: 52,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: _pageBlack,
                borderRadius: BorderRadius.circular(16),
              ),
              child: const Icon(
                Icons.notifications_none_rounded,
                color: Colors.white,
                size: 26,
              ),
            ),
            const SizedBox(width: 14),
            const Expanded(
              child: DlHeading(
                'No reminders yet',
                fontSize: 26,
                color: _pageBlack,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          // Through the local words, so this does not tell somebody in
          // Germany to add their MOT.
          'Add your ${_terms.inspection}, ${_terms.tax}, insurance or '
          "service date and we'll remind you before it's due.",
          style: const TextStyle(
            fontSize: 15,
            height: 1.35,
            fontWeight: FontWeight.w600,
            color: _pageBlack,
          ),
        ),
        const SizedBox(height: 16),
        _ReminderButton(
          label: 'Add a reminder',
          icon: Icons.add_rounded,
          filled: true,
          accent: theme.primaryColor,
          onTap: _openAddReminder,
        ),
      ],
    );
  }

  Widget _reminderDue(ThemeProvider theme, Map<String, dynamic> next) {
    final date = _reminderDate(next);
    final days = date == null ? 0 : _daysUntil(date);
    final late = days < 0;

    // Through the local word: a reminder stored as "MOT" years ago
    // still reads as the inspection to somebody now living abroad.
    final type = _terms.label((next['reminder_type'] ?? 'Reminder').toString());

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DlHeading(
                    late ? 'OVERDUE' : 'NEXT REMINDER',
                    fontSize: 12,
                    letterSpacing: 1.1,
                    color: late
                        ? const Color(0xFF8B1F17)
                        : _pageBlack.withValues(alpha: 0.55),
                  ),
                  const SizedBox(height: 3),
                  DlHeading(
                    '$type due',
                    fontSize: 26,
                    color: _pageBlack,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (date != null) ...[
                    const SizedBox(height: 3),
                    Text(
                      DateFormat('EEE d MMM yyyy').format(date),
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: _pageBlack.withValues(alpha: 0.6),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            // NOT Flexible beside the Expanded above it. Two flex
            // children share the row's free space by their flex
            // factors, so a Flexible here took half the card and let
            // the count sit in the middle of its own half - which is
            // why this block did not line up with the card's edge. A
            // plain child is laid out first, at its own width, and
            // Expanded takes whatever is left.
            //
            // Capped, so a four-figure count cannot starve the title,
            // and scaleDown inside that so it shrinks rather than
            // wraps.
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 130),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.topRight,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      // "Today" on its own: the number and the unit
                      // are two lines, and on the day itself that
                      // would read "0 / days left".
                      days == 0 ? 'Today' : '${days.abs()}',
                      style: TextStyle(
                        fontSize: days == 0 ? 30 : 44,
                        height: 1,
                        fontWeight: FontWeight.w900,
                        color: late ? const Color(0xFF8B1F17) : _pageBlack,
                      ),
                    ),
                    if (days != 0)
                      Text(
                        _dayUnit(days),
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: _pageBlack.withValues(alpha: 0.6),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            // Three to two. Marking it done is what somebody opened
            // the page to do; Details is where they go when the date
            // itself is wrong.
            Expanded(
              flex: 3,
              child: _ReminderButton(
                label: _reminderBusy ? 'Saving' : 'Mark as done',
                icon: Icons.check_rounded,
                filled: true,
                accent: theme.primaryColor,
                busy: _reminderBusy,
                onTap: () => _markReminderDone(next),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: _ReminderButton(
                label: 'Details',
                filled: false,
                accent: theme.primaryColor,
                onTap: _openReminders,
              ),
            ),
          ],
        ),
      ],
    );
  }

  static String _dayUnit(int days) {
    final n = days.abs();

    if (days < 0) return n == 1 ? 'day late' : 'days late';

    return n == 1 ? 'day' : 'days';
  }

  /// Tick the next reminder off.
  ///
  /// What happens after is the server's decision — a repeating one moves
  /// on a year and stays in the list, a one-off is put away — so this
  /// refetches rather than editing the row it has.
  Future<void> _markReminderDone(Map<String, dynamic> reminder) async {
    if (_reminderBusy) return;

    final id = '${reminder['id'] ?? ''}'.trim();
    if (id.isEmpty) return;

    setState(() => _reminderBusy = true);

    try {
      final repeated = await ReminderApiService.markDone(id);
      if (!mounted) return;

      if (repeated == null) {
        _toast('Marking done is not available yet.');
      } else {
        _toast(repeated ? 'Done. Moved on a year.' : 'Done.');
      }
    } catch (e) {
      if (mounted) _toast('Could not mark it done.');
    } finally {
      if (mounted) setState(() => _reminderBusy = false);
    }

    await _loadReminderBadge();
  }

  Future<void> _openAddReminder() async {
    final result = await NavigationHelper.navigateTo(
      context,
      AddReminderScreen(garageId: widget.garageId),
    );

    if (result != null) await _loadReminderBadge();
  }

  // ── Upgrades ───────────────────────────────────────────────────────

  Future<void> _openAddUpgrade() async {
    final result = await NavigationHelper.navigateTo(
      context,
      AddModificationScreen(garageId: widget.garageId),
    );

    if (result != null) _loadVehicle();
  }

  // ── Finish your profile ────────────────────────────────────────────

  /// How many cover photographs a vehicle should have before the
  /// gallery stops looking half-filled.
  static const int _wantedPhotos = 4;

  /// All six, outstanding ones first, each knowing whether it is done.
  ///
  /// Every item carries two labels, because one does not survive being
  /// ticked: "Add 3 more cover photos" with a tick against it is a
  /// stale number, not a record of what was added. The done wording is
  /// what the thing IS once it is there.
  ///
  /// Six is fixed — the progress line says "n of 6" — so an item that
  /// is satisfied stays on the list rather than leaving it.
  List<_TodoItem> _profileItems() {
    final photos = _photos.length;
    final noPhoto = _mods
        .where((m) => '${(m as Map)['image'] ?? ''}'.trim().isEmpty)
        .length;

    final items = <_TodoItem>[
      _TodoItem(
        done: photos >= _wantedPhotos,
        todo: photos == _wantedPhotos - 1
            ? 'Add 1 more cover photo'
            : 'Add ${_wantedPhotos - photos} more cover photos',
        doneLabel: '$photos cover photos',
        onTap: _addGalleryPhotos,
      ),
      // One slot, two ways to be unfinished. A car with no upgrades at
      // all has not satisfied this by having no unphotographed ones —
      // without the first branch an empty vehicle counted a point for
      // a job it had not started.
      _TodoItem(
        done: _mods.isNotEmpty && noPhoto == 0,
        todo: _mods.isEmpty
            ? 'Add your first upgrade'
            : noPhoto == 1
            ? 'Add a photo to 1 upgrade'
            : 'Add photos to $noPhoto upgrades',
        doneLabel: 'Every upgrade has a photo',
        onTap: _mods.isEmpty ? _openAddUpgrade : _openUpgrades,
      ),
      _TodoItem(
        done: _openReminderRows.isNotEmpty,
        todo: 'Add a reminder',
        doneLabel: 'Reminders set',
        onTap: _openReminderRows.isEmpty ? _openAddReminder : _openReminders,
      ),
      _TodoItem(
        done: _statValue(_vehicle?['vehicle_bhp']) != '—',
        todo: 'Add your power figure',
        doneLabel: '${_statValue(_vehicle?['vehicle_bhp'])} bhp',
        onTap: _openEditor,
      ),
      _TodoItem(
        done: _statValue(_vehicle?['vehicle_top_speed']) != '—',
        todo: 'Add your top speed',
        doneLabel: '${_statValue(_vehicle?['vehicle_top_speed'])} mph',
        onTap: _openEditor,
      ),
      _TodoItem(
        done: '${_vehicle?['owned_since'] ?? ''}'.trim().isNotEmpty,
        todo: 'Add when you got it',
        doneLabel: _ownedSince ?? 'Owned since recorded',
        onTap: _openEditor,
      ),
    ];

    // What is left first, what is done underneath it. The section is
    // called Finish your profile, so the next thing to do belongs at
    // the top — but the ticked ones stay visible, because a checklist
    // that only ever shows the shortfall never shows progress.
    return [...items.where((i) => !i.done), ...items.where((i) => i.done)];
  }

  /// Finish your profile: one line, opened when it is asked for.
  ///
  /// Shut, it is a heading, a count and a bar - which is the whole of
  /// what somebody wants on a visit where they are not going to do any
  /// of it. Open, it is all six with the outstanding ones first, so
  /// the ticked ones show progress rather than only the shortfall.
  Widget _buildProfileChecklist(ThemeProvider theme, List<_TodoItem> items) {
    final total = items.length;
    final done = items.where((i) => i.done).length;

    return Container(
      padding: const EdgeInsets.fromLTRB(18, 14, 14, 14),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: _lightHairline),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // The whole line is the switch, not the chevron alone: a
          // tappable arrow beside untappable words is a target nobody
          // finds.
          InkWell(
            onTap: () => setState(() => _checklistOpen = !_checklistOpen),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 2),
              // Both halves Flexible, not one and a Spacer. At a 1.6
              // text scale on a 320pt phone "Finish your profile" and
              // "3 of 6 done" together are wider than the card, and a
              // Spacer gives the fixed half all the width it asks for.
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Flexible(
                    child: Text(
                      'Finish your profile',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w800,
                        color: _pageBlack,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      '$done of $total done',
                      textAlign: TextAlign.right,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        color: _mutedText,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  // One chevron, turned. Shut it points the way a row
                  // that opens something points; a quarter turn is
                  // what says it is already open, and the two are the
                  // same arrow so nothing swaps under the finger.
                  AnimatedRotation(
                    turns: _checklistOpen ? 0.25 : 0,
                    duration: const Duration(milliseconds: 160),
                    child: const Icon(
                      Icons.chevron_right_rounded,
                      size: 22,
                      color: _mutedText,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: done / total,
              minHeight: 6,
              backgroundColor: const Color(0xFFEDEDED),
              valueColor: AlwaysStoppedAnimation<Color>(theme.primaryColor),
            ),
          ),
          if (_checklistOpen)
            for (var i = 0; i < items.length; i++)
              InkWell(
                onTap: items[i].onTap,
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  decoration: BoxDecoration(
                    border: i == 0
                        ? null
                        : const Border(
                            top: BorderSide(color: Color(0xFFEDEDED)),
                          ),
                  ),
                  child: Row(
                    children: [
                      // Filled and ticked, or an empty ring. The tick
                      // is what carries the state, not the colour
                      // alone - gold against grey is the kind of
                      // difference that disappears for somebody who
                      // cannot see it.
                      Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: items[i].done
                              ? theme.primaryColor
                              : Colors.transparent,
                          border: Border.all(
                            color: items[i].done
                                ? theme.primaryColor
                                : const Color(0xFFD4D4D4),
                            width: 1.6,
                          ),
                        ),
                        child: items[i].done
                            ? const Icon(
                                Icons.check_rounded,
                                size: 14,
                                color: Colors.white,
                              )
                            : null,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          items[i].label,
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: items[i].done
                                ? FontWeight.w600
                                : FontWeight.w700,
                            color: items[i].done ? _mutedText : _pageBlack,
                          ),
                        ),
                      ),
                      // Only on what is still to do. A chevron on a
                      // finished line reads as another job.
                      if (!items[i].done)
                        const Icon(
                          Icons.chevron_right_rounded,
                          color: _mutedText,
                          size: 22,
                        ),
                    ],
                  ),
                ),
              ),
        ],
      ),
    );
  }

  String formatDate(String dateStr) {
    try {
      final date = DateTime.parse(dateStr);
      return '${date.day}/${date.month}/${date.year}';
    } catch (e) {
      return dateStr; // Return original if parsing fails
    }
  }

  // Call this inside _loadVehicle() after loading reminders,
  // OR as a separate lightweight fetch
  Future<void> _loadReminderBadge() async {
    final user = Provider.of<UserProvider>(context, listen: false).user;
    if (user == null) return;

    try {
      final reminders = await ReminderApiService.fetchReminders(
        widget.garageId,
      );

      if (!mounted) return;
      setState(() => _reminders = reminders);

      final today = DateTime.now();

      final count = reminders.where((r) {
        // A reminder that has been marked done is not due, however
        // close its date is.
        if (!ReminderApiService.isOutstanding(r)) return false;

        final date = DateTime.tryParse(r['reminder_date'] ?? '');
        if (date == null) return false;
        final daysUntil = date.difference(today).inDays;
        // Badge if overdue OR due within 8 days and notif not yet sent
        return daysUntil <= 8;
      }).length;

      if (!mounted) return;
      setState(() => _overdueOrDueCount = count);
    } catch (_) {
      // Badge is non-critical — fail silently
    }
  }

  /// Opens the profile of whoever owns this vehicle.
  ///
  /// The id comes off the vehicle row, not the owner block: the API builds
  /// that block from name, handle and avatar and never puts an id in it, so
  /// reading one from there would always be null and every tap would open
  /// nothing.
  /// The roads this car has been driven on, in full.
  ///
  /// A page rather than a tab: the list is already loaded, so this
  /// costs nothing to open and cannot disagree with the strip that
  /// opened it.
  void _openRoads() {
    final theme = Provider.of<ThemeProvider>(context, listen: false);

    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          backgroundColor: Colors.white,
          appBar: AppBar(
            backgroundColor: Colors.white,
            surfaceTintColor: Colors.white,
            elevation: 0,
            scrolledUnderElevation: 0,
            foregroundColor: _pageBlack,
            title: const Text(
              'Roads',
              style: TextStyle(
                color: _pageBlack,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          body: VehicleRoadsList(roads: _roads, accent: theme.primaryColor),
        ),
      ),
    );
  }

  void _openOwnerProfile() {
    final owner = _vehicle?['owner'];
    if (owner is! Map) return;

    final userId = int.tryParse('${_vehicle?['owner_id'] ?? ''}');
    final username = '${owner['username'] ?? ''}'.trim();

    // The profile screen can find somebody by either, so one is enough.
    if (userId == null && username.isEmpty) return;

    Navigator.pushNamed(
      context,
      AppRoutes.viewProfile,
      arguments: {'userId': userId, 'username': username},
    );
  }

  @override
  Widget build(BuildContext context) {
    // The page is black from the status bar down, so the clock and the
    // signal bars have to be drawn light or they vanish into it.
    //
    // AnnotatedRegion rather than setting it imperatively: it is scoped to
    // this route and puts the previous style back on the way out, so the
    // white screens behind this one do not inherit a white clock.
    //
    // Both platforms, opposite senses. iOS asks what the BACKGROUND is
    // (dark), Android asks what the ICONS should be (light); setting one
    // and not the other is the usual way this ends up right on one
    // platform and invisible on the other.
    // The loaded page puts a black hero under the clock and wants light
    // icons. The loading and not-found states are white and want dark
    // ones — annotating light for all three left the clock invisible
    // for as long as the vehicle took to arrive.
    final heroOnScreen = !(_loading && !_isFromCache) && _vehicle != null;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: heroOnScreen
            ? Brightness.light
            : Brightness.dark,
        statusBarBrightness: heroOnScreen ? Brightness.dark : Brightness.light,
      ),
      // Back means "leave the preview" while one is open — the arrow on
      // the photograph, the Android button and the iOS swipe alike.
      // Catching it here rather than only on the arrow is what stops the
      // swipe from closing the vehicle entirely from a preview, which is
      // not what the gesture looked like it would do.
      child: PopScope(
        canPop: !(_isOwner && _publicPreview),
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _leavePreview();
        },
        child: _buildPage(context),
      ),
    );
  }

  Widget _buildPage(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    if (_loading && !_isFromCache) {
      return Scaffold(
        backgroundColor: Colors.white,
        appBar: AppBar(
          backgroundColor: Colors.white,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios, color: Color(0xFF111111)),
            onPressed: () => Navigator.pop(context),
          ),
          actions: [
            if (isVehiclePublisher())
              IconButton(
                icon: Icon(
                  Icons.notifications_outlined,
                  color: theme.primaryColor,
                ),
                onPressed: () async {
                  final result = await Navigator.of(context).push(
                    PageRouteBuilder(
                      pageBuilder: (context, animation, secondaryAnimation) =>
                          RemindersScreen(garageId: widget.garageId),
                      transitionsBuilder:
                          (context, animation, secondaryAnimation, child) {
                            return SlideTransition(
                              position:
                                  Tween<Offset>(
                                    begin: const Offset(1.0, 0.0),
                                    end: Offset.zero,
                                  ).animate(
                                    CurvedAnimation(
                                      parent: animation,
                                      curve: Curves.easeOutCubic,
                                    ),
                                  ),
                              child: child,
                            );
                          },
                      transitionDuration: const Duration(milliseconds: 300),
                    ),
                  );

                  if (result != null) _loadVehicle();
                },
              ),
          ],
        ),
        body: _buildSkeleton(),
      );
    }

    if (_vehicle == null) {
      return Scaffold(
        backgroundColor: Colors.white,
        appBar: AppBar(
          backgroundColor: Colors.white,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios, color: Color(0xFF111111)),
            onPressed: () => Navigator.pop(context),
          ),
        ),
        body: const Center(
          child: Text('Vehicle not found', style: TextStyle(color: _mutedText)),
        ),
      );
    }

    final coverPhoto = _vehicle!['cover_photo'];
    final hasCoverPhoto = coverPhoto != null && coverPhoto.isNotEmpty;

    return Scaffold(
      // White below the hero. The all-black read as a different app
      // from every other screen; the black is the hero's, not the
      // page's.
      backgroundColor: Colors.white,
      // No app bar. The photograph is the page's identity, and a white bar
      // with a logo on it above a full-bleed cover is two headers arguing.
      // Back and share float on the image instead.
      //
      // The reminders bell that used to live up here has gone: reminders
      // are one of the three buttons below now. Its overdue badge was the
      // only warning anybody got, so see the note on _buildVehicleActions.
      extendBodyBehindAppBar: true,
      // The owner's own view: the hero, then what is due, what is
      // fitted and what is missing. No tabs — those ARE the public
      // page, and Public is how the owner gets to them.
      //
      // A plain scroll view rather than the NestedScrollView below,
      // because nothing here is a tab body: NestedScrollView exists to
      // hand one scroll position to several of them.
      bottomNavigationBar: _isOwner && _publicPreview
          ? _buildPreviewBar(theme)
          : null,
      body: _isDream
          ? _buildDreamBody(theme, coverPhoto, hasCoverPhoto)
          : _ownerTools
          ? RefreshIndicator(
              color: theme.primaryColor,
              onRefresh: _refreshOwnerView,
              child: SingleChildScrollView(
                // Always scrollable, or a short page - a car with
                // nothing on it yet - has no overscroll to pull on and
                // the gesture does nothing.
                physics: const AlwaysScrollableScrollPhysics(),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildCompactHero(theme, owner: true),
                    _buildOwnerPanel(theme),
                  ],
                ),
              ),
            )
          : NestedScrollView(
              headerSliverBuilder: (context, innerBoxIsScrolled) {
                return [
                  SliverToBoxAdapter(
                    child: _buildCompactHero(theme, owner: false),
                  ),

                  SliverToBoxAdapter(
                    child: Column(
                      children: [
                        _buildPublicPanel(theme),
                        // The two most recent, as a hook rather than a
                        // list. A car with thirty roads against it would
                        // push everything else off the page, and the
                        // question up here is "does this car get driven",
                        // not "where" — the tab answers that.
                        //
                        // Draws nothing when there are none, so a vehicle
                        // that has never had a road recorded looks exactly
                        // as it did.
                        VehicleRoadsPreview(
                          roads: _roads,
                          accent: theme.primaryColor,
                          onSeeAll: _roads.isEmpty ? null : _openRoads,
                        ),

                        const SizedBox(height: 18),
                        // Tabs
                        Container(
                          color: Colors.white,
                          child: TabBar(
                            controller: _tabController,
                            labelColor: const Color(0xFF111111),
                            unselectedLabelColor: Colors.grey.shade500,
                            // The rule the design draws under the row. It
                            // was transparent — hidden deliberately while this
                            // page was black, where a grey line across it
                            // would have read as a seam. On white it is what
                            // separates the tabs from the grid beneath them,
                            // and the gold indicator needs something to sit
                            // on or it floats.
                            dividerColor: const Color(0xFFEDEDED),
                            dividerHeight: 1,
                            indicatorColor: const Color(0xFFD5B56B),
                            // Full tab width, not label width. Material 3
                            // defaults indicatorSize to `label`, so the bar
                            // hugged the word and three tabs of different
                            // lengths gave three different-sized indicators —
                            // which reads as a measurement rather than as a
                            // selection. `tab` is the Material 2 default and
                            // what the design draws.
                            indicatorSize: TabBarIndicatorSize.tab,
                            indicatorWeight: 3,
                            // In step with _tabCount and the TabBarView
                            // below. All three read the same flag.
                            labelStyle: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                            ),
                            unselectedLabelStyle: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                            // Two, and both of them count something.
                            // Posts and Tags are not tabs any more:
                            // everything anybody has photographed of
                            // this car is one grid, which is how a
                            // visitor thinks of it.
                            tabs: [
                              _countTab('Photos', _photoCount),
                              _countTab('Upgrades', _mods.length),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ];
              },
              body: TabBarView(
                controller: _tabController,
                children: [
                  _VehiclePhotosTab(
                    garageId: widget.garageId,
                    isOwner: _ownerTools,
                    vehicleName: _vehicleDisplayName(),
                    // The photograph the page is already showing, so the
                    // composer's banner is recognisably this car.
                    vehicleImage: _galleryImages(
                      coverPhoto ?? '',
                      hasCoverPhoto,
                    ).firstWhere((url) => url.isNotEmpty, orElse: () => ''),
                    gallery: _galleryImages(
                      coverPhoto ?? '',
                      hasCoverPhoto,
                    ).where((url) => url.isNotEmpty).toList(),
                    onOpenGallery: (i) =>
                        _openGalleryAt(i, coverPhoto ?? '', hasCoverPhoto),
                    onCount: (n) {
                      if (mounted && n != _photoCount) {
                        setState(() => _photoCount = n);
                      }
                    },
                  ),
                  VehicleUpgradesTab(
                    // Keyed for the same reason as the grid: three tab bodies
                    // sharing one anonymous PageStorage bucket is what made
                    // swiping between them restore the wrong scroll offset.
                    key: const PageStorageKey<String>('garage-mods'),
                    garageId: widget.garageId,
                    mods: _mods,
                    onModsChanged: _loadVehicle,
                    isOwner: _ownerTools,
                    // For the Fitted to card on an upgrade's own page. A mod
                    // row knows nothing about the car it is on; this screen
                    // has both already.
                    vehicleName: _vehicleName,
                    ownerHandle: '${_vehicle?['owner']?['username'] ?? ''}'
                        .trim(),
                  ),
                ],
              ),
            ),
    );
  }
}

/// Everything anybody has photographed of this car, in one grid.
///
/// ── WHY ONE TAB AND NOT THREE ───────────────────────────────────────
///
/// There were three: the owner's gallery (which used to be the swiped
/// header), Posts, and Tags. They are three different rows in three
/// different tables and exactly one thing to the person looking:
/// pictures of this car. Three tabs made somebody hunt through all of
/// them for a photograph they had already seen.
///
/// Order is oldest idea first: the owner's own photographs, then posts
/// about the car, then posts somebody else tagged it in, then
/// galleries it was recognised in. A tagged tile carries the small
/// gallery mark that TaggedPhotoTile draws, which is what tells the
/// last kind apart.
///
/// ── WHY THIS IS STATEFUL ────────────────────────────────────────────
///
/// It used to be a StatelessWidget that called the API inside build():
///
///     FutureBuilder(future: GarageAPI.getPostsForGarage(...), ...)
///
/// which starts a NEW request on every rebuild. So every setState on
/// the screen above refetched the posts and flashed a spinner over a
/// grid that was already correct — and _toggleLike calls setState
/// twice, once optimistically and once with the server's answer. That
/// is "when I like a car it reloads the posts", in one line.
///
/// Fetched once in initState now, and kept until something actually
/// changes it.
///
/// ── AND WHY IT STAYS ALIVE ──────────────────────────────────────────
///
/// A TabBarView disposes the tab you swipe away from unless the child
/// asks to be kept. Without the keep-alive this reloaded from scratch
/// every time somebody came back to it and lost its scroll position
/// doing so.
class _VehiclePhotosTab extends StatefulWidget {
  const _VehiclePhotosTab({
    required this.garageId,
    this.gallery = const [],
    this.isOwner = false,
    this.vehicleName,
    this.vehicleImage,
    this.onOpenGallery,
    this.onCount,
  });

  final String garageId;

  /// The vehicle's own photographs, already loaded by the screen
  /// above. Passed in rather than fetched again: it has them, and two
  /// requests for one list is how the cover ends up disagreeing with
  /// the grid.
  final List<String> gallery;

  /// Open the full-screen viewer on one of [gallery].
  final void Function(int index)? onOpenGallery;

  /// How many tiles ended up in the grid, for the tab's label.
  final void Function(int count)? onCount;

  /// Whether to offer "Add more photos" under the grid.
  ///
  /// Only the vehicle's owner gets it: it posts against their garage,
  /// so it would be a button that cannot work for anybody else.
  final bool isOwner;

  /// What to call the vehicle in the composer's "POSTING TO" banner.
  final String? vehicleName;

  /// Its cover photograph, for the same banner.
  final String? vehicleImage;

  @override
  State<_VehiclePhotosTab> createState() => _VehiclePhotosTabState();
}

class _VehiclePhotosTabState extends State<_VehiclePhotosTab>
    with AutomaticKeepAliveClientMixin {
  List<dynamic> _posts = const [];

  /// Posts somebody else tagged this car in.
  List<dynamic> _tagged = const [];

  /// Galleries it was recognised in, usually off its registration.
  List<Map<String, dynamic>> _taggedPhotos = const [];

  bool _loading = true;

  /// Whether an upload was in flight the last time we were notified.
  ///
  /// The composer does not wait for the upload — it hands the job to
  /// UploadPostProvider and pops. So returning from it is too early to
  /// find the new post: the request is still going up. Watching this
  /// flag fall back to false is the moment there is actually something
  /// new to fetch, and it means the owner sees their photo arrive
  /// instead of having to pull down to find it.
  bool _wasUploading = false;

  /// The provider we are listening to, held rather than looked up.
  ///
  /// dispose() must detach the listener, and by then this State's
  /// element is deactivated — so any ancestor lookup from it throws
  /// "Looking up a deactivated widget's ancestor is unsafe". That
  /// includes Provider.of with listen: false, which still walks the
  /// tree to find the scope; listen: false only governs whether a
  /// dependency gets registered, not whether the walk happens.
  ///
  /// Captured in didChangeDependencies and detached from the held
  /// reference, which is how view_venue_screen and view_club_screen
  /// already listen to this same provider.
  UploadPostProvider? _uploads;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

    // Re-resolved rather than read once in initState, so that a provider
    // swapped above this widget is followed instead of leaving the
    // listener attached to one nothing writes to any more.
    final uploads = Provider.of<UploadPostProvider>(context, listen: false);

    if (_uploads != uploads) {
      _uploads?.removeListener(_onUploadsChanged);
      _uploads = uploads;
      _wasUploading = uploads.hasActiveUploads;
      uploads.addListener(_onUploadsChanged);
    }
  }

  @override
  void dispose() {
    _uploads?.removeListener(_onUploadsChanged);
    super.dispose();
  }

  void _onUploadsChanged() {
    final uploads = _uploads;
    if (!mounted || uploads == null) return;

    final nowUploading = uploads.hasActiveUploads;

    final finished = _wasUploading && !nowUploading;
    _wasUploading = nowUploading;

    // Only on the falling edge, and only for the owner's own tab. Every
    // notifyListeners during an upload reports progress, and refetching
    // on each one would be the request-per-rebuild problem again in a
    // different costume.
    //
    // Not filtered to uploads tagged to THIS garage — the provider does
    // not say — so an unrelated post refetches this grid once. One
    // request on a screen the user is already looking at, against the
    // alternative of their own photo not appearing.
    if (finished && widget.isOwner) {
      _load(showSpinner: false);
    }
  }

  /// Fetch the posts.
  ///
  /// [showSpinner] is false for a pull-to-refresh and for the return
  /// from the composer: the RefreshIndicator is already saying so in
  /// the first case, and in the second the grid underneath is still
  /// perfectly readable. Replacing it with a spinner is the jumping
  /// about this screen was doing.
  Future<void> _load({bool showSpinner = true}) async {
    if (showSpinner && mounted) setState(() => _loading = true);

    final garageId = int.tryParse(widget.garageId) ?? 0;

    // The car's OWN photographs first, and the grid is drawn the
    // moment they land. Not one Future.wait over all three: the
    // tagged sources are two more round trips to two more endpoints,
    // and waiting on them means one slow or stuck request holds a
    // spinner over photographs that are already in hand.
    final own = await GarageAPI.getPostsForGarage(
      widget.garageId,
      tagged: false,
    ).catchError((_) => <String, dynamic>{});

    if (!mounted) return;

    setState(() {
      _posts = (own?['data'] as List<dynamic>?) ?? const [];
      _loading = false;
    });

    widget.onCount?.call(_total);

    // Then what other people have posted of it, both at once. These
    // fill in behind the grid; each catches its own failure, so one
    // source being down is a shorter grid rather than an empty one.
    final others = await Future.wait([
      GarageAPI.getPostsForGarage(
        widget.garageId,
        tagged: true,
      ).catchError((_) => <String, dynamic>{}),
      garageId > 0
          ? EventsAPI.fetchTaggedPhotos(
              taggedGarageId: garageId,
            ).catchError((_) => <Map<String, dynamic>>[])
          : Future.value(<Map<String, dynamic>>[]),
    ]);

    if (!mounted) return;

    final tagged = others[0] as Map<String, dynamic>?;

    setState(() {
      _tagged = (tagged?['data'] as List<dynamic>?) ?? const [];
      _taggedPhotos = others[1] as List<Map<String, dynamic>>;
    });

    widget.onCount?.call(_total);
  }

  /// Every tile in the grid.
  int get _total =>
      widget.gallery.length +
      _posts.length +
      _tagged.length +
      _taggedPhotos.length;

  /// Open the normal composer with this vehicle already attached.
  ///
  /// association_type 'garage' is what create-post.php turns into the
  /// row's garage_id — see the association branch in dl_create_post.
  /// So the post is tagged to the car without the owner picking
  /// anything, which is the whole point: they are standing on the
  /// car's page when they tap it.
  ///
  /// The banner names the vehicle. It said "Your Profile" at first,
  /// on the reasoning that the post is the owner's rather than the
  /// car's — but the owner tapped a button on a car's page, and being
  /// told the destination is their profile reads as the tag having been
  /// lost. Naming the car is what confirms it took.
  ///
  /// Still not an entity post: 'garage' is deliberately absent from
  /// _entityTypes in the composer, so this keeps every normal rule —
  /// media still required, per-media tagging still offered. Only the
  /// banner changes, via _hasNamedDestination.
  Future<void> _addPhotos() async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => CreatePostScreen(
          associationId: widget.garageId,
          associationType: 'garage',
          // Falls back to something rather than nothing: an empty label
          // would put _hasNamedDestination back to false and silently
          // return the banner to "Your Profile".
          associationLabel: (widget.vehicleName?.trim().isNotEmpty ?? false)
              ? widget.vehicleName!.trim()
              : 'your vehicle',
          associationImage: widget.vehicleImage,
        ),
      ),
    );

    // Nothing to refresh here. The composer pops before the upload has
    // finished, so fetching now would reliably miss the new post —
    // _onUploadsChanged does it at the moment the upload completes,
    // whether or not the owner is still standing on this screen.
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    final theme = Provider.of<ThemeProvider>(context);

    if (_loading) {
      return Center(
        child: CircularProgressIndicator(color: theme.primaryColor),
      );
    }

    final bool showAdd = widget.isOwner;

    return RefreshIndicator(
      color: theme.primaryColor,
      onRefresh: () => _load(showSpinner: false),
      child: CustomScrollView(
        // Named, so the offset survives a swipe away and back. Without
        // a key every tab in a TabBarView shares one anonymous bucket,
        // which is how a Posts tab came back sitting at the Upgrades
        // tab's scroll position — and inside a NestedScrollView an
        // inner list restored to an offset its new content is too short
        // for is what left the page unable to scroll back up.
        key: PageStorageKey<String>('garage-photos-${widget.garageId}'),
        // Always scrollable: an empty tab still has to be pullable to
        // refresh, and the owner still has to be able to reach the
        // button under it.
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (_total == 0)
            const SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(32, 48, 32, 8),
                child: Text(
                  'No photos yet',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: _mutedText),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.all(2),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  crossAxisSpacing: 2,
                  mainAxisSpacing: 2,
                ),
                delegate: SliverChildBuilderDelegate(
                  _tileAt,
                  childCount: _total,
                ),
              ),
            ),

          // Under the grid rather than floating over it. The grid is
          // the thing on this tab, and a button covering its last row
          // is a button in the way of it.
          if (showAdd)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 28),
                child: _AddPhotosTile(onTap: _addPhotos),
              ),
            )
          else
            const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
    );
  }

  /// One tile, from whichever of the four lists this index lands in.
  Widget _tileAt(BuildContext context, int index) {
    var at = index;

    if (at < widget.gallery.length) {
      return _galleryTile(at);
    }
    at -= widget.gallery.length;

    if (at < _posts.length) return _buildTile(_posts[at]);
    at -= _posts.length;

    if (at < _tagged.length) return _buildTile(_tagged[at]);
    at -= _tagged.length;

    return TaggedPhotoTile(photo: _taggedPhotos[at]);
  }

  Widget _galleryTile(int index) {
    return GestureDetector(
      onTap: () => widget.onOpenGallery?.call(index),
      child: Container(
        color: _lightPanel,
        child: Image.network(
          widget.gallery[index],
          fit: BoxFit.cover,
          // A third of the screen wide. Same reason as the post tiles
          // below: there is nothing to gain from decoding a 4000px
          // photograph into 130 points of it.
          cacheWidth: 400,
          errorBuilder: (_, _, _) =>
              const Icon(Icons.image, color: Colors.grey),
        ),
      ),
    );
  }

  Widget _buildTile(dynamic post) {
    final media = post['media'];
    String? imageUrl;

    if (media != null && media is List && media.isNotEmpty) {
      imageUrl = media[0]['media_url'];
    }

    return GestureDetector(
      onTap: () => Navigator.pushNamed(
        context,
        '/post-detail',
        arguments: {'postId': post['id'].toString()},
      ),
      child: Container(
        color: _lightPanel,
        child: imageUrl != null
            ? Image.network(
                imageUrl,
                fit: BoxFit.cover,
                // A third of the screen wide, so there is nothing to
                // gain from decoding the full-size photograph into it
                // — and a grid of them is where that actually costs
                // enough memory to matter.
                cacheWidth: 400,
                errorBuilder: (_, _, _) =>
                    const Icon(Icons.image, color: Colors.grey),
              )
            : const Icon(Icons.image, color: Colors.grey),
      ),
    );
  }
}

/// "Add more photos", for the vehicle's owner.
class _AddPhotosTile extends StatelessWidget {
  const _AddPhotosTile({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: CustomPaint(
        painter: _DashedRectPainter(),
        child: SizedBox(
          width: double.infinity,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: const BoxDecoration(
                    color: Color(0xFF0B0B0B),
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: Icon(Icons.add, color: theme.primaryColor, size: 24),
                ),
                const SizedBox(height: 10),
                const Text(
                  'Add more photos',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF111111),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The dashed outline around the add tile.
///
/// Painted rather than pulled in as a package: one dashed rectangle is
/// not worth a dependency, and nothing else in the app needs one.
class _DashedRectPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFFD4D4D4)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;

    // Inset by half the stroke, or the outer half of the line falls
    // outside the canvas and the box reads thinner than the sides.
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(0.7, 0.7, size.width - 1.4, size.height - 1.4),
          const Radius.circular(14),
        ),
      );

    // Walked with PathMetric rather than drawn as four dashed lines:
    // the corners are curved, and stepping along the path is what keeps
    // the dashes evenly spaced as they go round them.
    for (final metric in path.computeMetrics()) {
      double distance = 0;

      while (distance < metric.length) {
        final double next = distance + 6;
        canvas.drawPath(
          metric.extractPath(distance, next.clamp(0.0, metric.length)),
          paint,
        );
        distance = next + 5;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRectPainter oldDelegate) => false;
}

class _HeroStat extends StatelessWidget {
  final String label;
  final String value;
  final String unit;
  final Color accent;

  /// Centred in its column rather than left in it.
  ///
  /// The dream page's three figures sit under a centred name and a
  /// centred badge, and three left-aligned columns under that read as
  /// a different page's furniture.
  final bool centred;

  const _HeroStat({
    required this.label,
    required this.value,
    required this.unit,
    required this.accent,
    this.centred = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: centred
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(
            color: accent,
            fontSize: 10.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.1,
          ),
        ),
        const SizedBox(height: 6),
        // Baseline-aligned, so the unit sits on the number's feet rather
        // than floating beside its middle.
        Row(
          mainAxisAlignment: centred
              ? MainAxisAlignment.center
              : MainAxisAlignment.start,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Flexible(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  // 25, from a 17.8pt figure height on "710".
                  fontSize: 25,
                  height: 1,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -0.5,
                ),
              ),
            ),
            const SizedBox(width: 3),
            // Flexible too, not only the number. "fitted" beside a
            // four-figure power output is wider than a third of a
            // 320pt phone, and the unit was the half with nowhere to
            // go.
            Flexible(
              child: Text(
                unit,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.55),
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Edit / Upgrades / Reminders.
class _VehicleAction extends StatelessWidget {
  /// Null for a button that is only a word. "View all" with a glyph in
  /// front of it reads as a third thing to choose between rather than
  /// as the plain half of a pair.
  final IconData? icon;
  final String label;
  final Color accent;
  final VoidCallback onTap;

  const _VehicleAction({
    this.icon,
    required this.label,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      // White, with a dark label and a gold icon.
      //
      // The fill and the text on it are ONE decision. An earlier relight
      // moved the fill and left the label white, which made Edit,
      // Upgrades and Reminders invisible — so the three colours below
      // change together or not at all.
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          height: 50,
          decoration: BoxDecoration(
            // A white button on a white page has no edge of its own.
            border: Border.all(color: _lightHairline),
            borderRadius: BorderRadius.circular(12),
          ),
          alignment: Alignment.center,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 16, color: accent),
                const SizedBox(width: 6),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    // 14, from 14.5. The three buttons are Expanded and
                    // so share the width equally, which means the
                    // longest label decides how cramped all three look
                    // — and "Reminders" is nine characters against
                    // "Edit"'s four. Shaving the type, the icon and the
                    // gap between them gives it about 10pt a side
                    // instead of 8.
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: _pageBlack,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One line on the owner's checklist, done or not, and the tap that
/// either finishes it or opens what it refers to.
class _TodoItem {
  final bool done;

  /// What to do, while it is outstanding.
  final String todo;

  /// What it is, once it is there. See [_VehicleDetailScreenState._profileItems]
  /// for why the two cannot be one string.
  final String doneLabel;

  final VoidCallback onTap;

  const _TodoItem({
    required this.done,
    required this.todo,
    required this.doneLabel,
    required this.onTap,
  });

  String get label => done ? doneLabel : todo;
}

/// The gold tick on the next-reminder card.
///
/// Its own widget only so the spinner can take the tick's place without
/// the pill changing width mid-tap, which is what a Row of two children
/// swapped for one does.
/// One of the four squares under the reminder card.
///
/// A whole tile is the target, not the icon: these are 150 points wide
/// and the words are the part somebody aims at.
class _OwnerTile extends StatelessWidget {
  final IconData icon;
  final String label;

  /// What is in it, said as a count. Never a bare number: "3" against
  /// Documents is not an answer to anything.
  final String value;

  final Color accent;
  final VoidCallback onTap;

  const _OwnerTile({
    required this.icon,
    required this.label,
    required this.value,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: _lightPanel,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 12, 14),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: _pageBlack,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(icon, size: 21, color: accent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: _pageBlack,
                      ),
                    ),
                    const SizedBox(height: 2),
                    // The number carries the weight, the word does
                    // not. "3 fitted" is read as a figure with a unit
                    // after it, and setting both in the same grey
                    // makes the one part somebody is actually looking
                    // for the hardest thing on the tile to find.
                    Text.rich(
                      _countSpan(value),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: _mutedText,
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
}

/// "3 fitted" as a bold figure and a quiet word.
///
/// Split on the first space, and only when what is in front of it is a
/// number: "None yet" and "Private to you" have no count in them and
/// are left as they are rather than having their first word emboldened
/// for nothing.
TextSpan _countSpan(String value) {
  final gap = value.indexOf(' ');

  if (gap <= 0 || int.tryParse(value.substring(0, gap)) == null) {
    return TextSpan(text: value);
  }

  return TextSpan(
    children: [
      TextSpan(
        text: value.substring(0, gap),
        style: const TextStyle(fontWeight: FontWeight.w800, color: _pageBlack),
      ),
      TextSpan(text: value.substring(gap)),
    ],
  );
}

/// A button on the gold reminder card.
///
/// Its own class rather than _VehicleAction because everything on that
/// card is the wrong way round: the page's black is this card's ink, so
/// a filled button here is black with white on it, and the outlined one
/// is drawn in black on gold rather than in gold on white.
class _ReminderButton extends StatelessWidget {
  final String label;
  final IconData? icon;

  /// Black with white on it, or an outline on the gold.
  final bool filled;

  /// The page's gold. On a filled button the glyph is drawn in it, not
  /// in the label's white: the card is already gold, so the icon
  /// reading as part of the card rather than part of the word is the
  /// point of it.
  final Color accent;

  final bool busy;
  final VoidCallback onTap;

  const _ReminderButton({
    required this.label,
    required this.filled,
    required this.accent,
    required this.onTap,
    this.icon,
    this.busy = false,
  });

  @override
  Widget build(BuildContext context) {
    final ink = filled ? Colors.white : _pageBlack;
    final glyph = filled ? accent : _pageBlack;

    return Material(
      color: filled ? _pageBlack : Colors.transparent,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: busy ? null : onTap,
        child: Container(
          height: 52,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          alignment: Alignment.center,
          decoration: filled
              ? null
              : BoxDecoration(
                  border: Border.all(color: _pageBlack.withValues(alpha: 0.4)),
                  borderRadius: BorderRadius.circular(14),
                ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (busy)
                SizedBox(
                  width: 17,
                  height: 17,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: glyph,
                  ),
                )
              else if (icon != null)
                Icon(icon, size: 19, color: glyph),
              if (busy || icon != null) const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                    color: ink,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
