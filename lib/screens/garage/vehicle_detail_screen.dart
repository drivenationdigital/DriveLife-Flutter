import 'package:drivelife/widgets/media/tagged_photos_grid.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:drivelife/api/garage_reminders_service.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:drivelife/routes.dart';
import 'package:drivelife/providers/user_provider.dart';
import 'package:drivelife/services/user_service.dart';
import 'package:drivelife/screens/garage/add_vehicle_screen.dart';
import 'package:drivelife/screens/garage/mods/upgrades_screen.dart';
import 'package:drivelife/screens/garage/mods/add_mods_screen.dart';
import 'package:drivelife/screens/garage/mods/upgrade_areas.dart';
import 'package:drivelife/screens/garage/add_reminders.dart';
import 'package:drivelife/utils/reminder_terms.dart';
import 'package:intl/intl.dart';
import 'package:drivelife/screens/create-post/create_post_screen.dart';
import 'package:drivelife/providers/upload_post_provider.dart';
import 'package:drivelife/api/cloudflare_images.dart';
import 'package:drivelife/screens/garage/vehicle_gallery.dart';
import 'package:drivelife/screens/media_picker/media_picker_screen.dart';
import 'package:drivelife/services/media_compressor.dart';
import 'package:drivelife/services/upload_quality_prefs.dart';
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

  const VehicleDetailScreen({
    super.key,
    required this.garageId,
    this.userService,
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

  /// True while a Done tap is with the server.
  bool _reminderBusy = false;

  /// Whether the ticked items on the profile checklist are open.
  ///
  /// Shut by default: the card is there to say what is left, and the
  /// ticks are a record somebody asks for rather than the answer to
  /// the question the heading poses.
  bool _showDoneTasks = false;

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
  /// Safe to vary because the flag is a compile-time constant: a build
  /// has roads or it does not, and nothing can flip it between
  /// initState and build.
  static int get _tabCount => FeatureFlags.drivingRoads ? 4 : 3;

  /// Which tab Roads is, or -1 where there is none.
  static int get _roadsTab => FeatureFlags.drivingRoads ? 3 : -1;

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
    _loadReminderBadge();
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
    if (mods != null) {
      _preloadModImages(mods);
    }
    if (!mounted) return;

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
  }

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
  /// Uploaded one at a time rather than in parallel. Six at once on a
  /// phone connection is six requests competing for the same uplink,
  /// which is slower overall and gives no honest way to say how far
  /// along it is — and if one fails midway, the ones that landed are
  /// still recorded by the POST below.
  Future<void> _addGalleryPhotos() async {
    final picked = await MediaPickerScreen.open(
      context,
      // The same ceiling the add screen enforces, whose message calls
      // it "the most photos a vehicle can have". This screen used to
      // have no cap at all, so a vehicle could be taken past the limit
      // by adding photographs after it was created.
      maxSelection: kMaxVehicleGalleryPhotos,
      alreadySelected: _photos.length,
      confirmLabel: 'Add',
      title: 'Vehicle photos',
      allowVideo: false,
    );

    if (picked == null || picked.isEmpty || !mounted) return;

    setState(() => _uploadingGallery = true);

    final ids = <String>[];
    final quality = await UploadQualityPrefs.current();

    for (final item in picked) {
      // ── THE RESIZE IMAGEPICKER USED TO DO ────────────────────────
      //
      // It shrank on the way out via maxWidth/imageQuality.
      // MediaPickerScreen hands back the ORIGINAL on purpose, so that
      // has to happen here instead, or a 12-megapixel photograph goes
      // up the phone's uplink whole. Cloudflare downscales to the
      // variant either way; this is about the upload.
      //
      // A compressor failure keeps the original rather than dropping
      // the photograph: slow beats lost.
      var file = item.file;

      try {
        final prepared = await MediaCompressor.compressImage(
          file,
          quality: quality,
        );
        file = prepared.file;
      } catch (e) {
        debugPrint('[VehicleDetail] compress failed for ${file.path}: $e');
      }

      final id = await CloudflareImages.uploadAndGetId(
        bytes: await file.readAsBytes(),
        fileName:
            'garage_${widget.garageId}_'
            '${DateTime.now().microsecondsSinceEpoch}.jpg',
      );

      if (id != null) ids.add(id);
    }

    if (!mounted) return;

    if (ids.isEmpty) {
      setState(() => _uploadingGallery = false);
      // Specifically the upload, not the recording. The two failed the
      // same way before — a photograph that reached Cloudflare but was
      // never attached looked identical to one that never left.
      _toast('Could not upload to Cloudflare.');
      return;
    }

    final gallery = await GarageAPI.addGalleryImages(
      garageId: widget.garageId,
      imageIds: ids,
    );

    if (!mounted) return;

    setState(() {
      _uploadingGallery = false;
      if (gallery != null) _vehicle?['gallery'] = gallery;
    });

    if (gallery == null) {
      final why = GarageAPI.lastGalleryError;
      _toast(
        why == null
            ? 'Uploaded, but the vehicle would not take them.'
            : 'Uploaded to Cloudflare, but not attached — $why',
      );
      return;
    }

    // Said plainly when some of them did not make it, rather than
    // letting the gallery quietly be shorter than expected.
    if (ids.length < picked.length) {
      _toast('Added ${ids.length} of ${picked.length} photos.');
    }
  }

  /// Take one photograph off the vehicle.
  ///
  /// Works for the cover too. The server decides what removing it
  /// means — clearing a column rather than deleting a row — and
  /// promotes the next photograph into its place, because every list in
  /// the app reads cover_photo and would otherwise draw a placeholder
  /// for a car that still has pictures.
  Future<void> _removeGalleryImage(String image) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Remove this photo?'),
        content: const Text('It will be deleted from this vehicle.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFE53935),
            ),
            child: const Text('Remove'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    final gallery = await GarageAPI.removeGalleryPhoto(
      garageId: widget.garageId,
      image: image,
    );
    if (!mounted) return;

    if (gallery == null) {
      _toast('Could not remove that photo.');
      return;
    }

    setState(() => _vehicle?['gallery'] = gallery);
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
  }

  /// The stored value of the photograph at [page].
  ///
  /// This is the token the server matches on, and it works for the
  /// cover as well as for a gallery row — which is the point of
  /// merging them. Page zero is removable now; it was not when the
  /// cover was prepended client-side and had no identity of its own.
  String? _photoTokenAt(int page) {
    final photos = _photos;
    if (page < 0 || page >= photos.length) return null;

    final token = '${photos[page]['image'] ?? ''}'.trim();
    return token.isEmpty ? null : token;
  }

  /// How tall the gallery is, not counting the status bar band above it.
  static const double _galleryHeight = 300;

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
  /// The photograph, and the car's name and numbers on black beneath it.
  ///
  /// One widget rather than a SliverAppBar: the dark panel has to be part of
  /// the same block as the image so the gradient runs into it without a
  /// seam, and nothing here needs to collapse.
  Widget _buildHero(ThemeProvider theme, String coverPhoto, bool hasCover) {
    final top = MediaQuery.paddingOf(context).top;

    final make = '${_vehicle?['make'] ?? ''}'.trim();
    final model = '${_vehicle?['model'] ?? ''}'.trim();
    final variant = '${_vehicle?['variant'] ?? ''}'.trim();
    final name = [make, model, variant].where((p) => p.isNotEmpty).join(' ');

    final handle = '${_vehicle?['owner']?['username'] ?? ''}'.trim();
    final owned = _ownedSince;

    return ColoredBox(
      color: _pageBlack,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The photographs, swiped. See VehicleGallery for why this
          // does not run under the status bar and why the fade is only
          // at the bottom.
          //
          // Wrapped in a Stack with the buttons so they float over it —
          // the gallery itself knows nothing about them.
          SizedBox(
            height: _galleryHeight + top,
            child: Stack(
              children: [
                VehicleGallery(
                  images: _galleryImages(coverPhoto, hasCover),
                  height: _galleryHeight,
                  fadeInto: _pageBlack,
                  onTap: (i) => _openGalleryAt(i, coverPhoto, hasCover),
                  // Only the owner, and only on a page that came from
                  // the gallery table — the cover is page zero and is
                  // changed by editing the vehicle, not by removing it
                  // here.
                  onLongPress: _ownerTools
                      ? (i) {
                          final token = _photoTokenAt(i);
                          if (token != null) _removeGalleryImage(token);
                        }
                      : null,
                ),

                // The "Add cover photos" chip that used to sit in the
                // bottom corner has gone. The owner's Photo button
                // does the same job a few points further down, and two
                // ways into the same picker on one screen is one more
                // than the photograph can carry.
                Positioned(
                  top: top + 8,
                  left: 16,
                  right: 16,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _HeroButton(
                        icon: Icons.arrow_back_ios_new_rounded,
                        onTap: () => Navigator.pop(context),
                        tooltip: 'Back',
                      ),
                      _HeroButton(
                        icon: Icons.ios_share_rounded,
                        onTap: _shareVehicle,
                        tooltip: 'Share vehicle',
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Up, not down: the V of "Vauxhall Insignia" measures a
                // 25pt cap on the mockup, which is a 35pt face. This is
                // the one piece of type on these screens the app was
                // drawing too small.
                //
                // The size survives the switch to Barlow Condensed
                // because that measurement was of a CAP, and Barlow
                // Condensed's cap height (~0.72em) is within a percent
                // of Roboto's 0.711. What did not survive is the -0.8
                // tracking: it was pulling Roboto's wide caps together,
                // and caps in a condensed face need opening up, not
                // closing further. DlType handles that.
                DlHeading(
                  name.isEmpty ? 'Vehicle' : name,
                  fontWeight: FontWeight.w900,
                  color: Colors.white,
                  fontSize: 35,
                  height: 1.05,
                ),

                const SizedBox(height: 10),

                // No avatar. The handle is the link; a 24pt face beside it
                // added a second tap target for the same destination.
                Row(
                  children: [
                    if (handle.isNotEmpty)
                      GestureDetector(
                        onTap: _openOwnerProfile,
                        child: Text(
                          '@$handle',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    if (handle.isNotEmpty && owned != null)
                      Text(
                        '  ·  ',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.45),
                          fontSize: 13.5,
                        ),
                      ),
                    if (owned != null)
                      Text(
                        owned,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.65),
                          fontSize: 13.5,
                        ),
                      ),
                  ],
                ),

                const SizedBox(height: 18),
                Divider(color: Colors.white.withValues(alpha: 0.14), height: 1),
                const SizedBox(height: 16),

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
                ),
              ],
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

  /// Edit, Photo, Public — the owner's row.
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
            // Says so while a batch is on its way to Cloudflare. The
            // chip over the gallery used to carry this and has gone;
            // without it an upload of six photographs on a phone
            // connection looked like a button that did nothing.
            icon: _uploadingGallery
                ? Icons.cloud_upload_outlined
                : Icons.add_rounded,
            label: _uploadingGallery ? 'Uploading' : 'Photo',
            accent: theme.primaryColor,
            // Inert while one is running: a second picker over the
            // first batch would have the two racing to write the same
            // gallery.
            onTap: _uploadingGallery ? () {} : _addGalleryPhotos,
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

  /// Everything below the hero on the owner's own view: their three
  /// tools, what is due, what is fitted, and what is still missing.
  ///
  /// The tabs are not here. They are what Public shows, because they
  /// are the public page — a grid of posts and a list of upgrades is
  /// what a visitor came for, and the owner's own questions are
  /// "what's due" and "what's left to fill in".
  Widget _buildOwnerPanel(ThemeProvider theme) {
    final items = _profileItems();

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildOwnerActions(theme),

          const SizedBox(height: 28),
          _sectionHeading('Reminders'),
          const SizedBox(height: 12),
          _buildNextReminder(theme),
          const SizedBox(height: 10),
          _buildPairButtons(
            theme,
            leftLabel: 'View all',
            onLeft: _openReminders,
            rightLabel: 'Add',
            onRight: _openAddReminder,
          ),

          const SizedBox(height: 28),
          _sectionHeading('Upgrades'),
          const SizedBox(height: 12),
          _buildUpgradesSummary(),
          const SizedBox(height: 10),
          _buildPairButtons(
            theme,
            leftLabel: 'View all',
            onLeft: _openUpgrades,
            rightLabel: 'Add',
            onRight: _openAddUpgrade,
          ),

          // Gone entirely once all six are ticked, rather than sitting
          // there saying so. A finished checklist is a permanent
          // reminder of a job already done.
          if (items.any((i) => !i.done)) ...[
            const SizedBox(height: 28),
            _sectionHeading('Finish your profile'),
            const SizedBox(height: 12),
            _buildProfileChecklist(theme, items),
          ],
        ],
      ),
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

  Widget _sectionHeading(String text) => DlHeading(
    text,
    fontSize: 21,
    fontWeight: FontWeight.w900,
    color: _pageBlack,
  );

  /// The two buttons under a section: see the lot, or add one.
  Widget _buildPairButtons(
    ThemeProvider theme, {
    required String leftLabel,
    required VoidCallback onLeft,
    required String rightLabel,
    required VoidCallback onRight,
  }) {
    return Row(
      children: [
        Expanded(
          child: _VehicleAction(
            icon: null,
            label: leftLabel,
            accent: theme.primaryColor,
            onTap: onLeft,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _VehicleAction(
            icon: Icons.add_rounded,
            label: rightLabel,
            accent: theme.primaryColor,
            onTap: onRight,
          ),
        ),
      ],
    );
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

  /// The next thing due, with a ring that fills as the year runs out.
  ///
  /// Nothing due at all is a card too, not a gap — a vehicle with no
  /// reminders is the one most in need of being told it could have
  /// some.
  Widget _buildNextReminder(ThemeProvider theme) {
    final next = _openReminderRows.isEmpty ? null : _openReminderRows.first;

    if (next == null) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
        decoration: BoxDecoration(
          color: _lightPanel,
          borderRadius: BorderRadius.circular(18),
        ),
        child: const Text(
          'Nothing due. Add your MOT, tax or insurance and we will '
          'count down to it.',
          style: TextStyle(
            fontSize: 14,
            height: 1.4,
            color: _mutedText,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
    }

    final date = _reminderDate(next);
    final days = date == null ? 0 : _daysUntil(date);
    final late = days < 0;

    // Through the local word: a reminder stored as "MOT" years ago
    // still reads as the inspection to somebody now living abroad.
    final type = _terms.label((next['reminder_type'] ?? 'Reminder').toString());

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      decoration: BoxDecoration(
        color: _pageBlack,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 74,
            height: 74,
            child: Stack(
              alignment: Alignment.center,
              children: [
                // The stock indicator rather than a painter of our own.
                // It draws exactly this - a track, an arc from twelve
                // o'clock, a rounded cap - and it is already on screen
                // everywhere else in the app.
                SizedBox.expand(
                  child: CircularProgressIndicator(
                    // 0 a year out, full on the day. Overdue pins it
                    // full and turns it red rather than wrapping round.
                    value: date == null
                        ? 0
                        : (1 - (days / 365)).clamp(0.0, 1.0).toDouble(),
                    strokeWidth: 6,
                    strokeCap: StrokeCap.round,
                    backgroundColor: const Color(0xFF2E2E2E),
                    valueColor: AlwaysStoppedAnimation<Color>(
                      late ? const Color(0xFFC62828) : theme.primaryColor,
                    ),
                  ),
                ),
                // scaleDown, because "days late" at a 1.6 text scale
                // wraps to two lines inside the circle and pushes the
                // card open.
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        // "Today" on its own: the number and the unit
                        // are two lines everywhere else, but on the
                        // day itself that reads "0 / today".
                        days == 0 ? 'Today' : '${days.abs()}',
                        style: TextStyle(
                          fontSize: days == 0 ? 17 : 24,
                          height: 1.05,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                      if (days != 0)
                        Text(
                          _dayUnit(days),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 10.5,
                            color: Color(0xFFBFBFBF),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DlHeading(
                  late ? 'Overdue' : 'Next up',
                  fontSize: 12,
                  letterSpacing: 1.1,
                  color: late ? const Color(0xFFEF6C60) : theme.primaryColor,
                ),
                const SizedBox(height: 2),
                DlHeading(
                  '$type due',
                  fontSize: 23,
                  color: Colors.white,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                if (date != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    DateFormat('EEE d MMM yyyy').format(date),
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF9E9E9E),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          _DonePill(
            busy: _reminderBusy,
            accent: theme.primaryColor,
            onTap: () => _markReminderDone(next),
          ),
        ],
      ),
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

  /// How many distinct areas of the car have something on them.
  ///
  /// Through UpgradeAreas.canonical, so the old stored labels this app
  /// has been writing for years fold into the area they belong to
  /// rather than counting as areas of their own.
  int get _upgradeAreaCount => _mods
      .map((m) => UpgradeAreas.canonical('${(m as Map)['mod_type'] ?? ''}'))
      .where((area) => area.isNotEmpty)
      .toSet()
      .length;

  Widget _buildUpgradesSummary() {
    final count = _mods.length;
    final areas = _upgradeAreaCount;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
      decoration: BoxDecoration(
        color: _lightPanel,
        borderRadius: BorderRadius.circular(18),
      ),
      child: count == 0
          ? const Text(
              'No upgrades yet. Add the first one and it shows on your '
              'public page.',
              style: TextStyle(
                fontSize: 14,
                height: 1.4,
                color: _mutedText,
                fontWeight: FontWeight.w600,
              ),
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                DlHeading(
                  '$count',
                  fontSize: 40,
                  fontWeight: FontWeight.w900,
                  color: _pageBlack,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        count == 1 ? 'upgrade fitted' : 'upgrades fitted',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: _pageBlack,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        areas == 1
                            ? 'In 1 area of the car'
                            : 'Across $areas areas of the car',
                        style: const TextStyle(
                          fontSize: 13.5,
                          color: _mutedText,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }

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

  static const List<String> _counts = [
    'No',
    'One',
    'Two',
    'Three',
    'Four',
    'Five',
    'Six',
  ];

  Widget _buildProfileChecklist(ThemeProvider theme, List<_TodoItem> items) {
    final total = items.length;
    final done = items.where((i) => i.done).length;
    final left = total - done;

    // What is left, and the finished ones only when they are asked
    // for. The section is called Finish your profile: the jobs still
    // to do are the point of it, and three ticked lines above them
    // push the next one off the card for nothing.
    //
    // [_profileItems] has already put the outstanding ones first, so
    // this is a take, not a sort.
    final visible = _showDoneTasks ? items : items.take(left).toList();

    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 14, 6),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: _lightHairline),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // The whole line is the switch, not the number alone: a
          // tappable count beside untappable words is a target nobody
          // finds. Nothing to show means nothing to tap, and no
          // chevron offering it.
          InkWell(
            onTap: done == 0
                ? null
                : () => setState(() => _showDoneTasks = !_showDoneTasks),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 2),
              // Both halves Flexible, not one and a Spacer. At a 1.6
              // text scale on a 320pt phone "3 of 6 done" and "Three
              // quick things left" together are wider than the card,
              // and a Spacer gives the fixed half all the width it
              // asks for.
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(
                      '$done of $total done',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: _pageBlack,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      // While they are open the count is on screen
                      // underneath, so the line says how to put them
                      // away instead of repeating it.
                      _showDoneTasks
                          ? 'Hide done'
                          : left == 1
                          ? 'One quick thing left'
                          : '${_counts[left]} quick things left',
                      textAlign: TextAlign.right,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13.5,
                        color: _mutedText,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (done > 0)
                    Icon(
                      _showDoneTasks
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 20,
                      color: _mutedText,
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
          const SizedBox(height: 4),
          for (var i = 0; i < visible.length; i++)
            InkWell(
              onTap: visible[i].onTap,
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: BoxDecoration(
                  border: i == 0
                      ? null
                      : const Border(top: BorderSide(color: Color(0xFFEDEDED))),
                ),
                child: Row(
                  children: [
                    // Filled and ticked, or an empty ring. The tick is
                    // what carries the state, not the colour alone —
                    // gold against grey is the kind of difference that
                    // disappears for somebody who cannot see it.
                    Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: visible[i].done
                            ? theme.primaryColor
                            : Colors.transparent,
                        border: Border.all(
                          color: visible[i].done
                              ? theme.primaryColor
                              : const Color(0xFFD4D4D4),
                          width: 1.6,
                        ),
                      ),
                      child: visible[i].done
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
                        visible[i].label,
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: visible[i].done
                              ? FontWeight.w600
                              : FontWeight.w700,
                          color: visible[i].done ? _mutedText : _pageBlack,
                        ),
                      ),
                    ),
                    // Only on what is still to do. A chevron on a
                    // finished line reads as another job.
                    if (!visible[i].done)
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
      body: _ownerTools
          ? SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildHero(theme, coverPhoto, hasCoverPhoto),
                  _buildOwnerPanel(theme),
                ],
              ),
            )
          : NestedScrollView(
              headerSliverBuilder: (context, innerBoxIsScrolled) {
                return [
                  SliverToBoxAdapter(
                    child: _buildHero(theme, coverPhoto, hasCoverPhoto),
                  ),

                  SliverToBoxAdapter(
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
                          child: _buildActionBlock(theme),
                        ),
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
                          onSeeAll: _roadsTab < 0
                              ? null
                              : () => _tabController.animateTo(_roadsTab),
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
                            tabs: [
                              const Tab(text: 'Posts'),
                              const Tab(text: 'Upgrades'),
                              const Tab(text: 'Tags'),
                              if (FeatureFlags.drivingRoads)
                                const Tab(text: 'Roads'),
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
                  _GaragePostsGrid(
                    garageId: widget.garageId,
                    tagged: false,
                    isOwner: _ownerTools,
                    vehicleName: _vehicleDisplayName(),
                    // The photograph the page is already showing, so the
                    // composer's banner is recognisably this car.
                    vehicleImage: _galleryImages(
                      coverPhoto ?? '',
                      hasCoverPhoto,
                    ).firstWhere((url) => url.isNotEmpty, orElse: () => ''),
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
                  _GarageTaggedTab(
                    key: const PageStorageKey<String>('garage-tagged'),
                    garageId: widget.garageId,
                    taggingOff: _vehicle?['allow_tagging']?.toString() == '0',
                    isOwner: _ownerTools,
                  ),
                  // Fourth, in step with _tabCount and the Tab list above.
                  // Presentational: the list is already loaded, so this tab
                  // costs nothing to open and cannot show something
                  // different from the preview.
                  if (FeatureFlags.drivingRoads)
                    VehicleRoadsList(
                      // Keyed like the others. Four tab bodies sharing one
                      // anonymous PageStorage bucket is what made swiping
                      // between them restore the wrong scroll offset.
                      key: const PageStorageKey<String>('garage-roads'),
                      roads: _roads,
                      accent: theme.primaryColor,
                    ),
                ],
              ),
            ),
    );
  }
}

/// The Tagged tab on a vehicle: galleries it appears in, then tagged posts.
///
/// Galleries are a separate fetch because they are a different thing from a
/// post — somebody else's set of photos that happens to contain this car,
/// usually because the scan read its plate.
class _GarageTaggedTab extends StatefulWidget {
  final String garageId;

  /// Whether the owner has turned off tagging for this vehicle.
  ///
  /// This tab is then permanently empty by design, and "No tagged posts" reads
  /// as nobody having photographed the car rather than as a setting doing
  /// exactly what it was asked to.
  final bool taggingOff;

  /// Only the owner is told why. To anybody else the tab is simply empty —
  /// whether a stranger has opted out of tagging is not their business.
  final bool isOwner;

  const _GarageTaggedTab({
    super.key,
    required this.garageId,
    this.taggingOff = false,
    this.isOwner = false,
  });

  @override
  State<_GarageTaggedTab> createState() => _GarageTaggedTabState();
}

class _GarageTaggedTabState extends State<_GarageTaggedTab>
    with AutomaticKeepAliveClientMixin {
  List<Map<String, dynamic>> _taggedPhotos = const [];
  List<dynamic> _posts = const [];

  bool _loading = true;

  /// Kept alive across tab swipes.
  ///
  /// This tab already loads in initState rather than in build, so it was
  /// never refetching on a parent rebuild — but a TabBarView disposes
  /// the tab you swipe away from, and being disposed sent it back
  /// through initState and two more round trips every time somebody
  /// came back to it.
  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final garageId = int.tryParse(widget.garageId) ?? 0;

    // Both at once: neither depends on the other, and the tab should not wait
    // for two round trips in series.
    final results = await Future.wait([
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

    final postData = results[0] as Map<String, dynamic>?;

    setState(() {
      _posts = (postData?['data'] as List<dynamic>?) ?? const [];
      _taggedPhotos = results[1] as List<Map<String, dynamic>>;
      _loading = false;
    });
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

    if (_posts.isEmpty && _taggedPhotos.isEmpty) {
      if (widget.taggingOff && widget.isOwner) {
        // Scrollable for the same reason as the Upgrades empty state:
        // a NestedScrollView body with nothing to scroll strands the
        // header wherever it was left.
        return ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(32, 48, 32, 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.lock_outline,
                    size: 40,
                    color: Colors.grey.shade500,
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Tagging is off for this vehicle',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      // Was Colors.white, on a page whose Scaffold
                      // background is white — so the one line explaining
                      // why this tab is empty was invisible. Left over
                      // from when this screen was dark throughout.
                      color: Color(0xFF111111),
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Nobody can tag it, and we will not look for its '
                    "registration in anyone else's photos. Turn tagging on in "
                    'Edit vehicle to start being told when it turns up.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.45,
                      color: _mutedText,
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      }

      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: const [
          SizedBox(height: 48),
          Center(
            child: Text('No tagged posts', style: TextStyle(color: _mutedText)),
          ),
        ],
      );
    }

    return RefreshIndicator(
      color: theme.primaryColor,
      onRefresh: _load,
      child: CustomScrollView(
        key: PageStorageKey<String>('garage-tagged-${widget.garageId}'),
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          // One grid for both, and no headings. Being tagged is one idea;
          // two sections made a gallery photo of this car look like a
          // different kind of thing from a post of it, and left a half-empty
          // row between them whenever the first count was not a multiple of
          // three. The small gallery mark on a tile is what tells them apart.
          if (_taggedPhotos.isNotEmpty || _posts.isNotEmpty)
            SliverPadding(
              padding: const EdgeInsets.all(2),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  crossAxisSpacing: 2,
                  mainAxisSpacing: 2,
                ),
                delegate: SliverChildBuilderDelegate((context, index) {
                  if (index < _taggedPhotos.length) {
                    return TaggedPhotoTile(photo: _taggedPhotos[index]);
                  }

                  final post = _posts[index - _taggedPhotos.length];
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
                              errorBuilder: (_, __, ___) =>
                                  const Icon(Icons.image, color: Colors.grey),
                            )
                          : const Icon(Icons.image, color: Colors.grey),
                    ),
                  );
                }, childCount: _taggedPhotos.length + _posts.length),
              ),
            ),

          const SliverToBoxAdapter(child: SizedBox(height: 24)),
        ],
      ),
    );
  }
}

/// A vehicle's posts, as a grid.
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
class _GaragePostsGrid extends StatefulWidget {
  const _GaragePostsGrid({
    required this.garageId,
    required this.tagged,
    this.isOwner = false,
    this.vehicleName,
    this.vehicleImage,
  });

  final String garageId;
  final bool tagged;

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
  State<_GaragePostsGrid> createState() => _GaragePostsGridState();
}

class _GaragePostsGridState extends State<_GaragePostsGrid>
    with AutomaticKeepAliveClientMixin {
  List<dynamic> _posts = const [];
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
    if (finished && widget.isOwner && !widget.tagged) {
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

    final data = await GarageAPI.getPostsForGarage(
      widget.garageId,
      tagged: widget.tagged,
    );

    if (!mounted) return;

    setState(() {
      _posts = (data?['data'] as List<dynamic>?) ?? const [];
      _loading = false;
    });
  }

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

    final bool showAdd = widget.isOwner && !widget.tagged;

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
        key: PageStorageKey<String>(
          'garage-posts-${widget.garageId}-${widget.tagged}',
        ),
        // Always scrollable: an empty tab still has to be pullable to
        // refresh, and the owner still has to be able to reach the
        // button under it.
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (_posts.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(32, 48, 32, 8),
                child: Text(
                  widget.tagged ? 'No tagged posts' : 'No posts yet',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: _mutedText),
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
                  (context, index) => _buildTile(_posts[index]),
                  childCount: _posts.length,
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

/// A round translucent button floating on the cover photo.
class _HeroButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final String tooltip;

  const _HeroButton({
    required this.icon,
    required this.onTap,
    required this.tooltip,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      // Dark rather than light: the photograph behind could be anything,
      // and white-on-light is the pair that disappears.
      color: Colors.black.withValues(alpha: 0.45),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: Tooltip(
        message: tooltip,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 42,
            height: 42,
            child: Icon(icon, size: 18, color: Colors.white),
          ),
        ),
      ),
    );
  }
}

/// One of the three numbers under the car's name.
class _HeroStat extends StatelessWidget {
  final String label;
  final String value;
  final String unit;
  final Color accent;

  const _HeroStat({
    required this.label,
    required this.value,
    required this.unit,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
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
            Text(
              unit,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.55),
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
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
class _DonePill extends StatelessWidget {
  final bool busy;
  final Color accent;
  final VoidCallback onTap;

  const _DonePill({
    required this.busy,
    required this.accent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: busy ? accent.withValues(alpha: 0.5) : accent,
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: busy ? null : onTap,
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 18,
                height: 18,
                child: busy
                    ? const CircularProgressIndicator(
                        strokeWidth: 2,
                        color: _pageBlack,
                      )
                    : const Icon(
                        Icons.check_rounded,
                        size: 18,
                        color: _pageBlack,
                      ),
              ),
              const SizedBox(width: 6),
              const Text(
                'Done',
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                  color: _pageBlack,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
