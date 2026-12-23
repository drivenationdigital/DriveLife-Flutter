import 'dart:convert';

import 'package:drivelife/models/membership_tier.dart';
import 'package:drivelife/screens/subscription/plus_discounts_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:drivelife/services/saved_offers.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'member_offers_fixture.dart';

/// Bookmarking an offer, end to end.
///
/// The set lives on PlusScreen, the button is on the detail screen and
/// the filter is on the tab, so a save crosses three widgets and two
/// routes. Every one of them can swallow it silently.
void main() {
  setUp(mockSecureStorage);

  /// One offer, featured, the way the live site has it today.
  http.Client oneOffer() {
    final body = jsonDecode(memberOffersBody(forTier: MembershipTier.plus));
    final offers = (body['offers'] as List).take(1).toList();

    return MockClient(
      (_) async => http.Response(
        jsonEncode({'success': true, 'tier': 'plus', 'offers': offers}),
        200,
      ),
    );
  }

  /// The tab with the set owned above it, as PlusScreen owns it.
  Widget wrap(
    Set<String> saved,
    http.Client client, [
    MembershipTier tier = MembershipTier.plus,
  ]) {
    return MaterialApp(
      home: StatefulBuilder(
        builder: (context, setState) => Scaffold(
          body: PlusDiscountsTab(
            tier: tier,
            saved: saved,
            onToggleSaved: (id) => setState(() {
              saved.contains(id) ? saved.remove(id) : saved.add(id);
            }),
            client: client,
          ),
        ),
      ),
    );
  }

  group('surviving a restart', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      SavedOffers.debugForgetCache();
    });

    test('a bookmark is still there after the app is closed', () async {
      // ── THE BUG THIS PINS ─────────────────────────────────────
      //
      // The set used to live on PlusScreen and nowhere else, so this
      // worked all session and was gone on the next launch. The shell
      // is an IndexedStack, so switching tabs kept it - which is why
      // it looked like it worked right up until somebody quit.
      await SavedOffers.toggle('7', 'motul');

      // What reopening the app does: the cache goes, the disk stays.
      SavedOffers.debugForgetCache();

      expect(await SavedOffers.forUser('7'), {'motul'});
    });

    test('toggling twice takes it off, and that persists too', () async {
      await SavedOffers.toggle('7', 'motul');
      await SavedOffers.toggle('7', 'motul');

      SavedOffers.debugForgetCache();

      expect(await SavedOffers.forUser('7'), isEmpty);
    });

    test('one account cannot see another account\'s bookmarks', () async {
      // This app switches accounts, and the Plus screen is keyed by
      // account so it rebuilds - but the store has to be keyed too, or
      // the next person inherits the last one's saved offers.
      await SavedOffers.toggle('7', 'motul');

      expect(await SavedOffers.forUser('8'), isEmpty);
      expect(await SavedOffers.forUser('7'), {'motul'});
    });

    test('a signed-out reader has nothing, and nothing throws', () async {
      expect(SavedOffers.cachedFor(''), isEmpty);
    });
  });

  testWidgets('saving from the detail screen reaches the Saved filter', (
    tester,
  ) async {
    final saved = <String>{};

    await tester.pumpWidget(wrap(saved, oneOffer()));
    await tester.pumpAndSettle();

    // Under All the one offer is the banner, so that is the only way
    // in to the detail screen.
    expect(find.text('FEATURED'), findsOneWidget);

    await tester.tap(find.text('FEATURED'));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.bookmark_border_rounded));
    await tester.pumpAndSettle();

    expect(saved, {'motul'}, reason: 'the set above the tab was told');

    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Saved'));
    await tester.pumpAndSettle();

    expect(find.text('Club Motul'), findsOneWidget);
    expect(
      find.text(
        'Nothing saved yet. Tap the bookmark on an offer to '
        'keep it here.',
      ),
      findsNothing,
    );
  });

  testWidgets('the live payload draws the banner under All', (tester) async {
    // ── THE EXACT ROW THE SITE SERVES TODAY ───────────────────────
    //
    // Copied from GET /membership/offers rather than built from the
    // demo roster, because the roster differs from it in a way that
    // matters: this offer has NO value for a free account, so it is
    // filtered out for a non-member before the banner is considered.
    final live = MockClient(
      (_) async => http.Response(
        jsonEncode({
          'success': true,
          'tier': 'none',
          'offers': [
            {
              'id': '173403',
              'business_id': '1',
              'business_name': 'Takona',
              'logo_url': 'https://imagedelivery.net/x/y/drivelife',
              'category': 'Detailing & Valeting',
              'offer': {'plus': '20%', 'supercharged': '25%'},
              'summary': 'Something goes here',
              'how_often': 'Every time you shop',
              'about': '',
              'how_to_redeem': '',
              'terms': '',
              'method': 'qr',
              'redemption': <String, dynamic>{},
              'locations': ['online', 'instore'],
              'featured': true,
            },
          ],
        }),
        200,
      ),
    );

    await tester.pumpWidget(wrap(<String>{}, live));
    await tester.pumpAndSettle();

    expect(find.text('FEATURED'), findsOneWidget);

    // Twice: the banner promotes it and the grid still lists it. The
    // banner used to take it out of the grid, which read as the offer
    // being missing from the directory rather than as a promotion.
    expect(find.text('20%'), findsNWidgets(2));
    expect(find.text('Something goes here'), findsNWidgets(2));

    // Once, in the grid card. The banner draws the logo in its place,
    // and this partner has one.
    expect(find.text('Takona'), findsOneWidget);
    expect(find.text('No offers in this category yet.'), findsNothing);
  });

  testWidgets('a free account is shown nothing it cannot have', (tester) async {
    // The same row, read by somebody on no tier. It offers them
    // nothing, so there is no banner and no pill for its category -
    // which is the one way the All tab can legitimately look empty.
    final live = MockClient(
      (_) async => http.Response(
        jsonEncode({
          'success': true,
          'tier': 'none',
          'offers': [
            {
              'id': '173403',
              'business_id': '1',
              'business_name': 'Takona',
              'category': 'Detailing & Valeting',
              'offer': {'plus': '20%'},
              'method': 'qr',
              'locations': ['online'],
              'featured': true,
            },
          ],
        }),
        200,
      ),
    );

    await tester.pumpWidget(wrap(<String>{}, live, MembershipTier.none));
    await tester.pumpAndSettle();

    expect(find.text('FEATURED'), findsNothing);
    expect(find.text('Detailing & Valeting'), findsNothing);
  });

  testWidgets('the one featured offer is on the page under All', (
    tester,
  ) async {
    await tester.pumpWidget(wrap(<String>{}, oneOffer()));
    await tester.pumpAndSettle();

    // Banner AND tile. This partner has no logo in the fixture, so the
    // banner falls back to the name - hence two.
    expect(find.text('Club Motul'), findsNWidgets(2));
    expect(find.text('No offers in this category yet.'), findsNothing);
  });
}
