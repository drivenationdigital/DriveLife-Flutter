import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:drivelife/api/moderation_api.dart';
import 'package:drivelife/providers/gallery_upload_provider.dart';
import 'package:drivelife/screens/events/events_manager_web.dart';
import 'package:drivelife/providers/points_provider.dart';
import 'package:drivelife/providers/upload_post_provider.dart';
import 'package:drivelife/widgets/points/points_reward.dart';
import 'package:drivelife/api/notifications_api.dart';
import 'package:drivelife/widgets/nav/chrome_visibility.dart';
import 'package:drivelife/screens/store/shop_screen.dart';
import 'package:drivelife/screens/discover/discover_map_screen.dart';
import 'package:drivelife/widgets/nav/dl_bottom_nav.dart';
import 'package:drivelife/widgets/nav/dl_top_tabs.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:drivelife/main.dart';
import 'package:drivelife/models/account_model.dart';
import 'package:drivelife/providers/account_provider.dart';
import 'package:drivelife/providers/location_access_provider.dart';
import 'package:drivelife/providers/pending_tags_provider.dart';
import 'package:drivelife/api/announcement_api.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/widgets/announcement_dialog.dart';
import 'package:drivelife/services/chat_readiness.dart';
import 'package:drivelife/services/supabase_session.dart';
import 'package:drivelife/services/unread_messages_watcher.dart';
import 'package:drivelife/providers/user_provider.dart';
import 'package:drivelife/routes.dart';
import 'package:drivelife/screens/auth/entity_switcher.dart';
import 'package:drivelife/screens/chat/SupabaseClasses.dart';
import 'package:drivelife/screens/places/coming_soon_screen.dart';
import 'package:drivelife/screens/tracks/tracks_screen.dart';
import 'package:drivelife/screens/clubs/groups_screen.dart';
// Kept imported: _buildGroups can be pointed back at MyClubsScreen
// in one line while the new list's sections are wired up.
// ignore: unused_import
import 'package:drivelife/screens/clubs/my_clubs_screen.dart';
import 'package:drivelife/widgets/interests_prompt.dart';
import 'package:drivelife/widgets/interests/brands_prompt.dart';
import 'package:drivelife/widgets/rate_prompt.dart';
import 'package:drivelife/screens/clubs/open_club_creator.dart';
import 'package:drivelife/screens/create-post/create_post_screen.dart';
import 'package:drivelife/screens/events/events_screen.dart';
import 'package:drivelife/screens/garage/add_vehicle_screen.dart';
import 'package:drivelife/screens/subscription/plus_screen.dart';
import 'package:drivelife/screens/places/places_screen.dart';
import 'package:drivelife/screens/profile/my_club_profile_view.dart';
import 'package:drivelife/config/feature_flags.dart';
import 'package:drivelife/screens/roads/add_road_screen.dart';
import 'package:drivelife/screens/roads/roads_list_screen.dart';
import 'package:drivelife/screens/media/new_gallery_screen.dart';
import 'package:drivelife/screens/watch/watch_screen.dart';
import 'package:drivelife/services/auth_service.dart';
import 'package:drivelife/services/firebase_messaging_service.dart';
import 'package:drivelife/utils/navigation_helper.dart';
import 'package:drivelife/widgets/coach_mark.dart';
import 'package:drivelife/widgets/shared_header_actions.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:provider/provider.dart';
import 'package:shimmer/shimmer.dart';
import 'posts_screen.dart';
import 'profile/profile_screen.dart';

class HomeTabs extends StatefulWidget {
  const HomeTabs({super.key});

  @override
  State<HomeTabs> createState() => _HomeTabsState();
}

class _HomeTabsState extends State<HomeTabs> with WidgetsBindingObserver {
  /// What the Watch coach mark points at. See [_showWhatsNew].
  final GlobalKey _watchTabKey = GlobalKey();

  // int _currentIndex = 0;
  AccountType? _lastAccountType;

  // Provider-backed current tab. All existing _currentIndex references keep working.
  int get _currentIndex => context.read<BottomNavProvider>().currentIndex;

  // Two levels of navigation, and they are not the same thing.
  //
  // The BOTTOM bar picks a destination: Home, Discover, Photos, Garage,
  // Account. The TOP row picks a section WITHIN Home: Garage, Events,
  // Places, Groups. Sections used to be bottom tabs, which is why the two
  // lists read as though they overlap — they no longer do.
  //
  // The first section is called Garage, not For You. "For You" has moved
  // down a level to the pill row inside it, where it names a feed; the
  // section above is where somebody's own cars live, so it says so.
  // BottomNavProvider.forYou still indexes it — that is a slot number,
  // not the label.
  static const List<DlTopTab> _homeTabs = [
    DlTopTab(label: 'Garage', icon: 'assets/app-icons/01-Home.svg'),
    DlTopTab(label: 'Events', icon: 'assets/app-icons/02-Events.svg'),
    DlTopTab(label: 'Places', icon: 'assets/app-icons/03-Venues.svg'),
    // Tracks before Businesses: one has somewhere to go, the other is still
    // a "coming soon" page.
    //
    // Cupertino glyphs because assets/app-icons has no flag or building.
    // They shared the Places pin until now, which told the user nothing
    // about either.
    DlTopTab(label: 'Tracks & Raceways', glyph: CupertinoIcons.flag),
    // Routes after Tracks: both are places to DRIVE rather than places
    // to be, and Tracks is the older of the two — a new section
    // shouldering past an established one in the row is a change
    // everybody notices and nobody asked for.
    DlTopTab(label: 'Routes', glyph: CupertinoIcons.arrow_turn_up_right),
    DlTopTab(label: 'Businesses', glyph: CupertinoIcons.building_2_fill),
    // Groups is not here: it is a bottom-bar destination again. Listing it
    // in both would mean two routes to the same screen, each with its own
    // scroll position and its own loaded list.
    // Reachable only here: the header's basket button went when the
    // header was rebuilt, so this is the shop's only way in.
    DlTopTab(label: 'Shop', icon: 'assets/app-icons/04-Basket.svg'),
  ];

  /// Which section of Home is showing. Only meaningful while the Home
  /// destination is selected.
  /// Which section of Home is showing.
  ///
  /// Held by the provider rather than here, so anything in the app can send
  /// the user to a section by name. See BottomNavProvider.openHomeSection.
  int get _homeTab => context.read<BottomNavProvider>().homeSection;

  void _setHomeTab(int section) =>
      context.read<BottomNavProvider>().openHomeSection(section);

  /// Drives the header, the section tabs and the bottom bar out of the way
  /// while somebody is reading, and brings them back when they scroll up or
  /// reach the top. Fed by the feed, which is the only thing long enough to
  /// warrant it.
  final ChromeVisibility _chrome = ChromeVisibility();

  /// Height of the header row.
  ///
  /// Taken from [_Header] rather than written out again. The two were
  /// separate constants "kept in sync by hand", which lasted until one of
  /// them changed: the sliver declared 52, the header drew 56, and every
  /// screen carrying it overflowed by exactly 4.
  static const double _headerHeight = _Header.height;

  /// True when the section below is drawing the chrome inside its own
  /// scroll view, so the shell must not draw it as well.
  ///
  /// Three sections do: the feed, Places and Tracks. Each hands its scroll
  /// view a floating sliver holding this header, which is the only way to
  /// move it without resizing the viewport underneath a finger.
  ///
  /// The rest are screens with no scroll view to put it in, so the shell
  /// draws it above them and it stays put.
  bool get _chromeIsInFeed {
    // Groups and Plus are destinations rather than sections of Home.
    // Groups draws the header inside its own scroll view as Places
    // does; Plus draws a header of its own instead. Either way the
    // shell must not draw one above, or there would be two.
    if (_currentIndex == _dGroups || _currentIndex == _dPlus) return true;

    return _currentIndex == _dHome &&
        const {
          BottomNavProvider.forYou,
          BottomNavProvider.events,
          BottomNavProvider.places,
          BottomNavProvider.tracks,
          // Routes draws the header in its own floating sliver, exactly
          // as Places and Tracks do. Leaving it out of this set is what
          // put TWO headers on the tab: the shell drew one above the
          // section and the section drew one inside itself.
          BottomNavProvider.routes,
        }.contains(_homeTab);
  }

  /// Whether the current destination draws edge to edge, under the status
  /// bar, with no app header above it.
  ///
  /// Discover is a map: a header and a status-bar spacer above it would cost
  /// ~110px of the thing the screen exists to show, and the map's own search
  /// bar already floats over the top. The bottom bar still floats over it, so
  /// the destination is reachable - this hides the chrome above the content,
  /// not the navigation.
  ///
  /// Such a destination handles its own insets. Discover's search bar sits in
  /// a SafeArea of its own; while the spacer below was also being drawn, the
  /// two stacked and left a gap the height of the status bar.
  ///
  /// Plus is here for a different reason: COLOUR. The spacer is a bare
  /// SizedBox, so it shows the shell's white scaffold whatever is below
  /// it - which left a white strip behind the clock and the battery over
  /// a page that is black to the top. Only the destination knows what
  /// colour belongs under the status bar, so Plus draws that area itself
  /// and puts its own SafeArea inside a black Scaffold.
  ///
  /// It also annotates the status bar icons light, which it has to: dark
  /// icons on black are invisible. See PlusScreen.
  bool get _isFullBleed =>
      _currentIndex == _dDiscover || _currentIndex == _dPlus;

  /// Shared by every piece of chrome, so the header, the section tabs and
  /// the bottom bar leave and return as one movement rather than three.
  /// Slow enough to read as the chrome moving rather than appearing.
  ///
  /// The quick version popped: at 240ms a header is simply there on the next
  /// glance, which is what makes it feel like a layout jump rather than a
  /// piece of the interface arriving.
  static const Duration _chromeDuration = Duration(milliseconds: 420);

  /// Decelerating, so it settles rather than stopping dead — the part that
  /// separates "slid into place" from "snapped".
  static const Curve _chromeCurve = Curves.easeOutCubic;

  /// Destinations, in bottom-bar order.
  static const int _dHome = BottomNavProvider.home;
  static const int _dDiscover = BottomNavProvider.discover;
  static const int _dGroups = BottomNavProvider.groups;
  static const int _dWatch = BottomNavProvider.watch;
  static const int _dPlus = BottomNavProvider.plus;

  /// The destinations whose scrolling is allowed to move the bottom bar.
  ///
  /// ── WHY THIS IS A LIST AND NOT "ANY OF THEM" ────────────────────
  ///
  /// A screen can only hide the bar if it REPORTS its scrolling — it
  /// has to be handed [_chrome] and hand it every notification. A
  /// screen that does not, and a screen that does nothing but sit
  /// there, look identical from here: both simply never say anything.
  ///
  /// Without this set, the bar would slide away on whichever screen
  /// happened to report last and then stay away on one that cannot
  /// bring it back.
  ///
  /// So it is kept by hand, and adding a destination to it is the
  /// SECOND half of wiring one up. Media was handed the chrome and
  /// left out of here, which is why its bar still would not move.
  // Plus IS in here, and only because it does the second half: it
  // wraps its TabBarView in a NotificationListener feeding _chrome.
  // Drawing its own header instead of taking the shell's is a
  // separate question from whether it reports its scrolling.
  /// Destinations where the bottom bar slides away as you scroll.
  ///
  /// Plus is NOT one: it has no bar to slide. See the
  /// bottomNavigationBar below.
  static const Set<int> _barFollowsScroll = {_dHome, _dGroups, _dWatch};

  // Garage is a destination again, in the slot Account used to hold. The
  // profile is no longer a tab at all — it is the avatar in the header.
  void _setIndex(int index) {
    if (index == _dDiscover && !_discoverOpened) {
      setState(() => _discoverOpened = true);
    }
    context.read<BottomNavProvider>().setIndex(index);
  }

  final GlobalKey<PostsScreenState> _postsScreenKey =
      GlobalKey<PostsScreenState>();

  final _authService = AuthService();

  List<Widget> _screens = [];

  @override
  void dispose() {
    _unread?.dispose();
    _chrome.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _loadNotificationCount();
      _loadPoints();

      // Messages that arrived while the app was away. The realtime
      // subscription is torn down in the background, so coming back is
      // the one moment the badge is guaranteed stale.
      _unread?.refresh();
    }
  }

  @override
  void initState() {
    super.initState();

    // Notifications arrive while the app is in the background, so the count
    // is re-read on the way back rather than only at launch.
    WidgetsBinding.instance.addObserver(this);
    _loadNotificationCount();

    // Give the background upload providers somewhere to announce
    // points. They publish long after the composer has gone, so they
    // cannot show a dialog themselves — they queue, and this shell
    // shows it on the next build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;

      final points = context.read<PointsProvider>();

      context.read<UploadPostProvider>().points = points;
      context.read<GalleryUploadProvider>().points = points;

      // ── A TAP THAT ARRIVED BEFORE THERE WAS ANYWHERE TO GO ────────
      //
      // openTarget() queues the target when navigatorKey has no state
      // yet, which is every tap that launches the app from cold or
      // wakes it from the background — the handler runs before this
      // shell is built.
      //
      // Nothing was calling this, so those taps were queued and never
      // replayed: the notification appeared to do nothing, and only a
      // hot restart opened it, because that re-runs the cold-start read
      // and finds it again.
      //
      // Here because this is the first point at which a navigator
      // exists, and harmless when there is nothing queued.
      FirebaseMessagingService.flushPendingDeepLink();
    });

    // After the first frame. A provider read in initState works, but
    // this one kicks off a request whose result calls notifyListeners,
    // and notifying while the tree is still building is the classic
    // way to get "setState() or markNeedsBuild() called during build".
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadPoints());

    // One frame later than the others, deliberately: the nav bar has
    // to have been laid out before its Watch item has a position to
    // point at, and a tip measured during the first frame gets a zero
    // rect and skips itself - permanently, because it has already
    // been marked as seen by then.
    WidgetsBinding.instance.addPostFrameCallback((_) => _showWhatsNew());

    _buildScreens();
    _reloadUserData();

    // Single source of truth — checks once, all screens read from it
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        context.read<LocationAccessProvider>().refresh();
        // What the Photos tab badge counts. Loaded once on launch rather than
        // when the tab is opened, since the whole point is to say there is
        // something there before anyone goes looking.
        context.read<PendingTagsProvider>().refresh();
        FirebaseMessagingService.flushPendingDeepLink();
      }
    });

    // A one-time notice, if the server has one for this account.
    //
    // Last in initState and behind its own frame callback, so it opens
    // over a shell that has already drawn. It is also the only thing
    // here that can put a modal on screen, which is why it goes after
    // the deep-link flush — a notification tapped from the lock screen
    // should land on its destination, not behind a dialog.
    WidgetsBinding.instance.addPostFrameCallback((_) => _showAnnouncement());
  }

  /// Show the pending announcement, once, if there is one.
  ///
  /// Everything about whether to show it lives on the server: whether this
  /// account is old enough for the notice to be true of it, and whether it
  /// has already been dismissed. The app asks and obeys.
  ///
  /// Silent on every failure. A notice that could not be fetched waits
  /// until the next launch, which is exactly what a server-side dismissal
  /// buys over a local flag.
  Future<void> _showAnnouncement() async {
    final announcement = await AnnouncementApi.pending();

    if (announcement != null && mounted) {
      await AnnouncementDialog.present(context, announcement);
    }

    if (!mounted) return;

    // AFTER the announcement, never beside it. Two sheets racing for
    // the same screen is how one of them ends up behind the other, and
    // a notice somebody has not read yet is not the moment to ask them
    // a question.
    //
    // InterestsPrompt decides for itself whether anybody needs asking,
    // so this is a call rather than a condition — one definition of
    // "has not answered", in the widget that acts on it.
    await InterestsPrompt.maybeShow(context);

    if (!mounted) return;

    // Then brands, if they still need asking.
    //
    // After the interests one and never beside it, for the reason
    // above: two sheets racing for the same screen leaves one behind
    // the other. In practice almost nobody sees both — the interests
    // prompt is for accounts older than that question, the brands one
    // for accounts older than this one — but the order has to be
    // defined for the few who are old enough for both.
    //
    // It decides for itself whether anybody needs asking, keyed on
    // brandsAnswered rather than an empty list; see BrandsPrompt.
    await BrandsPrompt.maybeShow(context);

    if (!mounted) return;

    // And last of all, the rating. Last because it is the only one of
    // these that asks for something rather than asking something: a
    // person who has just been handed two questions is not the person
    // to ask for a favour, and it is the one that can wait - it waits
    // two days by design anyway.
    await RatePrompt.maybeShow(context);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

    final accountManager = Provider.of<AccountManager>(context, listen: false);
    final currentAccount = accountManager.activeAccount;

    // Rebuild screens if account type changed
    final currentAccountType = currentAccount?.accountType;

    if (currentAccountType != _lastAccountType) {
      _lastAccountType = currentAccountType;
      _buildScreens();
    }
  }

  // After your WordPress login succeeds and you have a WP JWT:
  Future<void> onWordPressLoginSuccess(String wordpressJwt) async {
    print(
      '[HomeTabs] Supa onWordPressLoginSuccess called with JWT: $wordpressJwt',
    );
    // Exchange for a Supabase token
    await SupabaseTokenManager.fetchAndStore(wordpressJwt);
  }

  Future<void> _buildScreens() async {
    // ✅ Await the token BEFORE building any screens
    // if (currentAccount != null && currentAccount.token != '') {
    //   await onWordPressLoginSuccess(currentAccount.token);
    // }

    // Order must match the items in _buildBottomNav, and the indices named
    // by the _d* constants above.
    final screens = <Widget>[
      // A placeholder. Home is rebuilt in build() instead, because the
      // section it shows changes and a widget stored here would keep the
      // index it was constructed with — which is why the top tabs did
      // nothing: the tap changed _homeTab, and the frozen IndexedStack
      // carried on showing the section it was built with.
      const SizedBox.shrink(),
      // A placeholder, and it has to be here rather than just commented
      // out: every entry below it is addressed by its position, so dropping
      // the slot silently moved Groups onto Photos, Photos onto Account and
      // Account off the end of the list. Discover itself is built in
      // build() — see [_buildDiscover].
      const SizedBox.shrink(),

      // Groups, back as its own destination rather than a section of Home.
      // A placeholder. Groups is rebuilt every frame in
      // _buildDestinations() because it carries the shell's header, which
      // has a live notification badge on it — captured once here it would
      // never update.
      const SizedBox.shrink(),
      // Handed the shell's scroll listener like every other
      // destination. Without it this screen scrolled in silence and
      // the bottom bar sat there through all of it.
      // ── WATCH, WHERE THE MEDIA TAB USED TO BE ──────────────────
      //
      // Same slot, same feature flag, same position in the bar - the
      // order here and the constants in BottomNavProvider are matched
      // by INDEX, so swapping the screen rather than moving the slot
      // is what keeps every other destination where it was.
      //
      // MediaScreen is still reachable on its route (routes.dart) and
      // still owns the video sections; it is simply not a tab any
      // more. See kShowGallerySections in media_screen.dart for what
      // is parked inside it.
      if (FeatureFlags.mediaTab)
        // Handed the shell's scroll listener like every other
        // destination. Without it this screen scrolled in silence and
        // the bottom bar sat there through all of it.
        WatchScreen(chrome: _chrome)
      else
        const SizedBox.shrink(),

      // A placeholder: the garage is rebuilt every frame in
      // _buildDestinations, because it carries the shell's header and that
      // header has a live notification badge on it.
      const SizedBox.shrink(),
    ];

    if (mounted) setState(() => _screens = screens);
  }

  /// The destinations, in bottom-bar order.
  ///
  /// Asserted against the number of items in the bar, because the two are
  /// matched by position and nothing else. Getting them out of step does not
  /// fail loudly — it silently shifts every destination after the gap onto
  /// its neighbour's tab and drops the last one off the end, which is
  /// exactly what a missing placeholder here did once already.
  /// Groups, with the shell's chrome inside its own scroll views.
  ///
  /// Built here rather than in [_buildScreens] for the same reason Home
  /// is: the header it is handed carries a notification badge and the
  /// theme, and a widget captured once into a cached list never sees
  /// either change.
  Widget _buildGroups(ThemeProvider theme) {
    // The redesigned list. MyClubsScreen is still in the tree and still
    // works — swap this one line back to compare them, or to fall back
    // if the new one is missing something while its sections are still
    // being wired to real data.
    return GroupsScreen(
      chrome: _chrome,
      header: _buildChrome(theme),
      headerHeight: _chromeHeight,
    );
  }

  /// DriveLife Plus: the member section, or the paywall for everybody
  /// else — PlusScreen decides which.
  ///
  /// Keyed by account for the same reason the garage was: the card at
  /// the top carries the member's own name, and a State that survives
  /// an account switch would show the previous person's.
  ///
  /// Unlike the garage it is NOT handed the shell's chrome. It draws
  /// its own black header with the PLUS wordmark, which is the whole
  /// point of the section looking the way it does.
  Widget _buildPlus() {
    final user = context.watch<AccountManager>().activeAccount?.user;

    return PlusScreen(
      key: ValueKey('plus-${user?.id ?? 'none'}'),
      // NOT handed the shell's chrome. There is no bottom bar on this
      // destination to slide, and feeding scrolls into _chrome from
      // here would hide the bar for every OTHER destination - leaving
      // Plus with a scroll down would land on a Home with no bar until
      // something scrolled it back up.
    );
  }

  Widget _buildDestinations(ThemeProvider theme) {
    final destinations = <Widget>[
      // Rebuilt every frame so it tracks _homeTab. The sections inside keep
      // their state regardless: Flutter reconciles them by type and
      // position, and the feed carries a key.
      // Positional, and matched to BottomNavProvider's constants by
      // the assert below. The order here IS the order on the bar.
      _buildHome(theme),
      // Watch is second now. It is the only one taken from _screens
      // rather than built here - see the note on _screens - so the
      // skip stays where it is and only its POSITION in this list
      // moved.
      ..._screens.skip(3).take(1),
      _buildPlus(),
      _buildDiscover(),
      _buildGroups(theme),
    ];

    assert(
      destinations.length == _navItemCount,
      'The bottom bar has $_navItemCount items but there are '
      '${destinations.length} destinations. They are matched by position, so '
      'a mismatch sends taps to the wrong screen.',
    );

    return IndexedStack(index: _currentIndex, children: destinations);
  }

  /// How many items the bottom bar shows. Kept beside the [_d*] constants it
  /// has to agree with.
  static const int _navItemCount = BottomNavProvider.destinationCount;

  /// How many notifications are unread.
  ///
  /// The bell had no badge at all — the count endpoint and its Dart method
  /// both existed, but the only caller was shared_header_actions.dart, the
  /// header this one replaced. So it was not broken so much as never
  /// reconnected.
  int _notificationCount = 0;

  /// Re-reads the unread count.
  ///
  /// Called on launch, when the app comes back to the foreground, and on
  /// returning from the notifications screen — which marks everything read,
  /// so without that last one the badge would sit there after being cleared.
  Future<void> _loadNotificationCount() async {
    final count = await NotificationsAPI.getNotificationCount();
    if (!mounted || count == _notificationCount) return;
    setState(() => _notificationCount = count);
  }

  /// The spendable balance shown in the header.
  ///
  /// Zero for everybody today: the endpoints are live but nothing awards
  /// points yet, so the pill reads 0 rather than being hidden. Showing
  /// it is what tells somebody the thing exists — a pill that appears
  /// the first time they earn a point is a feature they never knew was
  /// coming.
  /// Ask the provider for a fresh balance.
  ///
  /// The number itself is no longer held here: it moved to
  /// PointsProvider so that the screens which EARN points can update
  /// the header, which they had no way to reach from inside a pushed
  /// route. This just pokes it at the two moments the shell knows
  /// about — launch and coming back from the background.
  void _loadPoints() {
    if (!mounted) return;

    final points = context.read<PointsProvider>();

    points.refresh();

    // What each action is worth, for the Create sheet's tiles. Once per
    // launch — it only changes when somebody edits the server.
    points.loadRules();
  }

  /// Show any reward a background upload has queued.
  ///
  /// The shell is the only place this can happen: posts and galleries
  /// are published by providers that outlive the screen that started
  /// them, so there is no composer left to put the dialog on.
  ///
  /// Guarded by [_showingReward] because build runs on every provider
  /// tick and an award sits in the queue until it has been shown —
  /// without it, one post would stack a dialog per rebuild.
  void _showQueuedReward(PointsProvider points) {
    if (_showingReward || points.pendingPoints <= 0) return;

    _showingReward = true;

    final amount = points.pendingPoints;
    final reason = points.pendingReason ?? '';

    // Cleared before showing, not after: the dialog awaits, and a
    // rebuild during it would otherwise see the award still pending.
    points.clearPendingReward();

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) {
        _showingReward = false;
        return;
      }

      await PointsReward.show(context, points: amount, reason: reason);

      if (mounted) setState(() {});
      _showingReward = false;
    });
  }

  /// A reward dialog is on screen or about to be.
  bool _showingReward = false;

  /// Whether Discover has ever been opened.
  ///
  /// Everything in the IndexedStack is built whether or not it is the one
  /// showing, and Discover is a native Mapbox view: built on launch it
  /// loads a style and starts pulling tiles for a page nobody has asked for,
  /// and — because its page tour fires when the style finishes loading — it
  /// put that tour on top of the home feed.
  ///
  /// So it is built on first visit and kept afterwards, which also means
  /// someone who never opens Discover never pays for a map.
  bool _discoverOpened = false;

  /// The Discover destination, once it has been asked for.
  Widget _buildDiscover() =>
      _discoverOpened ? const DiscoverMapScreen() : const SizedBox.shrink();

  /// The Home destination: four sections behind the top tab row.
  ///
  /// An IndexedStack, not a switch or an AnimatedSwitcher: each section keeps
  /// its scroll position, its loaded pages and its controllers while the
  /// others are off screen. Animating the content would mean rebuilding it,
  /// and losing a feed's place to gain a cross-fade is a bad trade. The
  /// movement lives in the tab row instead, which is where the eye is.
  /// Header and section tabs, as one block.
  ///
  /// Either handed to the feed to live inside its scroll view, or drawn above
  /// the content for destinations that have no feed to put it in. One builder
  /// so the two cannot drift apart.
  Widget _buildChrome(ThemeProvider theme) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildHeader(theme),
        if (_currentIndex == _dHome)
          DlTopTabs(
            tabs: _homeTabs,
            currentIndex: _homeTab,
            onChanged: _setHomeTab,
          ),
      ],
    );
  }

  /// How tall [_buildChrome] is, which a sliver header has to know up front.
  double get _chromeHeight =>
      _headerHeight + (_currentIndex == _dHome ? DlTopTabs.height : 0);

  /// The inbox, or a prompt to sign in.
  ///
  /// Built per frame rather than held in a field so that signing in or
  /// switching account rebuilds it against the new user — the inbox is
  /// keyed on a user id and would otherwise keep showing the old one's
  /// conversations until the whole shell was rebuilt.
  Widget _buildHome(ThemeProvider theme) {
    final sections = <Widget>[
      // The chrome rides inside the feed's own scroll view, so the
      // scroll moves it. It used to collapse in a Column above the feed,
      // which changed the viewport's height on every frame of the
      // animation — and a viewport that resizes during a drag keeps
      // correcting its own offset, which is what made the top of the feed
      // feel heavy and stutter.
      PostsScreen(
        key: _postsScreenKey,
        chrome: _chrome,
        header: _buildChrome(theme),
        headerHeight: _chromeHeight,
      ),
      EventsScreen(
        chrome: _chrome,
        header: _buildChrome(theme),
        headerHeight: _chromeHeight,
      ),
      VenuesScreen(
        chrome: _chrome,
        header: _buildChrome(theme),
        headerHeight: _chromeHeight,
      ),

      // Tracks have their own screen and their own endpoints. They were
      // briefly the venues screen with a post type argument, which listed
      // the user's venues under "My tracks" and could not open any of them.
      TracksScreen(
        chrome: _chrome,
        header: _buildChrome(theme),
        headerHeight: _chromeHeight,
      ),

      // The same screen the create menu pushes, handed the shell's
      // chrome instead of drawing an app bar of its own. See
      // RoadsListScreen: the difference between a section and a screen
      // is entirely the header.
      //
      // Its POSITION has to match BottomNavProvider.routes. These two
      // lists are matched by index and nothing else.
      RoadsListScreen(
        chrome: _chrome,
        header: _buildChrome(theme),
        headerHeight: _chromeHeight,
      ),

      // There is no `businesses` post type in WordPress yet, so this says
      // so rather than running a search that can only ever come back empty.
      // "No businesses found" reads as "none near you"; this reads as what
      // is actually true. Swap it for a VenuesScreen(postType: 'businesses')
      // — the server already accepts that — the day the post type exists.
      const ComingSoonScreen(title: 'Businesses'),

      // No app bar of its own: the shell above already supplies one, and
      // the shop's own carries a back button that would pop the shell.
      const ShopScreen(),
    ];

    assert(
      _homeTabs.length == BottomNavProvider.sectionCount,
      'Home has ${_homeTabs.length} tabs but BottomNavProvider names '
      '${BottomNavProvider.sectionCount}. Anything navigating by name would '
      'land on the wrong one.',
    );
    assert(
      sections.length == _homeTabs.length,
      'Home has ${_homeTabs.length} tabs but ${sections.length} sections. '
      'They are matched by position, so a mismatch shows the wrong one.',
    );

    return IndexedStack(index: _homeTab, children: sections);
  }

  /// Keeps the unread-message badge current while the inbox is shut.
  ///
  /// The inbox used to be a Home section and so was always built, its
  /// notifier pushing counts whether anybody was looking or not. It is
  /// a pushed screen now, so this holds the one number that has to
  /// outlive it. Remade per account: the badge counts this account's
  /// messages.
  UnreadMessagesWatcher? _unread;
  int? _unreadFor;

  void _syncUnreadWatcher() {
    final accounts = context.read<AccountManager>();
    final id = accounts.activeUser?.id;

    if (id == _unreadFor) return;

    _unreadFor = id;
    _unread?.dispose();
    _unread = null;

    if (id == null) return;

    final provider = context.read<UnreadCountProvider>();

    // The session FIRST, and awaited. Supabase is initialised in main()
    // with the publishable key, which is the anonymous role — the
    // user's own token is a separate step that nothing did outside the
    // inbox. Starting the watcher before it lands means a count
    // fetched as anon, and a realtime socket subscribed as anon, which
    // is subscribed and silent.
    //
    // Clearing first because the token names a user and this runs on
    // every switch.
    SupabaseSession.clear();

    // One account's blocks are not another's, and the cached set is keyed
    // on nothing — so switching without this shows the previous account's
    // blocks on the new one's threads.
    ModerationAPI.forgetBlocked();

    // Readiness is cached per conversation and the announcement is made
    // once per user, so both have to be dropped when the user changes.
    ChatReadiness.forget();

    SupabaseSession.ensure(accounts).then((ready) {
      if (!ready) return;

      // Tells everybody else that this user's app can open an envelope,
      // which is what lets their clients start sealing to this one.
      //
      // Here rather than on the chat screen because it is a property of
      // the BUILD, not of having opened chat — somebody who never looks
      // at their inbox can still read a sealed message perfectly well,
      // and leaving them unannounced would keep their threads in
      // plaintext for no reason.
      //
      // Deliberately not awaited: nothing on this screen depends on it,
      // and a failure only means other people keep sending plaintext.
      ChatReadiness.announce('$id');

      if (!mounted || _unreadFor != id) return;

      final watcher = UnreadMessagesWatcher(
        myUserId: '$id',
        provider: provider,
      );

      _unread = watcher;
      watcher.start();
    });
  }

  /// Which account UserProvider was last loaded for.
  ///
  /// UserProvider holds the second answer to "who is signed in", and it
  /// was loaded once in initState and never again — so after switching
  /// account every screen reading it saw the previous one. The garage
  /// was the visible symptom because its whole job is "my vehicles",
  /// but 30-odd screens read the same provider.
  int? _userDataFor;

  void _reloadUserData() {
    final active = context.read<AccountManager>().activeUser?.id;
    _userDataFor = active;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<UserProvider>().loadUser();
    });
  }

  /// Reload it when the active account changes.
  ///
  /// Called from build, which already watches AccountManager for the
  /// header avatar, so a switch brings us back here anyway. Guarded on
  /// the id so this is a comparison on most frames and a fetch on
  /// almost none.
  void _syncUserDataToAccount() {
    final active = context.read<AccountManager>().activeUser?.id;
    if (active == _userDataFor) return;

    _reloadUserData();
  }

  // ignore: unused_element
  void _loadManagedEntities() async {
    final accountManager = Provider.of<AccountManager>(context, listen: false);
    final authService = AuthService();

    final activeAccount = accountManager.activeAccount;

    // ✅ Only load if we're on a USER account (not club/venue)
    if (activeAccount == null || !activeAccount.isUserAccount) {
      print('⏭️ Skipping entity load - not a user account');
      return;
    }

    final user = activeAccount.user;
    final token = await authService.getToken();

    if (token == null) return;

    // ✅ Check if we already have entities for this user
    final existingEntities = accountManager.getEntitiesForUser(user.id);

    if (existingEntities.isNotEmpty) {
      print(
        '✅ Already have ${existingEntities.length} entities for user ${user.id}',
      );
      // return;
    }

    print('🔄 Loading managed entities for user ${user.id}');
    await accountManager.loadManagedEntities(user.id, token);
  }

  /// Open the events manager, the same way My Events does.
  ///
  /// Mirrors _openEventsManager in events_screen.dart, including the
  /// failure message: the manager is a web view behind a scoped
  /// dashboard token, and a token that cannot be minted leaves nothing
  /// on screen at all unless somebody says so.
  Future<void> _openEventsManager() async {
    final opened = await EventsManagerWeb.open(context);

    if (opened || !mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Could not open the events manager. Please try again.'),
      ),
    );
  }

  /// The Create sheet behind the header's plus button.
  ///
  /// A grid of cards rather than a list of rows: these are six equal choices
  /// made a few times a week, and a stacked list made them read as a settings
  /// menu — the eye has to travel the whole column to find the one it wants.
  void _showAddMenu(ThemeProvider theme) {
    final accountManager = Provider.of<AccountManager>(context, listen: false);

    // The amounts, from the server. These were four hardcoded numbers
    // and all four were wrong after the rewards were reduced.
    final rules = Provider.of<PointsProvider>(context, listen: false).rules;

    final isUser = accountManager.activeAccount?.isUserAccount ?? false;

    showModalBottomSheet(
      context: context,
      backgroundColor: theme.cardColor,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) {
        // Club and vehicle belong to a person, not to a club or venue account;
        // an event or a venue can be made by either.
        final actions = <_CreateAction>[
          if (isUser)
            _CreateAction(
              label: 'Add Post',
              points: rules.amountFor('post_added'),
              icon: Icons.image_outlined,
              onTap: () => NavigationHelper.navigateTo(
                context,
                const CreatePostScreen(),
              ),
            ),
          // Straight onto the Spotted tab. The destination is the same
          // screen as Add Post, which is why it sits beside it: a spot
          // IS a post, with one extra field. It used to pay three times
          // as much; the two are level now.
          if (isUser)
            _CreateAction(
              label: 'Add Vehicle Spot',
              points: rules.amountFor('spot_added'),
              icon: Icons.photo_camera_outlined,
              onTap: () => NavigationHelper.navigateTo(
                context,
                const CreatePostScreen(startAsSpot: true),
              ),
            ),
          if (isUser)
            _CreateAction(
              label: 'Add Gallery',
              points: rules.amountFor('gallery_added'),
              icon: Icons.collections_outlined,
              onTap: () => NavigationHelper.navigateTo(
                context,
                const NewGalleryScreen(),
              ),
            ),
          if (isUser)
            _CreateAction(
              label: 'Add Vehicle',
              points: rules.amountFor('vehicle_added'),
              icon: Icons.directions_car_outlined,
              onTap: () => NavigationHelper.navigateTo(
                context,
                const AddVehicleScreen(),
              ),
            ),
          if (isUser)
            _CreateAction(
              label: 'Add Group',
              subtitle: 'For clubs & interests',
              svg: 'assets/app-icons/07-groups.svg',
              onTap: _createClub,
            ),
          // Add, not browse. The list has a tab of its own now, so
          // a menu item that opened it would be a second route to the
          // same screen with its own scroll position — and this menu
          // is for making things, which drawing a road is.
          if (FeatureFlags.drivingRoads)
            _CreateAction(
              // No '+'. Every card in this menu adds something and
              // none of the others announces it; a plus here read as
              // a second button inside the one being tapped.
              label: 'Add Route',
              subtitle: 'Roads worth driving',
              icon: Icons.add_road_outlined,
              onTap: () =>
                  NavigationHelper.navigateTo(context, const AddRoadScreen()),
            ),
          _CreateAction(
            label: 'Event Manager',
            subtitle: 'For organisers',
            icon: Icons.calendar_today_outlined,
            // The MANAGER, the same place My Events sends organisers.
            // It used to call openEventEditor(), which is the create-an-
            // event composer — a different screen from the one the
            // label names, and not what somebody picking "Event
            // Manager" is asking for.
            onTap: _openEventsManager,
          ),
          // Last, because it reads a tag rather than making
          // anything. That used to be said with a gold border as
          // well as with the position, and the border was doing the
          // shouting - the menu now looks like one set of cards,
          // which is what it is.
          _CreateAction(
            label: 'Scan QR Code',
            subtitle: 'DriveLife tag',
            svg: 'assets/app-icons/header-qr.svg',
            onTap: () => SharedHeaderIcons.scanQrCode(context),
          ),
          // Add Venue has gone from this menu. CreateVenueScreen is
          // untouched and still reachable from Places; it just has no
          // entry point here.
          // Add News has gone from this menu. It was admin-only
          // and the screen it opened is untouched — CreateNewsScreen
          // just has no entry point here any more.
        ];

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 18),
                    decoration: BoxDecoration(
                      color: Colors.grey.shade300,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),

                Row(
                  children: [
                    Text(
                      'Create',
                      style: TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w800,
                        color: theme.textColor,
                      ),
                    ),
                    const Spacer(),
                    InkWell(
                      onTap: () => Navigator.pop(sheetContext),
                      customBorder: const CircleBorder(),
                      child: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.grey.shade200,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.close,
                          size: 20,
                          color: theme.textColor,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),

                LayoutBuilder(
                  builder: (context, constraints) {
                    // Two per row, worked out from the width actually
                    // available so an odd number of actions leaves a
                    // half-width gap rather than stretching the last card.
                    const gap = 12.0;
                    final cardWidth = (constraints.maxWidth - gap) / 2;

                    return Wrap(
                      spacing: gap,
                      runSpacing: gap,
                      children: [
                        for (final action in actions)
                          SizedBox(
                            width: cardWidth,
                            child: _CreateCard(
                              action: action,
                              theme: theme,
                              onTap: () {
                                Navigator.pop(sheetContext);
                                action.onTap();
                              },
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Picking a club type comes first, and only then the edit screen.
  /// Moved to openClubCreator, which the "Run a club?" card on the home
  /// page calls too — the sheet and the screen after it are a pair, and
  /// two copies of that pair is one copy too many.
  Future<void> _createClub() => openClubCreator(context);

  // Default app bar for all tabs
  Widget _buildHeader(ThemeProvider theme) {
    // Watched once for the whole header rather than per field, so the
    // balance and the loaded flag can never disagree about which
    // snapshot they came from.
    final points = context.watch<PointsProvider>();

    // A post or gallery that finished in the background may have left
    // a reward waiting. Checked here because this is already the one
    // place the shell watches the provider.
    _showQueuedReward(points);

    return _Header(
      // Left, not centred. The logo is the app saying where you are; a
      // centred one competes with the section row below it for the eye.
      //
      // The flag alone, not the wordmark. The points pill is new and
      // needs room, and of the two the mark is what identifies the app
      // — the word "DRIVELIFE" next to it was saying the same thing a
      // second time.
      title: SvgPicture.asset('assets/logo-flag-black.svg', height: 26),
      actions: [
        // Points. Tapping opens the leaderboard.
        //
        // First in the row because it is the only one carrying a number
        // somebody might want to read rather than an action they might
        // want to take.
        _PointsPill(
          points: points.current,
          loaded: points.loaded,
          onTap: () async {
            await Navigator.pushNamed(context, AppRoutes.points);
            // Re-read on the way back: the screen itself refreshes, and
            // a balance that changed there should not be stale up here.
            _loadPoints();
          },
        ),
        const SizedBox(width: 8),
        _RoundAction(
          child: iconSvg(
            'assets/app-icons/header-plus.svg',
            theme,
            size: 18,
            alwaysActive: true,
          ),
          onTap: () => _showAddMenu(theme),
        ),
        const SizedBox(width: 8),
        // Messages, not notifications. Both live behind this one icon
        // now — MessagesScreen is the two of them behind tabs — so the
        // badge is the two counts added together. Splitting them across
        // two badges was two things to check and no way to tell at a
        // glance whether either wanted you.
        _RoundAction(
          child: _BadgedIcon(
            count:
                _notificationCount + context.watch<UnreadCountProvider>().count,
            color: theme.primaryColor,
            // A tray, not a speech bubble. This opens messages AND
            // notifications, and a bubble promises only the first — an
            // inbox is the thing that holds both.
            child: const Icon(
              CupertinoIcons.tray,
              size: 19,
              color: Color(0xFF111111),
            ),
          ),
          onTap: () async {
            await Navigator.pushNamed(context, AppRoutes.messages);
            // Both halves of the badge. The notifications tab marks
            // everything read on its way in, and opening a conversation
            // clears its unread count — so neither number survives the
            // trip and both have to be re-read.
            await _loadNotificationCount();
            await _unread?.refresh();
          },
        ),
        const SizedBox(width: 8),

        // The account, where Search used to be. Search has not gone
        // anywhere — it is the Discover destination in the bar below.
        //
        // Tap opens your own profile, long-press the account switcher, which
        // is what the avatar did when it was a tab.
        _HeaderAccount(
          onTap: _openOwnProfile,
          onLongPress: _showAccountSwitcher,
        ),
        const SizedBox(width: 16),
      ],
    );
  }

  /// Opens the signed-in account's own profile.
  ///
  /// Pushed as a route rather than shown as a tab: the profile stopped
  /// being a destination when the avatar moved up here.
  void _openOwnProfile() {
    final account = Provider.of<AccountManager>(
      context,
      listen: false,
    ).activeAccount;

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => (account?.isClubAccount ?? false)
            ? ClubProfileScreen()
            : ProfileScreen(),
      ),
    );
  }

  void _showAccountSwitcher() {
    // _loadManagedEntities();

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => const EntitySwitcherSheet(),
    );
  }

  Widget iconSvg(
    String assetName,
    ThemeProvider? themeProvider, {
    double size = 24,
    bool isActive = false,
    bool alwaysActive = false, // NEW: Force active color even if not selected
  }) {
    return SvgPicture.asset(
      assetName,
      width: size,
      height: size,
      colorFilter: ColorFilter.mode(
        isActive
            ? (themeProvider?.primaryColor ?? Colors.black)
            : alwaysActive
            ? Colors.black
            : Colors.grey,
        BlendMode.srcIn,
      ),
    );
  }

  Widget _buildBottomNav(ThemeProvider theme) {
    Widget svg(String asset, bool selected) => iconSvg(
      asset,
      theme,
      size: 24,
      isActive: selected,
      alwaysActive: selected,
    );

    return DlBottomNav(
      currentIndex: _currentIndex,
      onChanged: (index) {
        final current = _currentIndex;

        // Tapping Home when already on Home returns the feed to the top.
        // The account switcher used to hang off the same gesture on the
        // Account tab; it is a long-press on the header avatar now.
        if (index == _dHome && current == _dHome) {
          if (_homeTab == 0) {
            _postsScreenKey.currentState?.scrollToTopAndRefresh();
          } else {
            // Not on the feed: "home" means the first section first.
            _setHomeTab(BottomNavProvider.forYou);
          }
          HapticFeedback.lightImpact();
          return;
        }

        // A new destination starts with its chrome showing. The one being
        // left may have hidden it, and nothing but the feed knows how to
        // bring it back — so a Garage tab with no header would be stuck.
        _chrome.reset();
        _setIndex(index);
      },
      items: [
        // Order, and the constants in BottomNavProvider, must stay in
        // step: the bar hands its tapped POSITION to _setIndex, and the
        // assert below is what catches the two drifting apart.
        DlNavItem(
          label: 'Home',
          icon: (sel) => svg('assets/nav-icons/01-home.svg', sel),
        ),
        DlNavItem(
          label: 'Watch',
          // app-icons, NOT nav-icons - the same split as Discover
          // above. pubspec declares these one file at a time, so a
          // typo here is a missing asset at runtime rather than a
          // build error.
          //
          // Capital V, matching the file on disk: asset lookups are
          // case-sensitive once bundled, whatever Windows does
          // locally.
          icon: (sel) => svg('assets/app-icons/07_Video.svg', sel),
          // Pointed at once, by the coach mark that introduces the
          // tab. See _showWhatsNew.
          pointerKey: _watchTabKey,
        ),
        DlNavItem(
          label: 'Plus',
          // ── A MATERIAL GLYPH, NOT AN SVG ──────────────────────
          //
          // There is no Plus icon in assets/nav-icons yet, and
          // pointing at a missing asset throws before the first frame
          // rather than drawing nothing. A premium glyph from the
          // bundled font is the honest stand-in until artwork lands.
          //
          // shortcut: swap for the real nav icon when it is drawn.
          //
          // Tinted by hand because it is not an SvgPicture and so
          // cannot go through `svg` above. Same two colours that
          // helper uses, so this item does not stand out from the
          // four around it.
          icon: (sel) => Icon(
            Icons.workspace_premium_rounded,
            size: 24,
            color: sel ? theme.primaryColor : Colors.grey,
          ),
        ),
        DlNavItem(
          label: 'Map',
          // app-icons, NOT nav-icons. The Discover icon lives with the
          // older set and pubspec declares it by full path; nav-icons
          // has no Discover, and pointing at a missing asset throws
          // before the first frame rather than drawing nothing.
          //
          // Capital D, matching the file on disk — asset lookups are
          // case-sensitive once bundled, whatever Windows does locally.
          icon: (sel) => svg('assets/app-icons/03_Discover.svg', sel),
        ),
        DlNavItem(
          label: 'Groups',
          icon: (sel) => svg('assets/nav-icons/04-groups.svg', sel),
        ),
        // No Search item. It moved to the For You pill row — see
        // _CustomTabBar in posts_screen.dart. 06-search.svg is still in
        // assets and still used there.
      ],
    );
  }

  /// Introduces what this release added, once.
  ///
  /// ── WHY THE SHELL SHOWS THESE AND NOT THE SCREENS ───────────────
  ///
  /// Both things worth pointing at - the Watch tab and the search
  /// button - live in chrome this shell owns. A tip shown from inside
  /// the For You feed would be dimming a screen that does not draw
  /// either target, and would fire again every time somebody came
  /// back to that tab.
  ///
  /// Only on Home, and only when nothing else is in the way. A
  /// pointer at the bottom bar while a notification sheet is open
  /// points at something covered up.
  Future<void> _showWhatsNew() async {
    if (!mounted || _currentIndex != 0) {
      return;
    }

    // Read off the live feed rather than from a library-level key.
    // That key used to be shared by every PostsScreen ever built,
    // which is one place too many during a route change - see the note
    // on PostsScreenState.searchKey.
    //
    // Null until the feed has built once. The tip is simply left out
    // then: it points at a button that is not on screen yet, and
    // DlCoachMarks would skip it anyway.
    final searchKey = _postsScreenKey.currentState?.searchKey;

    await DlCoachMarks.show(context, [
      DlCoachTip(
        id: 'watch_tab_v1',
        target: _watchTabKey,
        title: 'Watch',
        body:
            'Find and watch your favourite creators here - full videos and '
            'clips from across DriveLife.',
      ),
      if (searchKey != null)
        DlCoachTip(
          id: 'ask_search_v1',
          target: searchKey,
          title: 'Search, rewritten',
          body:
              'Ask it a question the way you would say it - "car events near '
              'York" or "photos of GT3s" - and it works out what you meant.',
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);
    // Read for the subscription, not for a value: it is what makes a
    // switch rebuild this shell, and what makes didChangeDependencies
    // fire so the account-type check there runs at all. Removing it
    // because nothing reads the result would silently stop both.
    Provider.of<AccountManager>(context);

    // The line above already subscribes to account changes, so a switch
    // brings us here. This is the only place that notices.
    _syncUserDataToAccount();
    _syncUnreadWatcher();

    // Subscribe so the scaffold rebuilds when the active tab changes.
    context.watch<BottomNavProvider>();

    // ── THE ACCOUNT-TYPE REBUILD IS NOT DONE HERE ──────────────────
    //
    // It used to be, as a copy of the check in
    // didChangeDependencies(). _buildScreens() is async in name only -
    // every await in it is commented out - so its closing
    // setState(() => _screens = screens) ran SYNCHRONOUSLY, from
    // inside build(). That is markNeedsBuild during a build, and the
    // frame it corrupts is the one where the shell is being rebuilt
    // for a new account.
    //
    // didChangeDependencies() is the right place and already does it:
    // the Provider.of above registers the dependency, so every
    // notifyListeners() from AccountManager calls it before build()
    // and the check there has already run by the time we get here.

    // Safety check
    if (_screens.isEmpty) {
      return Scaffold(
        body: Center(
          child: CircularProgressIndicator(color: theme.primaryColor),
        ),
      );
    }

    // Back unwinds the navigation one level at a time: a section first,
    // then the destination, and only then the app. Dropping straight to the
    // feed from deep in Groups would feel like the app lost its place.
    final atRoot = _currentIndex == _dHome && _homeTab == 0;

    return PopScope(
      canPop: atRoot,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;

        if (_currentIndex != _dHome) {
          _setIndex(_dHome);
          return;
        }

        if (_homeTab != BottomNavProvider.forYou) {
          _setHomeTab(BottomNavProvider.forYou);
        }
      },
      child: Scaffold(
        //         Consumer<ThemeProvider>(
        //           builder: (context, themeProvider, child) {
        //             return ListTile(
        //               leading: Icon(
        //                 themeProvider.isDarkMode
        //                     ? Icons.dark_mode
        //                     : Icons.light_mode,
        //               ),
        //               title: const Text('Dark Mode'),
        //               trailing: Switch(
        //                 value: themeProvider.isDarkMode,
        //                 onChanged: (value) {
        //                   themeProvider.toggleTheme();
        //                 },
        //                 activeColor: theme.primaryColor,
        //               ),
        //             );
        //           },
        //         ),
        //
        // No Scaffold appBar: its height is fixed at build time, and this
        // header has to be able to collapse. It lives in the body instead,
        // under a spacer that holds the status bar area — that part never
        // moves, or the content would jump under the clock.
        //
        // extendBody so the bottom bar can slide off the screen rather than
        // shrinking the content, which would reflow the feed on every
        // scroll direction change.
        extendBody: true,
        body: Column(
          children: [
            if (!_isFullBleed) ...[
              SizedBox(height: MediaQuery.of(context).padding.top),

              // Drawn here only where there is no feed to put it in. On the
              // feed itself the chrome is a sliver, so nothing above the
              // scroll view changes size while a finger is on the screen.
              if (!_chromeIsInFeed) _buildChrome(theme),
            ],

            Expanded(child: _buildDestinations(theme)),
          ],
        ),
        // ── PLUS HAS NO BOTTOM BAR AT ALL ────────────────────────
        //
        // null, not a hidden bar: bottomNavigationBar reserves its
        // height whether or not the thing in it is on screen, so
        // sliding it away would have left a strip of dead space under
        // the section. Removing it gives Plus the full height.
        //
        // Safe because the section has its own way out - the back
        // arrow in its header falls through to setIndex(home) when
        // there is nothing to pop. Taking the bar away from a
        // destination with no back affordance would strand somebody.
        bottomNavigationBar: _currentIndex == _dPlus
            ? null
            : ValueListenableBuilder<bool>(
                valueListenable: _chrome,
                builder: (context, chromeVisible, child) {
                  // The bottom bar follows the scroll on the destinations
                  // that report one, and stays put on the rest. See
                  // [_barFollowsScroll], which is the list of the former.
                  final showChrome =
                      chromeVisible ||
                      !_barFollowsScroll.contains(_currentIndex);

                  // Slides off the bottom rather than collapsing. Collapsing would
                  // change the body's height and reflow the feed mid-scroll.
                  return AnimatedSlide(
                    duration: _chromeDuration,
                    curve: _chromeCurve,
                    offset: showChrome ? Offset.zero : const Offset(0, 1.4),
                    child: child,
                  );
                },
                child: _buildBottomNav(theme),
              ),
      ),
    );
  }
}

/// One choice in the Create sheet.
class _CreateAction {
  final String label;

  /// A Material icon, or [svg] for one of the app's own.
  final IconData? icon;
  final String? svg;

  final VoidCallback onTap;

  /// What this earns, shown in gold under the label.
  ///
  /// Only set it where the SERVER actually pays. A card promising
  /// points that never arrive is worse than one promising nothing —
  /// the first person to notice stops believing the rest of them.
  /// dl_points_rules() in endpoints/points.php is the list that
  /// decides, and these numbers have to match it.
  final int? points;

  /// A plain line instead, for the actions that earn nothing.
  final String? subtitle;

  /// Marks this card out with a gold border, keeping the grey.
  ///
  /// ── WHY ONE CARD BREAKS THE SET ─────────────────────────────────
  ///
  /// Scanning a code is not making something. Every other card in this
  /// sheet creates a post, a vehicle, a route; this one READS a
  /// ticket. Dropped into the grid in exactly the same dress as the
  /// rest it would quietly file itself as one more thing to add.
  ///
  /// ── AND WHY A BORDER RATHER THAN A BLACK CARD ───────────────────
  ///
  /// It was black, which said "different" far louder than the
  /// difference deserved: a sheet of eight cards with one of them
  /// inverted reads as the one that matters, and this is the one you
  /// use least. A gold edge on the same grey says the same thing at
  /// the right volume.

  const _CreateAction({
    required this.label,
    required this.onTap,
    this.icon,
    this.svg,
    this.points,
    this.subtitle,
  });
}

class _CreateCard extends StatelessWidget {
  final _CreateAction action;
  final ThemeProvider theme;
  final VoidCallback onTap;

  const _CreateCard({
    required this.action,
    required this.theme,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    // Every card is the same grey now. One is deliberately not quite
    // like the others — see _CreateAction.outlined — and says so with
    // an edge rather than by inverting itself.
    final ink = theme.textColor;

    return Material(
      color: theme.isDarkMode ? Colors.white10 : const Color(0xFFF4F4F4),
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Container(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: theme.isDarkMode ? Colors.white12 : Colors.white,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Center(
                  child: action.svg != null
                      ? SvgPicture.asset(
                          action.svg!,
                          width: 22,
                          height: 22,
                          colorFilter: ColorFilter.mode(
                            theme.primaryColor,
                            BlendMode.srcIn,
                          ),
                        )
                      : Icon(action.icon, size: 24, color: theme.primaryColor),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                action.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: ink,
                ),
              ),

              // Gold for points, grey for anything else. The colour is
              // the distinction: one is a reward and the other is a
              // description, and they should not read alike.
              if (action.points != null) ...[
                const SizedBox(height: 3),
                Text(
                  '+${action.points} points',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: theme.primaryColor,
                  ),
                ),
              ] else if (action.subtitle != null) ...[
                const SizedBox(height: 3),
                Text(
                  action.subtitle!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, color: theme.subtextColor),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A nav icon with a count over its top-right corner.
///
/// Nothing is drawn at zero, and the icon keeps its own size either way — a
/// badge that changed the icon's footprint would shift the whole nav row every
/// time a tag arrived.
class _BadgedIcon extends StatelessWidget {
  final Widget child;
  final int count;
  final Color color;

  const _BadgedIcon({
    required this.child,
    required this.count,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return child;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        Positioned(
          top: -4,
          right: -6,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
            constraints: const BoxConstraints(minWidth: 17),
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: Colors.white, width: 1.5),
            ),
            child: Text(
              // Past nine the exact number stops being useful and starts
              // being too wide for the icon it sits on.
              count > 9 ? '9+' : '$count',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 10,
                height: 1.3,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A header action: an icon in a soft circle.
///
/// Circles rather than bare glyphs because the header has no other structure
/// — against a white page three loose icons read as clutter, three discs read
/// as a set.
class _RoundAction extends StatelessWidget {
  final Widget child;
  final VoidCallback onTap;

  /// The size of every round button in the header — and of the points
  /// pill's height, which reads this rather than repeating it.
  ///
  /// It was two hardcoded numbers, 38 here and an implied 40 there, and
  /// the pill sat two pixels proud of the icons beside it.
  static const double size = 38;

  const _RoundAction({required this.child, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFFF4F4F4),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          width: size,
          height: size,
          child: Center(child: child),
        ),
      ),
    );
  }
}

/// The home header: logo on the left, round actions on the right.
///
/// A plain Row rather than an AppBar, because this one has to be able to
/// collapse — a Scaffold's appBar reserves its height for the life of the
/// build and cannot animate to nothing.
class _Header extends StatelessWidget {
  final Widget title;
  final List<Widget> actions;

  const _Header({required this.title, required this.actions});

  /// How tall this row is, and the single place that decides.
  ///
  /// The sliver that carries the header has to declare its extent before
  /// layout, and _HomeTabsState._headerHeight reads this rather than
  /// repeating it. When they were two numbers agreeing by hand, one of
  /// them changed and the other did not: the sliver said 52, this drew 56,
  /// and every screen carrying it overflowed by exactly 4.
  static const double height = 52;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.white,
      height: height,
      padding: const EdgeInsets.only(left: 20),
      child: Row(children: [title, const Spacer(), ...actions]),
    );
  }
}

/// The account avatar in the header.
///
/// The button is the same 38pt disc as the two beside it, and the face is
/// drawn at 28 inside it. Filling the whole disc with a photograph made
/// this read as much the largest of the three even though all three
/// measured the same: a dense photo carries far more weight per point than
/// an 18pt glyph on #F4F4F4, and the eye sizes by weight.
///
/// Tap opens your own profile; long-press the account switcher, which is
/// the gesture the avatar carried when it was a tab.
class _HeaderAccount extends StatelessWidget {
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  const _HeaderAccount({required this.onTap, required this.onLongPress});

  /// The button, matching _RoundAction.
  static const double _size = 38;

  /// The face, inside the button rather than filling it.
  ///
  /// 40 -> 28 -> 38 -> 34, and the wandering is the point: measured
  /// against the other two this has been right at every size and looked
  /// wrong at most of them, because the three are not comparable objects.
  /// They are #F4F4F4 discs carrying an 18pt line glyph; this is a
  /// photograph. A dense, full-colour circle reads larger than a pale
  /// one of identical diameter, so matching the diameter is what makes
  /// it look bigger.
  ///
  /// 34 against their 38: four points smaller, which is roughly what it
  /// takes for the three to read as one size. Anything that changes the
  /// other two — a fill with more contrast, a heavier glyph — changes
  /// what this should be, so it is a judgement rather than a constant
  /// derived from [_size].
  static const double _face = 34;

  @override
  Widget build(BuildContext context) {
    return Consumer<AccountManager>(
      builder: (context, accounts, child) {
        final url = accounts.activeAccount?.user.profileImage?.trim();
        final hasImage = url != null && url.isNotEmpty;

        return Material(
          // Transparent, so nothing is drawn behind the photograph. The
          // ripple still lands: InkWell paints on the Material, and the
          // CircleBorder keeps it round.
          color: Colors.transparent,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            onLongPress: onLongPress,
            child: SizedBox(
              width: _size,
              height: _size,
              child: Center(
                child: hasImage
                    ? ClipOval(
                        child: SizedBox(
                          width: _face,
                          height: _face,
                          child: CachedNetworkImage(
                            imageUrl: url,
                            fit: BoxFit.cover,
                            memCacheWidth:
                                (_face * MediaQuery.devicePixelRatioOf(context))
                                    .round(),
                            errorWidget: (_, __, ___) => const Icon(
                              Icons.person_outline,
                              size: 18,
                              color: Color(0xFF111111),
                            ),
                          ),
                        ),
                      )
                    // No photograph: a filled disc at the same 28, so
                    // the button keeps its size and its weight instead of
                    // becoming a floating outline of a person.
                    : Container(
                        width: _face,
                        height: _face,
                        decoration: const BoxDecoration(
                          color: Color(0xFFF4F4F4),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.person_outline,
                          size: 17,
                          color: Color(0xFF111111),
                        ),
                      ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The points balance in the header, as a tappable pill.
///
/// Wider than the round buttons beside it because it carries a number,
/// and a number in a circle either overflows or forces the circle to
/// grow until it is a pill anyway.
class _PointsPill extends StatelessWidget {
  final int points;

  /// False until the first balance arrives, when the number is a
  /// skeleton instead.
  final bool loaded;

  final VoidCallback onTap;

  const _PointsPill({
    required this.points,
    required this.onTap,
    this.loaded = true,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    return Material(
      color: const Color(0xFFF2F2F2),
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          // Exactly as tall as the round buttons next to it. Pills and
          // circles in a row only look like one set of controls if their
          // heights agree, and a pill built from padding alone will not
          // agree by accident.
          height: _RoundAction.size,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(5, 0, 14, 0),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // The star is filled gold on its own disc rather than
                // outlined in the row: at 14pt an outline next to bold
                // digits reads as a smudge.
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: theme.primaryColor,
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: const Icon(Icons.star, size: 16, color: Colors.white),
                ),
                const SizedBox(width: 8),

                // The star stays. It is chrome, not data — it is the
                // same star whatever the balance turns out to be, and
                // blanking it too would make the whole pill flicker
                // for something only the digits are waiting on.
                if (!loaded)
                  Shimmer.fromColors(
                    baseColor: Colors.grey.shade300,
                    highlightColor: Colors.grey.shade100,
                    child: Container(
                      // About as wide as a four-figure balance. Close
                      // enough that the pill does not visibly resize
                      // when the real number lands, which is the whole
                      // reason to draw a placeholder rather than
                      // nothing.
                      width: 34,
                      height: 14,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  )
                else
                  Text(
                    _format(points),
                    style: const TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF111113),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Thousands separated. The exact figure is the point of showing it —
  /// "2.1k" hides whether this week moved the number at all.
  static String _format(int n) {
    final s = n.toString();
    final buffer = StringBuffer();

    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) buffer.write(',');
      buffer.write(s[i]);
    }

    return buffer.toString();
  }
}
