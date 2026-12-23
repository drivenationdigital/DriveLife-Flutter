import 'package:drivelife/providers/membership_config_provider.dart';
import 'package:drivelife/providers/membership_provider.dart';
import 'package:drivelife/services/membership_sync.dart';
import 'package:drivelife/providers/cart_provider.dart';
import 'package:flutter/services.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:drivelife/utils/crash_trace.dart';
import 'package:drivelife/providers/location_access_provider.dart';
import 'package:drivelife/providers/registration_provider.dart';
import 'package:drivelife/providers/pending_tags_provider.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/providers/video_upload_provider.dart';
import 'package:drivelife/providers/gallery_upload_provider.dart';
import 'package:drivelife/providers/upload_post_provider.dart';
import 'package:drivelife/screens/chat/ChatProfileCache.dart';
import 'package:drivelife/screens/chat/SupabaseClasses.dart';
import 'package:drivelife/services/analytics_service.dart';
import 'package:drivelife/services/app_error_logger.dart';
import 'package:drivelife/services/auth_service.dart';
import 'package:drivelife/services/video_audio_handler.dart';
import 'package:drivelife/services/firebase_messaging_service.dart';
import 'package:drivelife/utils/analytics_route_observer.dart';
import 'package:drivelife/utils/deeplinks_helper.dart';
import 'dart:async' show unawaited;

import 'package:audio_service/audio_service.dart';
import 'package:drivelife/api/chat_key_api.dart';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'routes.dart';
import 'providers/user_provider.dart';
import 'providers/points_provider.dart';
import 'providers/account_provider.dart';
import 'providers/video_mute_provider.dart';
import 'package:flutter_volume_controller/flutter_volume_controller.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_stripe/flutter_stripe.dart';
import 'package:drivelife/config/mapbox_config.dart';
import 'package:drivelife/config/app_environment.dart';
import 'package:drivelife/providers/connectivity_provider.dart';
import 'package:drivelife/providers/feature_tips_provider.dart';
import 'package:drivelife/widgets/offline_banner.dart';

// const String stripePublishableKey =
//     'pk_test_51H0Z3HGcmkippALfD7tDQ7tvZ80SHeBBOHX6ABm1fHca3FQWPDR4DnXIZtYh1AzaWnvRXAXgBpdur4XR5ceWdHOk00PEsDjNOZ';
// const String stripePublishableKey =
//     'pk_live_51KPRpjHPxUaL4Jbz8h65yzP0a0RRORzQbmOv9qdXZbRs8Scsb9lV9UlaDSIqI1QIIFi93JYwRBU76zl3RFsTjQK3001yEe0JHT';

const String stripePublishableKey =
    'pk_live_51H0Z3HGcmkippALfhsfFEMLG0T7zbwRrAHFKk36djEg4n00qMSHTlIZXs9pth8LncJjFI7ER8inHFyZkaBcUAFhY00X4Gd5Bn9';

// Create a global navigator key
final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
final RouteObserver<PageRoute> routeObserver = RouteObserver<PageRoute>();
final AnalyticsRouteObserver analyticsObserver = AnalyticsRouteObserver();
final rootScaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();

/// Where the app currently is: which bottom-bar destination, and which
/// section of Home within it.
///
/// Both live here, and both have names. The Home section used to be private
/// state inside the shell, which meant anything else that wanted to send the
/// user to Events had no way to say so and used a bare bottom-bar index
/// instead — and when the bar was reordered, "Find Events" quietly started
/// opening the map. Naming the destinations is what stops that happening
/// again: `BottomNavProvider.events` cannot drift, where `1` can.
class BottomNavProvider extends ChangeNotifier {
  // ── bottom bar destinations, in the order they appear ──────────────
  //
  // Home, Watch, Plus, Map, Groups.
  //
  // Renumbered twice now, and safe both times BECAUSE everything
  // navigates by NAME — `BottomNavProvider.plus` follows the
  // constant wherever it moves, where a literal 1 would silently
  // start opening something else.
  //
  // Three things are matched by position and must agree: these
  // constants, the destinations list in _buildDestinations, and the
  // DlNavItem list in _navItems. There is an assert on the count, but
  // nothing can catch two lists of the right LENGTH in the wrong
  // order - so they are edited together or not at all.
  static const int home = 0;

  /// Watch: videos, creators and the podcast.
  ///
  /// Second, where Garage used to be. It was `photos` and sat last,
  /// from when the tab was galleries - the name changed with the tab
  /// and the number changed with the running order.
  static const int watch = 1;

  /// DriveLife Plus, in the slot the garage used to hold.
  ///
  /// The garage did not lose a tab because it stopped mattering — it is
  /// still reachable from the profile and from Your Week. The membership
  /// section has to be somewhere a member taps without looking for it,
  /// and a paid section buried two screens deep sells nothing.
  static const int plus = 2;

  /// The map. Still called `discover` because that is what the screen
  /// and its route are called; only the label on the bar says Map.
  static const int discover = 3;

  static const int groups = 4;

  // Search is NOT a bottom-bar destination. It lives in the For You
  // pill row, beside Your week / Following / Latest, and is pushed as
  // a route — searching is something you do from where you already
  // are, not a sixth place to stand.
  //
  // It was the LAST index, so removing it renumbers nothing. That is
  // also why every one of these is referred to by name: a literal 5
  // would now be out of range rather than merely wrong.

  /// How many destinations there are. The shell asserts its own list
  /// against this, because the two are matched by position.
  ///
  /// Derived from the LAST one rather than written as a number, so a
  /// destination added at the end cannot be forgotten here. Groups is
  /// last now; it was photos, before Watch took second place.
  static const int destinationCount = groups + 1;

  // ── sections of Home, in the order of its top tab row ──────────────
  static const int forYou = 0;
  static const int events = 1;
  static const int places = 2;

  static const int tracks = 3;

  // Routes after Tracks. Both are places to drive rather than places
  // to be, and Tracks is the older of the two -- a new section
  // shouldering past an established one in the row is a change
  // everybody notices and nobody asked for.
  //
  // Moved here from index 3, which shifted tracks back down. Nothing
  // addresses a section by its number, which is the whole reason
  // these are named -- and nav_destinations_test pins them so a move
  // cannot happen quietly.
  static const int routes = 4;
  static const int businesses = 5;
  static const int shop = 6;

  // No `messages` any more. The inbox left the home tab row for a screen
  // of its own shared with notifications -- see MessagesScreen -- and a
  // constant naming a section that does not exist is a landmine for
  // anything navigating by name.
  static const int sectionCount = shop + 1;

  int _currentIndex = home;
  int _homeSection = forYou;

  int get currentIndex => _currentIndex;

  /// Which section of Home is showing. Only meaningful while [currentIndex]
  /// is [home], but kept across visits elsewhere so returning to Home lands
  /// where it was left.
  int get homeSection => _homeSection;

  void setIndex(int index) {
    if (_currentIndex == index) return;
    _currentIndex = index;
    notifyListeners();
  }

  /// Shows a section of Home, switching to Home if it is not already there.
  ///
  /// One call rather than two, because the two have to happen together:
  /// setting the section while on another destination changes nothing
  /// visible, and switching to Home first shows the old section for a frame.
  void openHomeSection(int section) {
    if (_currentIndex == home && _homeSection == section) return;
    _currentIndex = home;
    _homeSection = section;
    notifyListeners();
  }
}

void main() async {
  // Ensure Flutter is initialized
  WidgetsFlutterBinding.ensureInitialized();

  // ── A photograph that will not load is not an app error ───────────
  //
  // Flutter reports a failed image through FlutterError, and with no
  // handler set that is an unhandled exception: the debugger stops on
  // it, and on a device it is logged as a fault. The stack is always
  // the same shape — MultiFrameImageStreamCompleter, reportError,
  // _ImageState._getListener — and it fires while SCROLLING, because
  // scrolling is what asks for more images.
  //
  // Any one of 36 CircleAvatars with a backgroundImage and no
  // onBackgroundImageError will do it, and so will any of the 47
  // Image.network calls without an errorBuilder. A single avatar whose
  // URL 404s is enough.
  //
  // This is a network condition, not a defect. The widgets already
  // degrade — a CircleAvatar falls back to its background colour —
  // so the error has nowhere useful to go.
  //
  // NARROW on purpose. Only the image library is filtered, and only to
  // a debugPrint; everything else still goes to presentError and is as
  // loud as it was. Swallowing all framework errors here would hide
  // the next real one.
  //
  // This is a floor, not a fix: an avatar that fails still shows an
  // empty circle rather than initials. Handling it per widget is the
  // better answer and this does not replace it — it stops a missing
  // photograph being reported as a crash while that work happens.
  final defaultOnError = FlutterError.onError;

  FlutterError.onError = (FlutterErrorDetails details) {
    if (details.library == 'image resource service') {
      debugPrint('Image failed to load: ${details.exception}');
      return;
    }

    defaultOnError?.call(details);
  };

  // Portrait only.
  //
  // Every screen in this app is laid out for a tall viewport — the feed,
  // the chat composer, the vehicle hero — and none of them has a
  // landscape design. Allowing the rotation does not produce a wide
  // version of a screen, it produces a squashed tall one.
  //
  // ── THIS LINE IS THE LOCK. THE PLIST IS NOT. ────────────────────
  //
  // The lock lives HERE and nowhere else, which is deliberate: the one
  // screen that does have a landscape design - the video player's
  // fullscreen - widens this list while it is open and puts it back
  // when it closes, and it can only do that if the limit is a runtime
  // one.
  //
  // ios/Runner/Info.plist therefore PERMITS landscape. On iOS that
  // array is the hard limit this call is intersected with, so a
  // portrait-only plist would silently drop the player's request and
  // fullscreen would never rotate. It is not a second lock and it is
  // not redundant with this one.
  //
  // Anything else that calls setPreferredOrientations is responsible
  // for restoring these two values - see _restorePortrait in
  // lib/screens/media/video_watch_screen.dart.
  //
  // portraitDown is included on Android, where some devices and docks
  // use it, and ignored on iPhone, which does not offer it.
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  // ── THE MEDIA SESSION, FOR BACKGROUND VIDEO AUDIO ─────────────────
  //
  // Starts the machinery that lets a long-form video keep playing when
  // the app is not on screen, and puts it on the lock screen. Nothing
  // plays because of this call - it only makes the service available
  // for VideoWatchScreen to attach a player to.
  //
  // ── AND WHY IT CANNOT THROW ───────────────────────────────────────
  //
  // This runs on the launch path for EVERY user, including the ones
  // who will never open a video. AudioService.init touches
  // notification channels and a foreground service, and both are
  // things an OS or a vendor ROM can refuse.
  //
  // So a failure here leaves instance null and is logged and forgotten.
  // Every caller treats null as "no lock screen" and plays the video
  // anyway. Losing a nicety is acceptable; failing to start the app
  // over one is not.
  try {
    VideoAudioHandler.instance = await AudioService.init(
      builder: VideoAudioHandler.new,
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.app.drivelife.playback',
        androidNotificationChannelName: 'Video playback',
        androidNotificationChannelDescription:
            'Controls for a DriveLife video playing in the background',
        // The notification is the foreground service's, so it stays
        // for as long as something is playing and cannot be swiped
        // away mid-video.
        androidNotificationOngoing: true,
        // And it releases on pause, so a video paused and forgotten
        // does not hold a foreground service all day.
        androidStopForegroundOnPause: true,
        fastForwardInterval: VideoAudioHandler.skipInterval,
        rewindInterval: VideoAudioHandler.skipInterval,
      ),
    );
  } catch (e) {
    debugPrint('[audio] media session unavailable: $e');
  }

  // Reprints build-time crashes with our own frames and the widget the
  // framework blames, because the default dump is forty frames of
  // Element.inflateWidget with nothing of ours in it. Debug only.
  installCrashTrace();

  // Reads assets/config/mapbox.json and hands the token to the Maps SDK.
  // Before runApp so the Discover map is ready the moment it is opened, and
  // never throws — a missing token leaves that one screen explaining itself
  // rather than stopping launch.
  await MapboxConfig.load();

  final accountManager = AccountManager();
  await accountManager.loadAccounts();

  await accountManager.cleanupDuplicates();

  final authService = AuthService();
  authService.setAccountManager(accountManager);

  try {
    AppEnvironment.assertSafeForRelease();
    Stripe.publishableKey = stripePublishableKey;
    Stripe.merchantIdentifier = 'merchant.com.app.carcalendar';
    // await Stripe.instance.applySettings();
  } catch (e) {
    print('[Stripe Err] $e');
  }

  try {
    await Firebase.initializeApp();

    // ── HERE FOR PUSH REPORTING, NOT PRODUCT ANALYTICS ─────────────
    //
    // Product analytics is Piwik PRO, initialised below. This is what
    // makes the Firebase Messaging "Reports" tab work at all: Cloud
    // Messaging logs notification_receive / _open / _dismiss itself,
    // but only when the Analytics SDK is on the classpath. Without it
    // the dashboard stays empty however many notifications go out,
    // because those counts come from the DEVICE, not the server.
    //
    // Turned on explicitly rather than left to the default, so the
    // dependency reads as load-bearing and does not get tidied away as
    // unused. There is no way to keep the notification events while
    // switching the rest of Analytics collection off.
    await FirebaseAnalytics.instance.setAnalyticsCollectionEnabled(true);

    FirebaseMessagingService.navigatorKey = navigatorKey;
    print('✅ Assigned navigatorKey: ${FirebaseMessagingService.navigatorKey}');
    await FirebaseMessagingService.initialize();
  } catch (e) {
    print('Error initializing Firebase: $e');
  }

  // Piwik PRO analytics — never throws, logs and no-ops on failure.
  await Analytics.initialize();

  // Messaging. Commented out until now, which is why Supabase.instance
  // threw "you must initialize the supabase instance" the moment anything
  // touched a conversation -- and why the inbox could never load.
  //
  // Wrapped like Firebase above: if this fails the Messages tab says so
  // for itself, and the rest of the app still starts.
  try {
    await SupabaseConfig.initialize();
    await UserProfileCache.instance.loadFromDisk();
  } catch (e) {
    print('Error initializing Supabase: $e');
  }

  // The key that opens encrypted message bodies.
  //
  // NOT awaited, and not allowed to hold up the launch: it reads a
  // cached key first and only then talks to the network. A thread
  // opened in the moment before it lands shows its encrypted messages
  // as unreadable and resolves on the next read -- whereas blocking
  // startup on a network call would delay the whole app for everybody,
  // including the great majority whose messages are still plaintext.
  unawaited(ChatKeyAPI.load());

  // Membership, and the thing that keeps it honest.
  //
  // Built here rather than inside the provider list because the two
  // have to know about each other: MembershipSync owns the app's one
  // subscription service, listens to it, and pushes what the store
  // says into the provider. Without it a purchase succeeds and every
  // screen still says Free.
  //
  // unawaited, not awaited: it asks the store what is already owned,
  // and launch must not wait on the App Store being reachable. The
  // answer arrives a moment later and the UI updates when it does.
  final membership = MembershipProvider();
  final membershipSync = MembershipSync(membership, accounts: accountManager);

  unawaited(membershipSync.start());

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: accountManager),
        Provider.value(value: authService),
        ChangeNotifierProvider(create: (_) => UserProvider()),
        ChangeNotifierProvider(create: (_) => VideoMuteProvider()),
        ChangeNotifierProvider(create: (_) => ThemeProvider()),
        // Fed by MembershipSync from the store, and by the server
        // once there is one - see MembershipProvider.
        ChangeNotifierProvider.value(value: membership),
        // The app's one subscription service lives in here. The
        // paywall borrows it rather than building a second.
        Provider.value(value: membershipSync),
        // The benefit copy and the advert switch, both editable
        // without a build. Starts on what shipped in the binary and
        // never waits on the network - see MembershipConfigProvider.
        ChangeNotifierProvider(
          create: (_) => MembershipConfigProvider()..load(),
        ),
        ChangeNotifierProvider(create: (_) => UploadPostProvider()),
        // Above the navigator so a gallery upload outlives the screen that
        // started it.
        ChangeNotifierProvider(create: (_) => GalleryUploadProvider()),
        // Same reason, and it matters more here: a long-form video is
        // gigabytes, and losing an hour of upload because somebody
        // left the screen is not a recoverable mistake.
        ChangeNotifierProvider(create: (_) => VideoUploadProvider()),
        ChangeNotifierProvider(create: (_) => RegistrationProvider()),
        ChangeNotifierProvider(create: (_) => CartProvider()),
        ChangeNotifierProvider(create: (_) => UnreadCountProvider()),
        // Above the navigator, because points are earned on screens
        // that are pushed and popped and the header outlives all of
        // them.
        ChangeNotifierProvider(create: (_) => PointsProvider()),
        ChangeNotifierProvider(create: (_) => BottomNavProvider()),
        ChangeNotifierProvider(create: (_) => PendingTagsProvider()),
        ChangeNotifierProvider(create: (_) => LocationAccessProvider()),
        // Starts watching as soon as it is built, which is before the first
        // screen asks for anything.
        ChangeNotifierProvider(
          create: (_) => ConnectivityProvider()..start(),
          lazy: false,
        ),
        // One preferences read, off the first frame. Nothing is shown until
        // it lands, so a cold start never flashes a tip and takes it away.
        ChangeNotifierProvider(
          create: (_) => FeatureTipsProvider()..load(),
          lazy: false,
        ),
      ],
      child: const MyApp(),
    ),
  );
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  final _deepLinkHandler = DeepLinkHandler();
  double _previousVolume = 0;
  late VideoMuteProvider _muteProvider;

  @override
  void initState() {
    super.initState();

    // Initialize deep link handler AFTER first frame
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // Don't pass context here, let it handle internally
      _deepLinkHandler.initialize();

      _muteProvider = context.read<VideoMuteProvider>();

      // Android: listen to media stream specifically
      await FlutterVolumeController.updateShowSystemUI(true);
      FlutterVolumeController.setAndroidAudioStream(stream: AudioStream.music);

      _previousVolume = await FlutterVolumeController.getVolume() ?? 0;
      debugPrint('🔊 Initial volume: $_previousVolume');

      FlutterVolumeController.addListener((newVolume) {
        if (newVolume > _previousVolume) {
          _muteProvider.unmuteFromVolumeButton();
        }
        _previousVolume = newVolume;
      });
    });

    // Flush any queued logs from previous offline sessions
    AppLogger.flushQueue();
  }

  @override
  void dispose() {
    _deepLinkHandler.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<ThemeProvider>(
      builder: (context, themeProvider, child) {
        return MaterialApp(
          scaffoldMessengerKey: rootScaffoldMessengerKey,
          navigatorObservers: [routeObserver, analyticsObserver],
          navigatorKey: navigatorKey,
          debugShowCheckedModeBanner: false,
          theme: themeProvider.themeData.copyWith(
            scaffoldBackgroundColor: Colors.white,
            // DM Sans for body, Barlow Condensed for headings.
            //
            // This line is what makes DM Sans the default family: every
            // inline TextStyle in the app inherits its family from the
            // ambient DefaultTextStyle, which Material builds from
            // bodyMedium. Headings have to ask for Barlow Condensed
            // explicitly — see DlType.
            //
            // Replaces a commented-out League Spartan theme that was
            // never switched on, which is why the app has been
            // rendering in the platform default all along.
            textTheme: DlType.textTheme(themeProvider.themeData.textTheme),
            // Tab labels are body type, not headings. Set here rather
            // than left to fall back through titleSmall — see the note
            // on DlType.tabBarTheme.
            tabBarTheme: DlType.tabBarTheme(),
            // The floor for every AppBar title. Screens with their
            // own style still win; this is what the rest inherit.
            appBarTheme: DlType.appBarTheme(),
            pageTransitionsTheme: const PageTransitionsTheme(
              builders: {
                TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
                TargetPlatform.android: CupertinoPageTransitionsBuilder(),
              },
            ),
          ),
          // Add this builder to set a white background immediately
          builder: (context, child) {
            // The app's default status bar: dark icons, because almost
            // every screen is white.
            //
            // This exists so the vehicle screen can give itself back.
            // AnnotatedRegion does not "restore" anything on pop — it
            // simply stops contributing, and whatever region is found
            // next wins. With this the only one in the app, popping off
            // the vehicle hero found nothing underneath and the last
            // style applied just stayed, which is why the clock stayed
            // white on every screen afterwards.
            //
            // Sitting above the navigator makes it the fallback for
            // every route, and a route with its own AnnotatedRegion is
            // deeper in the tree and still wins.
            return AnnotatedRegion<SystemUiOverlayStyle>(
              value: const SystemUiOverlayStyle(
                statusBarColor: Colors.transparent,
                // Opposite senses on purpose. Android asks what the
                // ICONS should be (dark); iOS asks what the BACKGROUND
                // is (light). Setting one and not the other is how this
                // ends up correct on one platform and invisible on the
                // other.
                statusBarIconBrightness: Brightness.dark,
                statusBarBrightness: Brightness.light,
              ),
              child: Container(
                color: Colors.white,
                // Above the navigator, so the strip survives every push
                // and pop rather than each screen having to know about
                // it.
                child: OfflineBanner(child: child ?? const SizedBox.shrink()),
              ),
            );
          },
          initialRoute: AppRoutes.splash,
          onGenerateRoute: AppRoutes.generateRoute,
          onGenerateInitialRoutes: (String initialRoute) {
            debugPrint('🚀 [App] Initial route requested: $initialRoute');

            // If it's a deep link URL, ignore it and start at splash
            if (initialRoute.startsWith('https://') ||
                initialRoute.startsWith('http://') ||
                initialRoute.contains('app.mydrivelife.com') ||
                initialRoute.contains('?')) {
              debugPrint('🔗 [App] Deep link detected, forcing splash screen');
              return [
                AppRoutes.generateRoute(
                  const RouteSettings(name: AppRoutes.splash),
                ),
              ];
            }

            // Otherwise use the requested route
            return [AppRoutes.generateRoute(RouteSettings(name: initialRoute))];
          },
          localizationsDelegates: const [
            FlutterQuillLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [Locale('en', 'US')],
        );
      },
    );
  }
}
