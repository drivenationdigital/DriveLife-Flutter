import 'dart:async';
import 'dart:convert';

import 'package:drivelife/models/membership_tier.dart';
import 'package:drivelife/providers/membership_config_provider.dart';
import 'package:drivelife/screens/subscription/plus_perks_tab.dart';
import 'package:drivelife/screens/subscription/plus_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The perks tab now reads its copy off the server rather than out of
/// the binary.
///
/// Two things have to hold. The words on screen must be the ones the
/// server sent, or editing them in WordPress does nothing. And the
/// skeleton must appear only while there is genuinely nothing to show
/// and must always come down - a skeleton that outlives its fetch is
/// worse than the stale copy it replaced.
void main() {
  Widget wrap(MembershipConfigProvider config) => MultiProvider(
    providers: [ChangeNotifierProvider.value(value: config)],
    child: const MaterialApp(
      home: Scaffold(body: PlusPerksTab(tier: MembershipTier.plus)),
    ),
  );

  // A payload in the shape membership-config returns, cached on this
  // device. Going in through the real cache rather than a test hook,
  // so the parse being tested is the one that runs in production.
  void cache(List<Map<String, String>> benefits) {
    SharedPreferences.setMockInitialValues({
      'membership_config_v1': jsonEncode({
        'version': 9,
        'tiers': {
          'plus': {'tagline': 'From the server', 'benefits': benefits},
        },
      }),
    });
  }

  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('draws the copy the server sent, not the bundled copy', (
    tester,
  ) async {
    cache([
      {'icon': 'star', 'title': 'Free car wash', 'detail': 'Every Tuesday.'},
      {'icon': 'map', 'title': 'Tour priority'},
    ]);

    final config = MembershipConfigProvider();
    await config.load();

    await tester.pumpWidget(wrap(config));
    await tester.pumpAndSettle();

    expect(find.text('Free car wash'), findsOneWidget);
    expect(find.text('Every Tuesday.'), findsOneWidget);
    expect(find.text('Tour priority'), findsOneWidget);

    // The bundled list is gone, not merged with it. A server that
    // removes a perk has to be able to remove it.
    expect(find.text('Ad-free app experience'), findsNothing);
    expect(find.byType(PlusPerksSkeleton), findsNothing);
  });

  testWidgets('a skeleton while the first fetch is still running', (
    tester,
  ) async {
    // Nothing cached and the server holding the line open, so the
    // app genuinely has no answer: the one state the skeleton is for.
    final held = Completer<http.Response>();
    final config = MembershipConfigProvider(
      client: MockClient((_) => held.future),
    );

    await tester.pumpWidget(wrap(config));
    await tester.pump();

    expect(find.byType(PlusPerksSkeleton), findsOneWidget);
    expect(find.text('Included with your membership'), findsNothing);

    // And it gives way to the real thing the moment the server speaks.
    held.complete(
      http.Response(
        jsonEncode({
          'success': true,
          'tiers': {
            'plus': {
              'tagline': 'x',
              'benefits': [
                {'icon': 'star', 'title': 'Arrived late'},
              ],
            },
          },
        }),
        200,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(PlusPerksSkeleton), findsNothing);
    expect(find.text('Arrived late'), findsOneWidget);
  });

  testWidgets('and the skeleton comes down when that fetch fails', (
    tester,
  ) async {
    // There is no network in a widget test, so the fetch started by
    // initState fails - which is the case that used to leave the
    // skeleton up for good, because a failed refresh notified nobody.
    final config = MembershipConfigProvider();

    await tester.pumpWidget(wrap(config));
    await tester.pumpAndSettle();

    expect(find.byType(PlusPerksSkeleton), findsNothing);

    // Fell back to the words compiled into this build rather than to
    // an empty list.
    expect(find.text('Ad-free app experience'), findsOneWidget);
  });

  testWidgets('cached copy means no skeleton at all', (tester) async {
    cache([
      {'icon': 'star', 'title': 'Cached perk'},
    ]);

    final config = MembershipConfigProvider();
    await config.load();

    await tester.pumpWidget(wrap(config));
    await tester.pump();

    // Even with the launch refresh still in flight: there is real copy
    // on screen, and replacing it with a skeleton is a step backwards.
    expect(find.byType(PlusPerksSkeleton), findsNothing);
    expect(find.text('Cached perk'), findsOneWidget);
  });

  testWidgets('the skeleton fits the narrow phones', (tester) async {
    // Same sweep the other Plus tabs get. A skeleton that overflows is
    // a red-striped screen on exactly the launch where the app has
    // nothing else to show.
    for (final width in [320.0, 360.0, 390.0]) {
      tester.view.physicalSize = Size(width, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: PlusPerksSkeleton())),
      );
      await tester.pump();

      expect(tester.takeException(), isNull, reason: 'at ${width}pt');
    }
  });

  testWidgets('a tier with nothing sold for it draws no rows', (tester) async {
    final config = MembershipConfigProvider();
    await config.load();

    await tester.pumpWidget(
      MultiProvider(
        providers: [ChangeNotifierProvider.value(value: config)],
        child: const MaterialApp(
          home: Scaffold(body: PlusPerksTab(tier: MembershipTier.none)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Included with your membership'), findsOneWidget);
    expect(find.text('Active'), findsNothing);
  });
}
