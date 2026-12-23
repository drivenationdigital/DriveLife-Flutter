import 'dart:convert';

import 'package:drivelife/models/membership_tier.dart';
import 'package:drivelife/models/partner_discount.dart';
import 'package:drivelife/screens/subscription/plus_discounts_tab.dart';
import 'package:drivelife/screens/subscription/plus_events_tab.dart';
import 'package:drivelife/providers/membership_config_provider.dart';
import 'package:drivelife/screens/subscription/plus_perks_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'member_offers_fixture.dart';

void main() {
  setUp(mockSecureStorage);

  group('three values, one per tier', () {
    const tiered = TierValue(free: 'free', plus: 'plus', supercharged: 'super');

    test('each tier reads its own', () {
      expect(tiered.forTier(MembershipTier.none), 'free');
      expect(tiered.forTier(MembershipTier.plus), 'plus');
      expect(tiered.forTier(MembershipTier.supercharged), 'super');
    });

    test('a flat value is the same for everybody', () {
      const flat = TierValue.flat('10% off');

      for (final tier in MembershipTier.values) {
        expect(flat.forTier(tier), '10% off');
      }
    });

    test('members-only gives a free account nothing at all', () {
      const members = TierValue.membersOnly('10% off');

      // Null, not an empty string. The difference is a row that is not
      // drawn against a row drawn blank.
      expect(members.forTier(MembershipTier.none), isNull);
      expect(members.forTier(MembershipTier.plus), '10% off');
      expect(members.forTier(MembershipTier.supercharged), '10% off');
    });

    test('availability follows the offer, not the tier alone', () {
      const membersOnly = PartnerDiscount(
        id: 'x',
        businessId: 'b',
        businessName: 'X',
        category: 'Tyres',
        offer: TierValue.membersOnly('5% off'),
        summary: '',
        howOften: '',
        about: '',
        howToRedeem: '',
        terms: '',
        method: RedemptionMethod.code,
        redemption: TierValue.membersOnly('CODE'),
        locations: {RedemptionLocation.online},
      );

      expect(membersOnly.availableTo(MembershipTier.none), isFalse);
      expect(membersOnly.availableTo(MembershipTier.plus), isTrue);
    });
  });

  group('the demo roster', () {
    test('every discount a tier can see has something to redeem', () {
      // The pairing that matters: an offer with no redemption value
      // puts a live Redeem button on screen with nothing behind it.
      for (final d in PartnerDiscount.demo) {
        for (final tier in MembershipTier.values) {
          if (!d.availableTo(tier)) continue;

          expect(
            d.redemption.forTier(tier),
            isNotNull,
            reason:
                '${d.id} offers ${tier.label} a discount but gives '
                'it nothing to redeem with',
          );
        }
      }
    });

    test('every discount links to a business and a location', () {
      for (final d in PartnerDiscount.demo) {
        expect(d.businessId, isNotEmpty, reason: d.id);
        // Neither tickbox ticked means an offer nobody can use
        // anywhere.
        expect(d.locations, isNotEmpty, reason: d.id);
      }
    });

    test('at most one is featured', () {
      // The tab draws the first it finds as the banner; a second would
      // silently never appear.
      expect(
        PartnerDiscount.demo.where((d) => d.featured).length,
        lessThanOrEqualTo(1),
      );
    });

    test('the filter row starts with All and Saved', () {
      final categories = PartnerDiscount.categoriesOf(PartnerDiscount.demo);

      expect(categories.take(2), ['All', 'Saved']);
      // And no category twice, however many partners share one.
      expect(categories.toSet().length, categories.length);
    });
  });

  group('parsing the endpoint', () {
    Map<String, dynamic> row([Map<String, dynamic> over = const {}]) => {
      'id': 'motul',
      'business_id': '567',
      'business_name': 'Club Motul',
      'logo_url': '',
      'category': 'Oils',
      'offer': {'plus': '15% off', 'supercharged': '20% off'},
      'summary': 'Member-only discount',
      'how_often': 'Every time you shop',
      'about': 'Who they are.',
      'how_to_redeem': 'Show it at the till.',
      'terms': 'Excludes sale items.',
      'method': 'qr',
      'redemption': {'plus': 'DLP-7F3K-92QX'},
      'locations': ['online', 'instore'],
      'featured': true,
      ...over,
    };

    test('a full row', () {
      final d = PartnerDiscount.fromJson(row())!;

      expect(d.id, 'motul');
      expect(d.businessName, 'Club Motul');
      expect(d.offer.plus, '15% off');
      expect(d.method, RedemptionMethod.qr);
      expect(d.featured, isTrue);
    });

    test('instore becomes inStore', () {
      // The wire spells it the way ACF and the database do. Nothing
      // on either side carries the other's spelling.
      expect(PartnerDiscount.fromJson(row())!.locations, {
        RedemptionLocation.online,
        RedemptionLocation.inStore,
      });
    });

    test('an unknown location is dropped, not fatal', () {
      final d = PartnerDiscount.fromJson(
        row({
          'locations': ['online', 'teleport'],
        }),
      )!;

      expect(d.locations, {RedemptionLocation.online});
    });

    test('an empty logo url is null, so the name is drawn', () {
      // PHP has no null in post meta, so an absent logo arrives as ''.
      // '' would be a broken <img>; null is what tells the card to
      // draw the partner's name instead.
      expect(PartnerDiscount.fromJson(row())!.logoUrl, isNull);
    });

    test('a tier left out of the offer map gets nothing', () {
      final d = PartnerDiscount.fromJson(row())!;

      expect(d.offer.free, isNull);
      expect(d.availableTo(MembershipTier.none), isFalse);
      expect(d.availableTo(MembershipTier.plus), isTrue);
    });

    group('rows the app refuses', () {
      final broken = {
        'no business name': {'business_name': ''},
        'no business id': {'business_id': ''},
        'no id': {'id': ''},
        'no value for any tier': {'offer': <String, dynamic>{}},
        'a method with no screen': {'method': 'carrier-pigeon'},
        'no method': {'method': ''},
        'nowhere to use it': {'locations': <String>[]},
        'only unknown locations': {
          'locations': ['teleport'],
        },
      };

      broken.forEach((why, over) {
        test(why, () => expect(PartnerDiscount.fromJson(row(over)), isNull));
      });
    });

    test('the fixture round-trips the whole roster', () {
      // Proves the fixture and the model agree, which is what lets
      // every widget test above trust it.
      final body = jsonDecode(memberOffersBody(forTier: MembershipTier.plus));
      final parsed = (body['offers'] as List)
          .cast<Map<String, dynamic>>()
          .map(PartnerDiscount.fromJson)
          .nonNulls
          .toList();

      expect(parsed.length, PartnerDiscount.demo.length);
      expect(parsed.map((d) => d.id), PartnerDiscount.demo.map((d) => d.id));
    });

    group('the codes the server hands over', () {
      test('a plus member gets the plus code and no other', () {
        final body = jsonDecode(memberOffersBody(forTier: MembershipTier.plus));
        final motul = PartnerDiscount.fromJson(
          (body['offers'] as List).first as Map<String, dynamic>,
        )!;

        expect(motul.redemption.plus, 'DLP-7F3K-92QX');
        expect(motul.redemption.supercharged, isNull);
        expect(motul.redemption.free, isNull);
      });

      test('a signed-out reader gets no code at all', () {
        // ── WHAT THIS ACTUALLY GUARDS ───────────────────────────
        //
        // Not a UI rule - a revenue one. The headline values are the
        // sales pitch and come back to anybody, but a partner code
        // handed to somebody who never paid is the product given
        // away, and no partner honours the scheme twice. The server
        // is what enforces it; this pins the shape the app expects
        // so a change on either side is visible here.
        final body = jsonDecode(memberOffersBody());
        final motul = PartnerDiscount.fromJson(
          (body['offers'] as List).first as Map<String, dynamic>,
        )!;

        expect(motul.redemption.isEmpty, isTrue);
        // But the pitch survives intact.
        expect(motul.offer.plus, '15% off');
        expect(motul.offer.supercharged, '20% off');
      });

      test('a free account reads the free code, not "none"', () {
        // MembershipTier.none is what the membership row calls a free
        // account; these fields call it 'free'. Getting that wrong
        // silently gives every free-tier offer no code.
        final body = jsonDecode(memberOffersBody(forTier: MembershipTier.none));
        final parsed = (body['offers'] as List)
            .cast<Map<String, dynamic>>()
            .map(PartnerDiscount.fromJson)
            .nonNulls
            .where((d) => d.availableTo(MembershipTier.none));

        expect(parsed, isNotEmpty);

        for (final d in parsed) {
          expect(
            d.redemption.forTier(MembershipTier.none),
            isNotNull,
            reason: '${d.id} offers a free account something to redeem',
          );
        }
      });
    });
  });

  _narrowScreens();

  group('the discounts tab', () {
    Widget wrap(MembershipTier tier, Set<String> saved) => MaterialApp(
      home: Scaffold(
        body: PlusDiscountsTab(
          tier: tier,
          saved: saved,
          onToggleSaved: (_) {},
          // The tab fetches now, so without a client it holds the
          // skeleton up and there are no cards to assert about.
          client: memberOffersClient(forTier: tier),
        ),
      ),
    );

    testWidgets('a tier never sees an offer it cannot have', (tester) async {
      await tester.pumpWidget(wrap(MembershipTier.none, {}));
      await tester.pumpAndSettle();

      // Both halves, because findsNothing alone passes on a blank
      // screen - and a blank screen is exactly what a broken fetch
      // leaves behind. So: the two a free account does get are on the
      // page, and the four it does not are nowhere.
      var shown = 0;

      for (final d in PartnerDiscount.demo) {
        if (d.availableTo(MembershipTier.none)) {
          shown++;
          continue;
        }

        expect(
          find.text(d.businessName),
          findsNothing,
          reason: '${d.id} is not available to a free account',
        );
      }

      expect(shown, 2);
      expect(find.text('Detailing partner'), findsOneWidget);
      expect(find.text('Parts partner'), findsOneWidget);
    });

    testWidgets('the featured offer is promoted AND still listed', (
      tester,
    ) async {
      await tester.pumpWidget(wrap(MembershipTier.supercharged, {}));
      await tester.pumpAndSettle();

      final featured = PartnerDiscount.demo.firstWhere((d) => d.featured);

      // Both: the banner promotes it, the grid still lists it.
      //
      // It used to be taken out of the grid so it could not appear
      // twice. That read as the offer being missing from the directory
      // - somebody scanning the list for a partner they know did not
      // find them - and with one offer on, All was a banner over an
      // empty page.
      expect(find.text(featured.businessName), findsNWidgets(2));
    });

    testWidgets('Saved shows only what is bookmarked', (tester) async {
      await tester.pumpWidget(wrap(MembershipTier.supercharged, {'tyres'}));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Saved'));
      await tester.pumpAndSettle();

      expect(find.text('Tyre partner'), findsOneWidget);
      expect(find.text('Detailing partner'), findsNothing);
      // And the featured banner goes with the All filter.
      expect(find.text('FEATURED'), findsNothing);
    });
  });
}

/// Narrow screens, where a headline figure in a Row runs out of room.
///
/// The featured banner's offer ("15% OFF") is unconstrained text beside
/// a description and a chevron. At 30pt it fitted everywhere; raised to
/// 38 to match the design it overflowed the card on a small phone, and
/// an overflow draws yellow stripes across the thing being sold.
void _narrowScreens() {
  group('on a small phone', () {
    // An iPhone SE is 320pt wide, which is the narrowest this app has
    // to survive.
    for (final width in [320.0, 360.0, 390.0]) {
      testWidgets('the discounts tab fits at ${width.toInt()}pt', (
        tester,
      ) async {
        tester.view.physicalSize = Size(width * 3, 800 * 3);
        tester.view.devicePixelRatio = 3;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: PlusDiscountsTab(
                tier: MembershipTier.supercharged,
                saved: const {},
                onToggleSaved: (_) {},
                client: memberOffersClient(
                  forTier: MembershipTier.supercharged,
                ),
              ),
            ),
          ),
        );

        // Settle, not pump: the cards are not laid out until the fetch
        // lands, and a skeleton cannot overflow.
        await tester.pumpAndSettle();

        expect(
          tester.takeException(),
          isNull,
          reason: 'something overflowed at ${width.toInt()}pt',
        );
      });

      testWidgets('the perks tab fits at ${width.toInt()}pt', (tester) async {
        tester.view.physicalSize = Size(width * 3, 800 * 3);
        tester.view.devicePixelRatio = 3;
        addTearDown(tester.view.reset);

        // The perks tab reads its copy from the server now, so it
        // needs the provider that holds it. There is no network in a
        // test, so the fetch fails and the tab falls back to the
        // bundled copy - which is what this sweep is here to measure.
        // The assertion below keeps it that way: if the skeleton were
        // on screen instead, this would be measuring the skeleton and
        // quietly testing nothing.
        await tester.pumpWidget(
          ChangeNotifierProvider(
            create: (_) => MembershipConfigProvider(),
            child: const MaterialApp(
              home: Scaffold(
                body: PlusPerksTab(tier: MembershipTier.supercharged),
              ),
            ),
          ),
        );

        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.text('Ad-free app experience'), findsOneWidget);
      });

      testWidgets('the events tab fits at ${width.toInt()}pt', (tester) async {
        tester.view.physicalSize = Size(width * 3, 800 * 3);
        tester.view.devicePixelRatio = 3;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: PlusEventsTab(tier: MembershipTier.supercharged),
            ),
          ),
        );

        await tester.pump();
        expect(tester.takeException(), isNull);
      });
    }
  });
}
