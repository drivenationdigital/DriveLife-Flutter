import 'dart:convert';

import 'package:drivelife/models/membership_tier.dart';
import 'package:drivelife/providers/membership_config_provider.dart';
import 'package:drivelife/screens/subscription/plus_discounts_tab.dart';
import 'package:drivelife/screens/subscription/plus_events_tab.dart';
import 'package:drivelife/screens/subscription/plus_perks_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';

import 'member_offers_fixture.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Pull to refresh on all three membership tabs.
///
/// The failure this guards against is a pull that LOOKS like it works:
/// the spinner turns, nothing is fetched, and the screen shows the
/// same stale thing. Two ways that happens here, and both have bitten
/// already - a scrollable too short to over-scroll never starts the
/// gesture at all, and MembershipConfigProvider.refresh() throttles
/// itself to an hour unless it is forced.
///
/// So each test counts REQUESTS, not spinners.
void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (call) async => null,
        );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          null,
        );
  });

  /// Drag far enough to arm the indicator, then let it finish.
  ///
  /// RefreshIndicator wants a quarter of the VIEWPORT's height before
  /// it fires, so the distance has to be read off the viewport rather
  /// than hardcoded - 300pt arms it on a 600pt screen and does
  /// nothing on a tall one.
  Future<void> pull(WidgetTester tester) async {
    final height =
        tester.view.physicalSize.height / tester.view.devicePixelRatio;

    await tester.fling(
      find.byType(Scrollable).first,
      Offset(0, height * 0.35),
      1000,
    );
    await tester.pumpAndSettle();
  }

  // 'success' matters: without it refresh() returns before setting
  // _fetchedAt, the hourly throttle never engages, and a test for
  // forcing it would pass whether or not it was forced.
  String configBody() => jsonEncode({
    'success': true,
    'version': 2,
    'tiers': {
      'plus': {
        'tagline': 'From the server',
        'benefits': [
          {'icon': 'star', 'title': 'Free car wash', 'detail': 'Tuesdays.'},
        ],
      },
    },
  });

  group('the perks tab', () {
    testWidgets('pulling asks the server again', (tester) async {
      var calls = 0;

      final config = MembershipConfigProvider(
        client: MockClient((_) async {
          calls++;

          return http.Response(configBody(), 200);
        }),
      );

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: config,
          child: const MaterialApp(
            home: Scaffold(body: PlusPerksTab(tier: MembershipTier.plus)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final onOpen = calls;
      expect(onOpen, greaterThan(0));

      await pull(tester);

      // The point of force: refresh() keeps itself to one fetch an
      // hour, so an unforced pull here would do absolutely nothing
      // and still show a spinner.
      expect(calls, greaterThan(onOpen));
    });
  });

  group('the events tab', () {
    testWidgets('pulling fetches the list again', (tester) async {
      var calls = 0;

      final client = MockClient((_) async {
        calls++;

        return http.Response(
          jsonEncode({
            'success': true,
            'events': [
              {
                'id': 1,
                'name': 'JDM Nights',
                'location': 'The Motorist',
                'thumbnail': '',
                'starts_on': '2027-01-09',
                'start_time': '18:00',
                'member_discount': {'plus': 0},
                'member_exclusive': <String>[],
                'has_tickets': true,
                'going': false,
              },
            ],
          }),
          200,
        );
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlusEventsTab(tier: MembershipTier.plus, client: client),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(calls, 1);

      await pull(tester);

      expect(calls, 2);
      expect(find.text('JDM Nights'), findsOneWidget);
    });

    testWidgets('a failed pull keeps the list that was there', (tester) async {
      var calls = 0;

      final client = MockClient((_) async {
        calls++;

        if (calls == 1) {
          return http.Response(
            jsonEncode({
              'success': true,
              'events': [
                {
                  'id': 1,
                  'name': 'JDM Nights',
                  'location': 'The Motorist',
                  'thumbnail': '',
                  'starts_on': '2027-01-09',
                  'start_time': '18:00',
                  'member_discount': {'plus': 0},
                  'member_exclusive': <String>[],
                  'has_tickets': true,
                  'going': false,
                },
              ],
            }),
            200,
          );
        }

        return http.Response('nope', 500);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlusEventsTab(tier: MembershipTier.plus, client: client),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('JDM Nights'), findsOneWidget);

      await pull(tester);

      // A pull with no signal must not read as "no events on".
      expect(calls, 2);
      expect(find.text('JDM Nights'), findsOneWidget);
      expect(
        find.text('No events with a member price right now.'),
        findsNothing,
      );
    });
  });

  testWidgets('a short list can still be pulled', (tester) async {
    // The other half of a dead pull: a list that does not fill the
    // screen will not over-scroll on the default physics, so the
    // gesture never starts. An empty diary is exactly when somebody
    // pulls hardest.
    var calls = 0;

    // Tall enough that an empty tab cannot fill it. At the default
    // 600pt the empty state plus the bottom-nav clearance is already
    // taller than the viewport, so the list scrolls on any physics
    // and the test proves nothing.
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final client = MockClient((_) async {
      calls++;

      return http.Response(
        jsonEncode({'success': true, 'events': <Object>[]}),
        200,
      );
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlusEventsTab(tier: MembershipTier.plus, client: client),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('No events with a member price right now.'),
      findsOneWidget,
    );
    expect(calls, 1);

    await pull(tester);

    expect(calls, 2);
  });

  group('the discounts tab', () {
    testWidgets('pulling asks the server again', (tester) async {
      var calls = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlusDiscountsTab(
              tier: MembershipTier.plus,
              saved: const {},
              onToggleSaved: (_) {},
              client: memberOffersClient(
                forTier: MembershipTier.plus,
                onCall: () => calls++,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Twice: the banner promotes the featured offer and the grid
      // still lists it.
      expect(find.text('Club Motul'), findsNWidgets(2));
      expect(calls, 1);

      await pull(tester);

      expect(calls, 2);
    });
  });
}
