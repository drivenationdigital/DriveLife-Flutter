import 'package:drivelife/models/user_model.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/providers/upload_post_provider.dart';
import 'package:drivelife/providers/user_provider.dart';
import 'package:drivelife/screens/garage/vehicle_detail_screen.dart';
import 'package:drivelife/services/user_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// The row under the gallery on somebody else's vehicle.
///
/// ── WHAT THESE GUARD ────────────────────────────────────────────────
///
/// A visitor to a vehicle page had nothing to do on it. The owner got
/// Edit, Upgrades and Reminders; everybody else got an empty strip of
/// white where those buttons would have been.
///
/// The row that fills it is a heart with its count and a Follow button,
/// and the one thing Follow must not do is follow the car. There is no
/// such thing as following a vehicle here - it follows whoever owns it,
/// through the same endpoint and the same provider list as the button
/// on that person's profile, so the two screens cannot disagree about
/// a person who was just followed.
///
/// So these check who the row is drawn for, and that the id handed to
/// the follow call is the OWNER's and not the vehicle's.
class _FakeUserService extends UserService {
  _FakeUserService({this.answer = true});

  /// What the endpoint says. False is a failure, which the button has
  /// to undo rather than keep.
  final bool answer;

  /// Every (followed, follower) pair asked for, in order.
  final List<List<int>> asked = [];

  @override
  Future<bool> followUser(int userId, int sessionUserId) async {
    asked.add([userId, sessionUserId]);
    return answer;
  }
}

void main() {
  /// A loaded vehicle, as the cache holds it.
  ///
  /// Owned by 42. The vehicle's own id is 1, which is what makes the
  /// "followed the car instead of the owner" mistake visible.
  Map<String, dynamic> vehicle({int ownerId = 42, int likes = 3}) => {
    'id': 1,
    'make': 'Ford',
    'model': 'Mustang',
    'variant': '',
    'owner_id': ownerId,
    'owner': const {'username': 'driver', 'name': 'Driver'},
    'cover_photo': '',
    'gallery': const [],
    'likes': likes,
    'is_liked': false,
    'vehicle_bhp': 480,
    'vehicle_top_speed': 155,
  };

  /// Signed in as [id], already following everybody in [following].
  User person(int id, {List<String> following = const []}) =>
      User.fromJson({'id': id, 'username': 'me', 'following': following});

  /// Opens the page on a cached vehicle, so nothing waits on a network.
  ///
  /// [me] null is a signed-out visitor.
  Future<_FakeUserService> open(
    WidgetTester tester, {
    required User? me,
    Map<String, dynamic>? car,
    bool answer = true,
  }) async {
    final service = _FakeUserService(answer: answer);
    final users = UserProvider();

    if (me != null) users.updateUser(me);

    VehicleCache.clearAll();
    VehicleCache.put('1', car ?? vehicle());

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ThemeProvider>(create: (_) => ThemeProvider()),
          ChangeNotifierProvider<UserProvider>.value(value: users),
          // The posts grid in the third tab reads it.
          ChangeNotifierProvider<UploadPostProvider>(
            create: (_) => UploadPostProvider(),
          ),
        ],
        child: MaterialApp(
          home: VehicleDetailScreen(garageId: '1', userService: service),
        ),
      ),
    );

    await tester.pump();
    await tester.pump();

    return service;
  }

  /// Taps Public, which is below the tiles and may be off screen.
  ///
  /// ensureVisible first: a tap at a point outside the viewport hits
  /// nothing and does not fail, so without this the assertions below
  /// would be testing the page they started on.
  Future<void> enterPreview(WidgetTester tester) async {
    await tester.ensureVisible(find.text('Public'));
    await tester.pump();
    await tester.tap(find.text('Public'));
    await tester.pump();
    await tester.pump();
  }

  group('the public page', () {
    testWidgets('the owner card straddles the seam', (tester) async {
      // The same join as the owner's reminder card, and the same trap:
      // a Column inside Positioned.fill defaults to centre alignment,
      // and a ColoredBox with no child then collapses to zero width
      // and paints nothing - which reads as the card being stacked
      // under the header rather than laid across it.
      await open(tester, me: person(7));

      final black = tester.getRect(
        find.byKey(const ValueKey('public-seam-black')),
      );
      final card = tester.getRect(
        find.byKey(const ValueKey('public-owner-card')),
      );

      expect(black.width, 800);
      expect(black.top, lessThanOrEqualTo(card.top));
      expect(black.bottom, greaterThan(card.top));
      expect(black.bottom, lessThan(card.bottom));
    });

    testWidgets('a visitor is not offered the camera', (tester) async {
      // The thumbnail is the same widget on both pages. The button on
      // the corner of it adds photographs to the car, which is not a
      // thing a visitor can do to somebody else's.
      await open(tester, me: person(7));

      expect(find.byIcon(Icons.photo_camera_rounded), findsNothing);
    });

    testWidgets('two tabs, and both of them count', (tester) async {
      await open(tester, me: person(7));

      expect(find.text('Photos'), findsOneWidget);
      expect(find.text('Upgrades'), findsOneWidget);
      // Posts and Tags were tabs of their own and are one grid now.
      expect(find.text('Posts'), findsNothing);
      expect(find.text('Tags'), findsNothing);
    });

    testWidgets('whose car it is, and a way to their profile', (tester) async {
      await open(tester, me: person(7));

      expect(find.text('@driver'), findsOneWidget);
      expect(find.text('Owner'), findsOneWidget);
      expect(find.byIcon(Icons.chevron_right_rounded), findsOneWidget);
    });
  });

  group('who the row is drawn for', () {
    testWidgets('a visitor gets the heart and Follow', (tester) async {
      await open(tester, me: person(7));

      expect(find.text('Follow'), findsOneWidget);
      // The count, with the word dropped: the heart says what it is and
      // the row has only so much width.
      expect(find.text('3'), findsOneWidget);
      expect(find.text('3 likes'), findsNothing);
    });

    testWidgets('a visitor does not get the owner\'s tools', (tester) async {
      await open(tester, me: person(7));

      // By icon, not by word: "Upgrades" is also the name of a tab
      // further down the page, so the word alone proves nothing about
      // this row.
      expect(find.byIcon(Icons.edit_outlined), findsNothing);
      expect(find.byIcon(Icons.build_outlined), findsNothing);
      expect(find.byIcon(Icons.notifications_none_rounded), findsNothing);
    });

    testWidgets('the owner gets their own panel, not this row', (tester) async {
      // The owner's view is not this row at all now - it is what is
      // due, four tiles, and Edit and Public. Following yourself is
      // still not a thing.
      await open(tester, me: person(42));

      expect(find.byIcon(Icons.edit_outlined), findsOneWidget);
      expect(find.text('Public'), findsOneWidget);
      // Adding a photograph is the camera on the cover now, not a
      // button in this row.
      expect(find.text('Add photo'), findsNothing);
      expect(find.text('Follow'), findsNothing);
      // The like button belongs to the public page, which is what
      // Public shows them.
      expect(find.text('3 likes'), findsNothing);
    });

    testWidgets('the owner previewing sees the public page', (tester) async {
      // What Public is for: the tabs, the like count, and none of the
      // owner's tools.
      await open(tester, me: person(42));

      await enterPreview(tester);

      expect(find.byIcon(Icons.edit_outlined), findsNothing);
      // The card, by key, not the word "Photos": the owner's own page
      // has a Photos tile on it, so the word proves nothing about
      // which of the two pages is on screen.
      expect(find.byKey(const ValueKey('public-owner-card')), findsOneWidget);
      expect(find.text('3 likes'), findsOneWidget);
      // Not Follow: the only person it could follow here is them.
      expect(find.text('Follow'), findsNothing);
    });

    testWidgets('the owner can leave the preview', (tester) async {
      await open(tester, me: person(42));

      await enterPreview(tester);

      await tester.tap(find.text('Done'));
      await tester.pump();
      await tester.pump();

      expect(find.text('Public'), findsOneWidget);
      expect(find.byKey(const ValueKey('public-owner-card')), findsNothing);
    });

    testWidgets('signed out, the like button is the whole row', (tester) async {
      // Follow would have nobody to follow from, so it is not offered
      // rather than offered and inert.
      await open(tester, me: null);

      expect(find.text('Follow'), findsNothing);
      expect(find.text('3 likes'), findsOneWidget);
    });

    testWidgets('a vehicle with no owner id offers no Follow', (tester) async {
      // An older payload, or a row whose owner has gone. Nothing to
      // follow, and a button that cannot work is worse than no button.
      await open(tester, me: person(7), car: vehicle(ownerId: 0));

      expect(find.text('Follow'), findsNothing);
      expect(find.text('3 likes'), findsOneWidget);
    });
  });

  group('already following', () {
    testWidgets('reads Following for somebody they follow', (tester) async {
      // Seeded from the session user's own list, which is the same
      // thing the owner's profile reads.
      await open(tester, me: person(7, following: const ['42']));

      expect(find.text('Following'), findsOneWidget);
      expect(find.text('Follow'), findsNothing);
    });

    testWidgets('following somebody else does not count', (tester) async {
      await open(tester, me: person(7, following: const ['99', '100']));

      expect(find.text('Follow'), findsOneWidget);
      expect(find.text('Following'), findsNothing);
    });

    testWidgets('an id with a stray space still matches', (tester) async {
      // The list is strings from an API, and has carried both ' 42'
      // and 42 at different times. Compared as numbers for that
      // reason: a space must not offer to follow somebody twice.
      await open(tester, me: person(7, following: const [' 42 ']));

      expect(find.text('Following'), findsOneWidget);
    });
  });

  group('pressing it', () {
    testWidgets('follows the OWNER, not the vehicle', (tester) async {
      // The whole point of the row. The vehicle is 1 and its owner is
      // 42, and the call has to carry 42.
      final service = await open(tester, me: person(7));

      await tester.tap(find.text('Follow'));
      await tester.pumpAndSettle();

      expect(service.asked, [
        [42, 7],
      ]);
    });

    testWidgets('says Following straight away', (tester) async {
      // Optimistic, like the heart beside it: a round trip to watch the
      // word change is the difference between a button that feels
      // connected and one that feels broken.
      await open(tester, me: person(7));

      await tester.tap(find.text('Follow'));
      await tester.pump();

      expect(find.text('Following'), findsOneWidget);
    });

    testWidgets('tells the rest of the app', (tester) async {
      // Without this, following somebody here and then opening their
      // profile would offer to follow them again.
      final users = UserProvider();
      users.updateUser(person(7));

      VehicleCache.clearAll();
      VehicleCache.put('1', vehicle());

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<ThemeProvider>(
              create: (_) => ThemeProvider(),
            ),
            ChangeNotifierProvider<UserProvider>.value(value: users),
            ChangeNotifierProvider<UploadPostProvider>(
              create: (_) => UploadPostProvider(),
            ),
          ],
          child: MaterialApp(
            home: VehicleDetailScreen(
              garageId: '1',
              userService: _FakeUserService(),
            ),
          ),
        ),
      );

      await tester.pump();
      await tester.pump();

      await tester.tap(find.text('Follow'));
      await tester.pumpAndSettle();

      expect(users.user?.following, contains('42'));
    });

    testWidgets('unfollows somebody they follow', (tester) async {
      final service = await open(
        tester,
        me: person(7, following: const ['42']),
      );

      await tester.tap(find.text('Following'));
      await tester.pumpAndSettle();

      // Same endpoint, which is a toggle on the server.
      expect(service.asked, [
        [42, 7],
      ]);
      expect(find.text('Follow'), findsOneWidget);
    });

    testWidgets('a failed call puts the button back', (tester) async {
      // A failure is not a successful follow. Leaving the word moved
      // would show Following for somebody the server never recorded.
      await open(tester, me: person(7), answer: false);

      await tester.tap(find.text('Follow'));
      await tester.pumpAndSettle();

      expect(find.text('Follow'), findsOneWidget);
      expect(find.text('Could not save that. Try again.'), findsOneWidget);
    });

    testWidgets('a failed call tells the rest of the app nothing', (
      tester,
    ) async {
      final users = UserProvider();
      users.updateUser(person(7));

      VehicleCache.clearAll();
      VehicleCache.put('1', vehicle());

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<ThemeProvider>(
              create: (_) => ThemeProvider(),
            ),
            ChangeNotifierProvider<UserProvider>.value(value: users),
            ChangeNotifierProvider<UploadPostProvider>(
              create: (_) => UploadPostProvider(),
            ),
          ],
          child: MaterialApp(
            home: VehicleDetailScreen(
              garageId: '1',
              userService: _FakeUserService(answer: false),
            ),
          ),
        ),
      );

      await tester.pump();
      await tester.pump();

      await tester.tap(find.text('Follow'));
      await tester.pumpAndSettle();

      expect(users.user?.following ?? const [], isNot(contains('42')));
    });
  });

  group('a dream car', () {
    // A car nobody owns gets a page of its own: the photograph in the
    // middle, 0-62 where an owned car counts upgrades, and one grid of
    // photographs instead of two tabs. Nothing on it can be due,
    // fitted or filed.
    Map<String, dynamic> dream({int ownerId = 42}) => {
      ...vehicle(ownerId: ownerId),
      'primary_car': '2',
      'vehicle_062': 3.4,
    };

    /// A window tall enough for the whole page.
    ///
    /// The default 800x600 test window puts a 4:3 photograph across
    /// most of it, so the card below the hero is never laid out - a
    /// sliver off the bottom of the viewport is not built, and a
    /// finder then reports it missing rather than off screen.
    Future<void> openTall(
      WidgetTester tester, {
      required User? me,
      required Map<String, dynamic> car,
    }) async {
      tester.view.physicalSize = const Size(420, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await open(tester, me: me, car: car);
    }

    testWidgets('says what it is, and counts 0-62 rather than upgrades', (
      tester,
    ) async {
      await open(tester, me: person(7), car: dream());

      expect(find.byKey(const ValueKey('dream-badge')), findsOneWidget);
      expect(find.text('0-62 MPH'), findsOneWidget);
      expect(find.text('UPGRADES'), findsNothing);
    });

    testWidgets('has no tabs, because there is one thing to show', (
      tester,
    ) async {
      await open(tester, me: person(7), car: dream());

      expect(find.byType(TabBar), findsNothing);
      expect(find.text('Upgrades'), findsNothing);
    });

    testWidgets('the card says whose dream it is', (tester) async {
      await openTall(tester, me: person(7), car: dream());

      expect(find.text('@driver'), findsOneWidget);
      expect(find.text('Dream garage'), findsOneWidget);
      expect(find.text('Owner'), findsNothing);
    });

    testWidgets('a visitor gets Follow, the owner gets Edit', (tester) async {
      await openTall(tester, me: person(7), car: dream());

      expect(find.text('Follow'), findsOneWidget);
      expect(find.text('Edit'), findsNothing);
      // Two buttons, not three. A visitor's Photos button pointed at
      // the grid directly below the card it sat in.
      expect(find.text('Photos'), findsNothing);
    });

    testWidgets('the owner gets Edit, not Follow', (tester) async {
      await openTall(tester, me: person(42), car: dream());

      expect(find.text('Edit'), findsOneWidget);
      expect(find.text('Follow'), findsNothing);
      // Theirs opens the screen where the cover is chosen, which is
      // not something a visitor has any use for.
      expect(find.text('Photos'), findsOneWidget);
      // The owner's tiles and checklist are not on this page: a car
      // nobody owns has nothing due and no paperwork.
      expect(find.text('Documents'), findsNothing);
      expect(find.text('Reminders'), findsNothing);
    });

    testWidgets('an owned car is still the owned page', (tester) async {
      await open(tester, me: person(7));

      expect(find.byKey(const ValueKey('dream-badge')), findsNothing);
      expect(find.text('UPGRADES'), findsOneWidget);
    });
  });
}
