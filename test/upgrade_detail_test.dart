import 'package:drivelife/screens/garage/mods/upgrade_detail_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// One upgrade, full screen.
///
/// ── WHAT THESE GUARD ────────────────────────────────────────────────
///
/// This page is read by somebody who tapped a part on a stranger's
/// car. It has to say what the part is, which area of the car it
/// touched, which car it is on, and nothing that is not true: a
/// factory option is not a gain somebody made, and an upgrade with no
/// photograph must not offer a visitor a way to add one.
///
/// The usual caveat applies - flutter test has no real fonts and
/// measures every glyph as a square em - so the width checks here are
/// stricter than any phone.
void main() {
  Map<String, dynamic> mod({
    String type = 'Engine',
    String title = 'X-Force Long Tube Headers',
    String description = '',
    String image = '',
    String link = '',
    String? fitted = '2025-02-10',
    int? bhp = 12,
    int factory = 0,
  }) {
    return {
      'id': 9,
      'mod_type': type,
      'title': title,
      'description': description,
      'product_link': link,
      'image': image,
      'bhp_gain': bhp,
      'fitted_at': fitted,
      'is_factory': factory,
      'created_at': '2025-01-04 10:00:00',
    };
  }

  Future<void> draw(
    WidgetTester tester, {
    Map<String, dynamic>? with_,
    bool isOwner = false,
    String vehicleName = 'Ford Mustang Mach 1',
    String ownerHandle = 'drivelife',
    VoidCallback? onOpenVehicle,
    Size size = const Size(390, 844),
    double textScale = 1.0,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;

    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        // copyWith, not a fresh MediaQueryData: the page sizes its
        // photograph from the screen height, and a bare MediaQueryData
        // has a height of zero - which draws the hero, and the back
        // button on it, into nothing at all.
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: UpgradeDetailScreen(
              garageId: '1',
              mod: with_ ?? mod(),
              isOwner: isOwner,
              vehicleName: vehicleName,
              ownerHandle: ownerHandle,
              onOpenVehicle: onOpenVehicle,
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();
  }

  group('what it says', () {
    testWidgets('the area, then the part', (tester) async {
      await draw(tester);

      // Both headings, so both uppercase.
      expect(find.text('ENGINE'), findsOneWidget);
      expect(find.text('X-FORCE LONG TUBE HEADERS'), findsOneWidget);
    });

    testWidgets('an area the app has retired reads as the one that replaced '
        'it', (tester) async {
      // Upgrades filed years ago under Performance are not rewritten in
      // the database, they are mapped on the way out - so the page has
      // to show the current name, not the stored one.
      await draw(tester, with_: mod(type: 'Performance'));

      expect(find.text('TUNING & ECU'), findsOneWidget);
      expect(find.text('PERFORMANCE'), findsNothing);
    });

    testWidgets('an upgrade with no title falls back to its area', (
      tester,
    ) async {
      await draw(tester, with_: mod(title: ''));

      expect(find.text('ENGINE'), findsNWidgets(2));
    });

    testWidgets('the details, under a heading', (tester) async {
      await draw(
        tester,
        with_: mod(description: 'Stainless, fitted with the remap.'),
      );

      expect(find.text('DETAILS'), findsOneWidget);
      expect(find.text('Stainless, fitted with the remap.'), findsOneWidget);
    });

    testWidgets('no details heading with nothing under it', (tester) async {
      await draw(tester);

      expect(find.text('DETAILS'), findsNothing);
    });

    testWidgets('when it went on, and what it gained', (tester) async {
      await draw(tester);

      expect(find.text('Feb 2025'), findsOneWidget);
      expect(find.text('+12 bhp'), findsOneWidget);
    });

    testWidgets('a factory option is said to be one, not given a gain', (
      tester,
    ) async {
      await draw(tester, with_: mod(factory: 1, bhp: 20));

      expect(find.text('Factory option'), findsOneWidget);
      expect(find.text('+20 bhp'), findsNothing);
    });

    testWidgets('no fitted date falls back to when it was recorded', (
      tester,
    ) async {
      await draw(tester, with_: mod(fitted: null));

      expect(find.text('Jan 2025'), findsOneWidget);
    });
  });

  group('the car it is on', () {
    testWidgets('names the car and the owner', (tester) async {
      await draw(tester);

      expect(find.text('Fitted to'), findsOneWidget);
      expect(find.text('Ford Mustang Mach 1 · @drivelife'), findsOneWidget);
    });

    testWidgets('an @ already on the handle is not doubled', (tester) async {
      await draw(tester, ownerHandle: '@drivelife');

      expect(find.text('Ford Mustang Mach 1 · @drivelife'), findsOneWidget);
    });

    testWidgets('no handle is the car on its own', (tester) async {
      await draw(tester, ownerHandle: '');

      expect(find.text('Ford Mustang Mach 1'), findsOneWidget);
    });

    testWidgets('no car at all hides the card', (tester) async {
      // Rather than a card that says "Fitted to" and then nothing.
      await draw(tester, vehicleName: '');

      expect(find.text('Fitted to'), findsNothing);
    });

    testWidgets('the chevron is only there when it goes somewhere', (
      tester,
    ) async {
      await draw(tester);

      expect(find.byIcon(Icons.chevron_right), findsNothing);

      await draw(tester, onOpenVehicle: () {});

      expect(find.byIcon(Icons.chevron_right), findsOneWidget);
    });

    testWidgets('tapping it goes to the car', (tester) async {
      var opened = 0;

      await draw(tester, onOpenVehicle: () => opened++);

      await tester.tap(find.text('Fitted to'));
      await tester.pumpAndSettle();

      expect(opened, 1);
    });
  });

  group('the photograph', () {
    testWidgets('without one, the owner is offered a way to add one', (
      tester,
    ) async {
      await draw(tester, isOwner: true);

      expect(find.text('Add a photo'), findsOneWidget);
    });

    testWidgets('a visitor is not', (tester) async {
      // Nothing on somebody else's car is yours to change.
      await draw(tester);

      expect(find.text('Add a photo'), findsNothing);
    });
  });

  group('what you can do with it', () {
    testWidgets('the product link is for everybody', (tester) async {
      await draw(tester, with_: mod(link: 'https://example.test/headers'));

      expect(find.text('Open the product page'), findsOneWidget);
    });

    testWidgets('no link, no button', (tester) async {
      await draw(tester);

      expect(find.text('Open the product page'), findsNothing);
    });

    testWidgets('only the owner can edit', (tester) async {
      await draw(tester, isOwner: true);

      expect(find.text('Edit this upgrade'), findsOneWidget);

      await draw(tester);

      expect(find.text('Edit this upgrade'), findsNothing);
    });

    testWidgets('back and share are on the photograph', (tester) async {
      await draw(tester);

      expect(find.byTooltip('Back'), findsOneWidget);
      expect(find.byTooltip('Share this upgrade'), findsOneWidget);
    });
  });

  group('it fits', () {
    testWidgets('a long part name on a small phone at big text', (
      tester,
    ) async {
      // The title is the one piece of type here with no ellipsis: it
      // is allowed to run to three lines rather than being cut, and
      // nothing under it may be pushed off a 320pt screen.
      await draw(
        tester,
        with_: mod(
          title: 'Milltek Non-Resonated Cat-Back With Polished Tips',
          description: 'Fitted at the same time as the remap.',
        ),
        size: const Size(320, 568),
        textScale: 1.3,
      );

      expect(tester.takeException(), isNull);
    });

    testWidgets('a long area name in the pill', (tester) async {
      await draw(
        tester,
        with_: mod(type: 'Drivetrain & transmission'),
        size: const Size(320, 568),
      );

      expect(tester.takeException(), isNull);
      expect(find.text('DRIVETRAIN & TRANSMISSION'), findsOneWidget);
    });
  });
}
