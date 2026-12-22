import 'package:drivelife/screens/guess/guess_screen.dart';
import 'package:drivelife/screens/vote/car_vote_bracket_screen.dart';
import 'package:drivelife/screens/vote/car_vote_screen.dart';
import 'package:drivelife/screens/create-post/post_tag_screen.dart';
import 'package:drivelife/screens/points/points_screen.dart';
import 'package:drivelife/main.dart';
import 'package:drivelife/screens/auth/forgot_password_screen.dart';
import 'package:drivelife/screens/auth/onboarding_screen.dart';
import 'package:drivelife/screens/auth/register/step_five.dart';
import 'package:drivelife/screens/auth/register/step_four.dart';
import 'package:drivelife/screens/auth/register/step_one.dart';
import 'package:drivelife/screens/auth/register/step_three.dart';
import 'package:drivelife/screens/auth/register/step_two.dart';
import 'package:drivelife/screens/auth/reset_password_screen.dart';
import 'package:drivelife/screens/clubs/add_club_screen.dart';
import 'package:drivelife/screens/clubs/club_pending_requests.dart';
import 'package:drivelife/screens/create-post/create_post_screen.dart';
import 'package:drivelife/screens/events/add_event_screen.dart';
import 'package:drivelife/screens/events/event_admin_view_screen.dart';
import 'package:drivelife/screens/events/event_detail_screen.dart';
import 'package:drivelife/screens/garage/garage_list_screen.dart';
import 'package:drivelife/screens/tracks/view_track_screen.dart';
import 'package:drivelife/screens/media/video_link_screen.dart';
import 'package:drivelife/screens/media/images_of_you_screen.dart';
import 'package:drivelife/screens/media/media_screen.dart';
import 'package:drivelife/screens/garage/vehicle_detail_screen.dart';
import 'package:drivelife/screens/places/add_venue_screen.dart';
import 'package:drivelife/screens/places/view_venue_screen.dart';
import 'package:drivelife/screens/profile/view_club_screen.dart';
import 'package:drivelife/screens/search_screen.dart';
import 'package:drivelife/screens/store/checkout/order_details_screen.dart';
import 'package:drivelife/screens/store/checkout/order_success_screen.dart';
import 'package:drivelife/utils/deeplinks_helper.dart';
import 'package:drivelife/widgets/auth/email_verification.dart';
import 'package:drivelife/widgets/profile/post_detail_screen.dart';
import 'package:drivelife/screens/auth/register/step_brands.dart';
import 'package:drivelife/screens/subscription/subscribe_screen.dart';
import 'package:drivelife/screens/recap/recap_screen.dart';
import 'package:drivelife/screens/search/ask_screen.dart';
import 'package:drivelife/screens/trivia/trivia_screen.dart';
import 'package:flutter/material.dart';
import 'screens/auth/login_screen.dart';
import 'screens/auth/splash_screen.dart';
import 'screens/home_tabs.dart';
import 'screens/posts_screen.dart';
import 'screens/events/events_screen.dart';
import 'screens/messages_screen.dart';
import 'screens/profile/profile_screen.dart';
import 'screens/profile/view_profile_screen.dart';
import 'package:flutter/cupertino.dart';
import 'screens/profile/edit_profile_settings_screen.dart';
import 'screens/account-settings/manage_social_links_screen.dart';
import 'screens/store/shop_screen.dart';
import 'screens/media/gallery_view_screen.dart';

class AppRoutes {
  static const String splash = '/';
  static const String welcome = '/welcome';
  static const String forgotPassword = '/forgot-password';
  static const String auth = '/auth';
  static const String login = '/login';
  static const String register = '/register';
  static const String registerStepOne = '/register-step-1';
  static const String registerStepTwo = '/register-step-2';
  static const String registerStepThree = '/register-step-3';
  /// Brands, between step three and step four.
  ///
  /// Named rather than numbered so the steps after it keep their
  /// numbers -- see the note in step_brands.dart.
  static const String registerBrands = '/register-brands';
  static const String registerStepFour = '/register-step-4';
  static const String registerStepFive = '/register-step-5';
  static const String resetPassword = '/reset-password';

  /// The paywall.
  ///
  /// Not wired to anything yet on purpose: the store has no products
  /// in it, so every entry point would be a button that cannot buy
  /// anything. Reachable by name while that is still true.
  static const String subscribe = '/subscribe';

  static const String home = '/home';
  static const String posts = '/posts';
  static const String events = '/events';
  static const String eventDetail = '/event-detail';
  static const String notifications = '/notifications';
  static const String messages = '/messages';
  static const String profile = '/profile';
  static const String viewProfile = '/view-profile';
  static const String postDetail = '/post-detail';

  /// Reviewing the tags on a post that has already been published.
  ///
  /// Reached from the "your post is ready" notification, and from Edit
  /// tags on the post itself. Named rather than pushed directly so the
  /// notification router does not have to import a screen.
  static const String postTags = '/post-tags';
  static const String vehicleDetail = '/vehicle-detail';

  /// One video, opened from a shared link.
  ///
  /// Everything in the app pushes [VideoWatchScreen] directly, because
  /// it already holds the video. A link holds an id and nothing else,
  /// so this route is the one path that has to fetch first.
  static const String videoDetail = '/video-detail';
  static const String points = '/points';
  static const String guess = '/guess';
  static const String trivia = '/trivia';
  static const String recap = '/recap';

  /// The car vote. Named rather than pushed directly because a
  /// notification has to reach it without the router importing a
  /// screen.
  static const String carVote = '/car-vote';

  static const String editProfile = '/edit-profile';
  static const String manageSocialLinks = '/manage-social-links';
  static const String createPost = '/create-post';
  static const String garageList = '/garage-list';
  static const String search = '/search';

  // Not /search, which is the existing tabbed search over one kind of
  // thing at a time. This is the free-text one.
  static const String ask = '/ask';
  static const String shop = '/shop';
  static const String checkout = '/checkout';
  static const String orderSuccess = '/order-success';
  static const String orderDetails = '/order-details';
  static const String venueDetails = '/venue-details';
  static const String trackDetails = '/track-details';
  static const String galleryDetail = '/gallery-detail';
  static const String createVenue = '/create-venue';
  static const String eventOwnerView = '/event-owner-view';

  static const String addClub = '/add-club';
  static const String clubDetail = '/club-detail';
  static const String verifyEmail = '/verify-email';
  static const String addEvent = '/add-event';
  static const String media = '/media';
  static const String imagesOfYou = '/images-of-you';

  static Route<dynamic> generateRoute(RouteSettings settings) {
    final routeName = settings.name ?? '';
    debugPrint('🔍 [AppRoutes] Requested route: $routeName');

    // Carries `settings` onto the route so `route.settings.name` is populated.
    // Without it every route is anonymous, which breaks anything reading the
    // route name — analytics screen tracking, and ModalRoute.of(context).settings.
    // ignore: no_leading_underscores_for_local_identifiers
    Route<dynamic> _slide(Widget page) =>
        CupertinoPageRoute(builder: (context) => page, settings: settings);

    // A cold start arrives here as a raw path, so a pattern missing from this
    // list is not recognised as a deep link at all and falls through.
    final seoDeepLinkRoutes = [
      '/post/',
      '/event/',
      '/profile/',
      // The website's own word for a profile link. Both are listed because
      // both are in the wild.
      '/user/',
      '/venue/',
      '/club/',
      '/gallery/',
      // Shareable since the vehicle page was added, and missing from here the
      // whole time: a cold start on a shared car fell through to "No route
      // defined".
      '/vehicle/',
    ];

    // ⭐ Check if this is a deep link URL
    var isDeepLink =
        routeName.startsWith('https://') ||
        routeName.startsWith('http://') ||
        routeName.contains('app.mydrivelife.com') ||
        routeName.startsWith('?') ||
        (routeName.startsWith('/') && routeName.contains('?'));

    if (!isDeepLink) {
      for (var seoRoute in seoDeepLinkRoutes) {
        if (routeName.contains(seoRoute)) {
          debugPrint(
            '🔍 [AppRoutes] Detected SEO deep link pattern: $seoRoute in $routeName',
          );
          // Treat as deep link
          isDeepLink = true;
        }
      }
    }

    if (isDeepLink) {
      // ⭐ Check if this is a warm start (app already initialized)
      final isWarmStart = DeepLinkHandler().isHandlingWarmStart;

      if (isWarmStart) {
        debugPrint(
          '🔥 [AppRoutes] Warm start deep link, returning empty route: $routeName',
        );
        // Return a route that immediately pops itself
        return MaterialPageRoute(
          builder: (context) {
            // Pop immediately after first frame
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (Navigator.of(context).canPop()) {
                Navigator.of(context).pop();
              }
            });
            return const SizedBox.shrink(); // Empty widget
          },
        );
      }

      // Cold start - redirect to splash normally
      debugPrint(
        '🔗 [AppRoutes] Cold start deep link, redirecting to splash: $routeName',
      );
      return _slide(const SplashScreen());
    }

    switch (settings.name) {
      case splash:
        return _slide(const SplashScreen());
      case welcome:
        return _slide(const WelcomeScreen());
      case login:
        return _slide(const LoginScreen());
      case forgotPassword:
        return _slide(const ForgotPasswordScreen());
      case resetPassword:
        final args = settings.arguments as Map<String, dynamic>;
        final resetKey = args['resetKey'] as String;
        return _slide(ResetPasswordScreen(resetKey: resetKey));
      case register:
      case registerStepOne:
        return _slide(const RegisterStepOneScreen());
      case registerStepTwo:
        return _slide(const RegisterStepTwoScreen());
      case registerStepThree:
        return _slide(const RegisterStepThreeScreen());
      case registerBrands:
        return _slide(const RegisterBrandsScreen());
      case subscribe:
        // No service passed, so it builds its own — which today is
        // FakeSubscriptions. See SubscribeScreen.
        return _slide(const SubscribeScreen());
      case registerStepFour:
        return _slide(const RegisterStepFourScreen());
      case registerStepFive:
        return _slide(const RegisterStepFiveScreen());
      case home:
        return _slide(const HomeTabs());
      case verifyEmail:
        final args = settings.arguments as Map<String, dynamic>;
        final token = args['token'] as String;
        return _slide(EmailVerificationModal(token: token));
      case posts:
        return _slide(const PostsScreen());
      case createPost:
        final args = settings.arguments as Map<String, dynamic>;
        return _slide(
          CreatePostScreen(
            associationId: args['association_id'],
            associationType: args['association_type'],
            associationLabel: args['association_label'],
          ),
        );
      case clubDetail:
        final args = settings.arguments as Map<String, dynamic>;
        final clubId = int.parse(args['clubId'].toString());

        return _slide(
          ClubViewScreen(
            clubPostId: clubId,
            tab: args['tab'],
            showAppBar: true, // Show app bar when viewing from search
            isOwnClub: false, // Visitor view
          ),
        );
      case addEvent:
        final args = settings.arguments as Map<String, dynamic>?;
        // Left on the native screen deliberately. This route is reached with
        // a raw event id and no encrypted one, which the dashboard editor
        // cannot address an event by — openEventEditor would only fall
        // straight back here anyway.
        return _slide(
          AddEventScreen(
            eventId: args?['eventId'],
            clubId:
                args?['clubId'], // Pass clubId for pre-selecting club events
          ),
        );
      // In routes.dart
      case '/club-pending-requests':
        final args = settings.arguments as Map<String, dynamic>;
        return _slide(
          ClubPendingRequestsScreen(
            clubId: args['clubId'],
            clubName: args['clubName'],
          ),
        );
      case addClub:
        final args = settings.arguments as Map<String, dynamic>?;
        return _slide(
          CreateClubScreen(existingClubId: args?['existingClubId']),
        );
      case createVenue:
        return _slide(const CreateVenueScreen());
      case events:
        return _slide(const EventsScreen());
      case shop:
        return _slide(const ShopScreen());
      case orderSuccess:
        final args = settings.arguments as Map<String, dynamic>?;
        return _slide(OrderSuccessScreen(orderData: args));
      case orderDetails:
        final args = settings.arguments as Map<String, dynamic>;
        return _slide(
          OrderDetailsScreen(orderId: args['orderId'], userId: args['userId']),
        );
      case notifications:
        // Kept, and now a deep link into the merged screen's second tab.
        // Push notifications and anything else carrying this route name
        // predate the merge and are still out there in the wild.
        return _slide(const MessagesScreen(initialTab: 1));
      case messages:
        return _slide(const MessagesScreen());
      case media:
        return _slide(const MediaScreen());
      case imagesOfYou:
        return _slide(const ImagesOfYouScreen());
      case garageList:
        return _slide(const GarageListScreen());
      case profile:
        return _slide(const ProfileScreen());
      case editProfile:
        return _slide(EditProfileSettingsScreen());
      case manageSocialLinks:
        return _slide(const ManageSocialLinksScreen());
      // In routes.dart or wherever you handle navigation
      case eventDetail:
        final args = settings.arguments as Map<String, dynamic>;
        return _slide(
          EventDetailScreen(
            event: args['event'],
            // Lets callers deep-link straight to the community gallery tab.
            initialTabIndex: args['initialTabIndex'] ?? 0,
          ),
        );
      case eventOwnerView:
        final args = settings.arguments as Map<String, dynamic>;
        return _slide(
          EventAdminPage(eventId: args['eventId'], site: args['site']),
        );
      case galleryDetail:
        final args = settings.arguments as Map<String, dynamic>;

        // Deep links arrive as strings; everything in-app passes an int.
        final rawId = args['galleryId'];
        final galleryId = rawId is int ? rawId : int.tryParse('$rawId');

        // Deep links arrive as strings here too.
        final rawPhoto = args['photoId'];
        final photoId = rawPhoto is int
            ? rawPhoto
            : int.tryParse('${rawPhoto ?? ''}');

        return _slide(
          GalleryViewScreen(
            galleryId: galleryId,
            entityTitle: '${args['title'] ?? 'Gallery'}',
            galleryName: '${args['title'] ?? ''}',
            initialPhotoId: photoId,
          ),
        );
      case trackDetails:
        final args = settings.arguments as Map<String, dynamic>;
        return _slide(
          TrackDetailScreen(
            // Same string-or-int shrug as venues: whatever the JSON held.
            trackId: '${args['trackId'] ?? ''}',
            site: args['site'] as String?,
          ),
        );

      case venueDetails:
        final args = settings.arguments as Map<String, dynamic>;
        return _slide(
          VenueDetailScreen(
            // Search hands over whatever the JSON held, which is an int as
            // often as a string; the screen takes a String and a mismatch
            // fails at the point of navigation rather than anywhere useful.
            venueId: '${args['venueId'] ?? ''}',
            initialTabIndex: args['initialTabIndex'] is int
                ? args['initialTabIndex'] as int
                : 0,
          ),
        );
      case search:
        return _slide(const SearchScreen());
      case viewProfile:
        final args = settings.arguments as Map<String, dynamic>?;

        // ✅ FIXED: Handle userId as either String or int
        final userIdArg = args?['userId'];
        int? userId;

        if (userIdArg != null) {
          if (userIdArg is int) {
            userId = userIdArg;
          } else if (userIdArg is String) {
            userId = int.tryParse(userIdArg);
          }
        }

        return _slide(
          ViewProfileScreen(
            userId: userId,
            username: args?['username']?.toString() ?? '',
          ),
        );
      case postTags:
        final tagArgs = settings.arguments as Map<String, dynamic>;
        return _slide(
          PostTagScreen(
            postId: int.tryParse('${tagArgs['postId']}') ?? 0,
            // Always editing: the post exists by the time anything can
            // link to it.
            editing: true,
          ),
        );
      case postDetail:
        final args = settings.arguments as Map<String, dynamic>;
        debugPrint(
          '📄 [AppRoutes] postDetail args: $args (postId type: ${args['postId'].runtimeType})',
        );
        return _slide(
          PostDetailScreen(
            postId: args['postId'].toString(),
            highlightCommentId: args['highlightCommentId'],
          ),
        );
      case ask:
        return _slide(const AskScreen());
      case trivia:
        // Optional arguments: opened from the home tile there are
        // none, from a result notification there is a tab.
        final triviaArgs = settings.arguments as Map<String, dynamic>?;

        return _slide(
          TriviaScreen(
            tab: int.tryParse('${triviaArgs?['tab'] ?? 0}') ?? 0,
          ),
        );
      case recap:
        // No arguments. The recap is always about the person signed
        // in, and a recap that could be asked for by user id is a
        // recap somebody else can read.
        return _slide(const RecapScreen());
      case guess:
        // Optional arguments: opened from the home card there are
        // none, from a result notification there is a tab, and from a
        // shared link there is a date.
        final guessArgs = settings.arguments as Map<String, dynamic>?;
        return _slide(
          GuessScreen(
            initialTab: (guessArgs?['tab'] as num?)?.toInt() ?? 0,
            date: guessArgs?['date'] as String?,
          ),
        );
      case carVote:
        // 'bracket' from the winner notification, which is sent when
        // the season is over and there is nothing left to vote on.
        // Anything else opens today's matchups.
        final voteArgs = settings.arguments as Map<String, dynamic>?;
        return _slide(
          voteArgs?['view'] == 'bracket'
              ? const CarVoteBracketScreen()
              : const CarVoteScreen(),
        );
      case points:
        return _slide(const PointsScreen());
      case vehicleDetail:
        final args = settings.arguments as Map<String, dynamic>;
        return _slide(VehicleDetailScreen(garageId: args['garageId']));
      case videoDetail:
        final args = settings.arguments as Map<String, dynamic>;
        return _slide(VideoLinkScreen(postId: '${args['postId']}'));
      default:
        debugPrint('⚠️ [AppRoutes] No route defined for: ${settings.name}');
        return _slide(
          Scaffold(
            body: Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text('No route defined for ${settings.name}'),
                  const SizedBox(height: 20),
                  ElevatedButton(
                    onPressed: () {
                      navigatorKey.currentState?.pushReplacementNamed(
                        AppRoutes.splash,
                      );
                    },
                    child: const Text('Go to Home'),
                  ),
                ],
              ),
            ),
          ),
        );
    }
  }
}
