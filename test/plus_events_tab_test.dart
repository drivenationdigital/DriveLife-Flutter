import 'dart:async';
import 'dart:convert';

import 'package:drivelife/models/membership_tier.dart';
import 'package:drivelife/routes.dart';
import 'package:drivelife/screens/subscription/plus_events_tab.dart';
import 'package:drivelife/screens/subscription/plus_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// The events tab reads its list off the server.
///
/// What has to hold: the rows on screen are the ones the server sent;
/// the discount shown is the VIEWER's tier, not somebody else's; a
/// discount is never shown where there is no ticket to spend it on;
/// the skeleton appears only while there is nothing to show and always
/// comes down; My Events is the ones this person is going to; and
/// tapping a row opens the event.
void main() {
  // fetchEvents asks AuthService for the token and the last known
  // location. Without a handler the secure-storage channel never
  // answers, the fetch never finishes, and the skeleton's shimmer
  // keeps pumpAndSettle spinning for ever.
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();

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

  Widget wrap(
    http.Client client, {
    MembershipTier tier = MembershipTier.plus,
    List<String>? opened,
  }) => MaterialApp(
    onGenerateRoute: (settings) {
      if (settings.name == AppRoutes.eventDetail) {
        final args = settings.arguments as Map<String, dynamic>;
        opened?.add('${(args['event'] as Map)['id']}');

        return MaterialPageRoute(
          builder: (_) => const Scaffold(body: Text('event view')),
        );
      }

      return MaterialPageRoute(
        builder: (_) => Scaffold(
          body: PlusEventsTab(tier: tier, client: client),
        ),
      );
    },
  );

  String payload(List<Map<String, dynamic>> events) =>
      jsonEncode({'success': true, 'events': events});

  Map<String, dynamic> event({
    int id = 1,
    String name = 'JDM Nights',
    String location = 'The Motorist',
    Map<String, int> discount = const {'plus': 0, 'supercharged': 0},
    List<String> exclusive = const [],
    bool hasTickets = true,
    double? distance,
    bool going = false,
  }) => {
    'id': id,
    'name': name,
    'location': location,
    'thumbnail': '',
    'site': 'GB',
    'starts_on': '2027-01-09',
    'start_time': '18:00',
    'member_discount': discount,
    'member_exclusive': exclusive,
    'has_tickets': hasTickets,
    'distance': distance,
    'going': going,
  };

  MockClient serving(List<Map<String, dynamic>> events) =>
      MockClient((_) async => http.Response(payload(events), 200));

  testWidgets('draws the events the server sent', (tester) async {
    await tester.pumpWidget(
      wrap(
        serving([
          event(name: 'JDM Nights'),
          event(id: 2, name: 'Winter Track Evening', location: 'Croft'),
        ]),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('JDM Nights'), findsOneWidget);
    expect(find.text('Winter Track Evening'), findsOneWidget);
    expect(find.text('Sat 9 Jan · 6pm'), findsNWidgets(2));
  });

  group('the discount shown is the viewer\'s', () {
    testWidgets('a Plus member sees the Plus number', (tester) async {
      await tester.pumpWidget(
        wrap(
          serving([
            event(discount: {'plus': 10, 'supercharged': 20}),
          ]),
          tier: MembershipTier.plus,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Members save 10%'), findsOneWidget);
      expect(find.text('Members save 20%'), findsNothing);
    });

    testWidgets('a SuperCharged member sees theirs', (tester) async {
      await tester.pumpWidget(
        wrap(
          serving([
            event(discount: {'plus': 10, 'supercharged': 20}),
          ]),
          tier: MembershipTier.supercharged,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Members save 20%'), findsOneWidget);
    });

    testWidgets('somebody who has not joined is pitched Plus', (tester) async {
      // This screen is the sales pitch, so the entry tier's number is
      // the honest thing to show a free account.
      await tester.pumpWidget(
        wrap(
          serving([
            event(discount: {'plus': 10, 'supercharged': 20}),
          ]),
          tier: MembershipTier.none,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Members save 10%'), findsOneWidget);
    });
  });

  testWidgets('a discount with no ticket to buy is not shown', (tester) async {
    await tester.pumpWidget(
      wrap(
        serving([
          event(discount: {'plus': 20}, hasTickets: false),
        ]),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Members save 20%'), findsNothing);
    expect(find.text('JDM Nights'), findsOneWidget);
  });

  group('exclusivity', () {
    testWidgets('one tier names that tier', (tester) async {
      await tester.pumpWidget(
        wrap(
          serving([
            event(exclusive: ['supercharged']),
          ]),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('SuperCharged only'), findsOneWidget);
    });

    testWidgets('both tiers read as members only', (tester) async {
      await tester.pumpWidget(
        wrap(
          serving([
            event(exclusive: ['plus', 'supercharged']),
          ]),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Members only'), findsOneWidget);
    });

    testWidgets('an exclusive event still shows its discount', (tester) async {
      // The tag says who gets in; the line under it says what it costs
      // them. Both are worth knowing.
      await tester.pumpWidget(
        wrap(
          serving([
            event(exclusive: ['plus'], discount: {'plus': 10}),
          ]),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Plus only'), findsOneWidget);
      expect(find.text('Members save 10%'), findsOneWidget);
    });
  });

  testWidgets('distance gets its own line', (tester) async {
    await tester.pumpWidget(wrap(serving([event(distance: 12.4)])));
    await tester.pumpAndSettle();

    expect(find.text('The Motorist'), findsOneWidget);
    expect(find.text('12 mi'), findsOneWidget);
  });

  testWidgets('a long venue name does not swallow the distance', (
    tester,
  ) async {
    // The reason they are two lines. Sharing one, the venue's
    // ellipsis ate the distance - the shortest and most useful part.
    await tester.pumpWidget(
      wrap(
        serving([
          event(
            location: 'Caffeine and Machine, Ettington, Stratford-upon-Avon',
            distance: 4.25,
          ),
        ]),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('4.3 mi'), findsOneWidget);
  });

  testWidgets('no venue and no distance leaves no empty line', (tester) async {
    await tester.pumpWidget(wrap(serving([event(location: '')])));
    await tester.pumpAndSettle();

    expect(find.text(''), findsNothing);
  });

  group('My Events', () {
    testWidgets('is the ones this person is going to', (tester) async {
      await tester.pumpWidget(
        wrap(
          serving([
            event(name: 'Not mine'),
            event(id: 2, name: 'Mine', going: true),
          ]),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('My Events'), findsOneWidget);

      await tester.tap(find.text('My Events'));
      await tester.pumpAndSettle();

      expect(find.text('Mine'), findsOneWidget);
      expect(find.text('Not mine'), findsNothing);
      expect(find.text("You're going"), findsOneWidget);
    });

    testWidgets('says so when there are none', (tester) async {
      await tester.pumpWidget(wrap(serving([event()])));
      await tester.pumpAndSettle();

      await tester.tap(find.text('My Events'));
      await tester.pumpAndSettle();

      expect(
        find.text('No tickets yet. Anything you book shows up here.'),
        findsOneWidget,
      );
    });
  });

  testWidgets('tapping a row opens the event', (tester) async {
    final opened = <String>[];

    await tester.pumpWidget(wrap(serving([event(id: 145264)]), opened: opened));
    await tester.pumpAndSettle();

    await tester.tap(find.text('JDM Nights'));
    await tester.pumpAndSettle();

    // The id the detail screen needs, off the row the server sent.
    expect(opened, ['145264']);
    expect(find.text('event view'), findsOneWidget);
  });

  testWidgets('the skeleton shows while the fetch is in flight, then goes', (
    tester,
  ) async {
    final held = Completer<http.Response>();

    await tester.pumpWidget(wrap(MockClient((_) => held.future)));
    await tester.pump();

    expect(find.byType(PlusEventsSkeleton), findsOneWidget);
    expect(find.text('JDM Nights'), findsNothing);

    held.complete(http.Response(payload([event()]), 200));
    await tester.pumpAndSettle();

    expect(find.byType(PlusEventsSkeleton), findsNothing);
    expect(find.text('JDM Nights'), findsOneWidget);
  });

  testWidgets('and the skeleton comes down when the fetch fails', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrap(MockClient((_) async => http.Response('nope', 500))),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PlusEventsSkeleton), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a genuinely empty list says so', (tester) async {
    await tester.pumpWidget(wrap(serving([])));
    await tester.pumpAndSettle();

    expect(
      find.text('No events with a member price right now.'),
      findsOneWidget,
    );
  });

  testWidgets('a broken row costs that row, not the tab', (tester) async {
    await tester.pumpWidget(
      wrap(
        MockClient(
          (_) async => http.Response(
            payload([
              {'id': 0, 'name': 'No id'},
              event(name: 'JDM Nights'),
            ]),
            200,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No id'), findsNothing);
    expect(find.text('JDM Nights'), findsOneWidget);
  });
}
