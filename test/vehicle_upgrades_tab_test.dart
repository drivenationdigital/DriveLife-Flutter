import 'package:drivelife/screens/garage/mods/upgrade_areas.dart';
import 'package:drivelife/widgets/garage/vehicle_upgrades_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The Upgrades tab on a vehicle page.
///
/// ── WHAT THIS GUARDS ────────────────────────────────────────────────
///
/// It is one row per upgrade, read by somebody scrolling a stranger's
/// page, so the two things that can go wrong are the row saying the
/// wrong thing and the row not fitting. Both are checked at the widths
/// and text sizes phones come in - with the usual caveat that flutter
/// test has no real fonts and measures every glyph as a square em, so
/// these are stricter than a phone.
///
/// The headline is a count of upgrades AND of areas, and the areas
/// number is the one that can quietly go wrong: it has to count the
/// areas after old labels are mapped to current ones, or a car with
/// Exterior and Bodywork & aero on it reads as two areas when it is
/// one.
void main() {
  Map<String, dynamic> mod(
    String type,
    String title, {
    String description = '',
    String? fitted,
    int? bhp,
    int factory = 0,
    String link = '',
  }) {
    return {
      'id': title.hashCode,
      'mod_type': type,
      'title': title,
      'description': description,
      'product_link': link,
      'image': '',
      'bhp_gain': bhp,
      'fitted_at': fitted,
      'is_factory': factory,
      'created_at': '2025-02-01 10:00:00',
    };
  }

  final mods = <dynamic>[
    mod('Engine', 'X-Force Long Tube Headers', bhp: 12, fitted: '2025-02-10'),
    mod(
      'Tuning & ECU',
      'Stage 1 Remap',
      description: 'By Motorsport and Performance',
      bhp: 15,
      fitted: '2025-02-20',
    ),
    mod('Suspension', 'Steeda Dual Rated Springs', fitted: '2024-06-04'),
    mod('Exhaust', 'Steeda H-Pipe', link: 'https://example.test/h-pipe'),
    mod('Bodywork & aero', 'OEM Handling Pack', factory: 1),
  ];

  Future<void> draw(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double textScale = 1.0,
    List<dynamic>? with_,
    bool isOwner = true,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;

    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: Scaffold(
            body: VehicleUpgradesTab(
              garageId: '1',
              mods: with_ ?? mods,
              isOwner: isOwner,
              onModsChanged: () {},
              vehicleName: 'Ford Mustang Mach 1',
              ownerHandle: 'drivelife',
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();
  }

  // ── Layout ────────────────────────────────────────────────────────

  for (final size in const [
    Size(320, 568),
    Size(360, 640),
    Size(390, 844),
    Size(430, 932),
  ]) {
    testWidgets('fits at ${size.width.toInt()}pt', (tester) async {
      await draw(tester, size: size);

      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('fits at text scale 1.6', (tester) async {
    await draw(tester, size: const Size(320, 568), textScale: 1.6);

    expect(tester.takeException(), isNull);
  });

  // ── The headline ──────────────────────────────────────────────────

  testWidgets('counts the upgrades and the areas', (tester) async {
    await draw(tester);

    expect(find.textContaining('5 upgrades'), findsOneWidget);
    expect(find.textContaining('across 5 areas'), findsOneWidget);
  });

  testWidgets('one of each reads as one, not "1 upgrades"', (tester) async {
    await draw(tester, with_: <dynamic>[mod('Engine', 'Induction kit')]);

    expect(find.textContaining('1 upgrade'), findsOneWidget);
    expect(find.textContaining('across 1 area'), findsOneWidget);
    expect(find.textContaining('1 upgrades'), findsNothing);
    expect(find.textContaining('1 areas'), findsNothing);
  });

  testWidgets('two upgrades in one area is one area', (tester) async {
    await draw(
      tester,
      with_: <dynamic>[mod('Exhaust', 'H-Pipe'), mod('Exhaust', 'Cat-back')],
    );

    expect(find.textContaining('2 upgrades'), findsOneWidget);
    expect(find.textContaining('across 1 area'), findsOneWidget);
  });

  testWidgets('an old label and its new name are the same area', (
    tester,
  ) async {
    await draw(
      tester,
      with_: <dynamic>[
        // Two words for one place. Counting the stored strings rather
        // than the canonical areas would make this car read as two.
        mod('Exterior', 'Splitter'),
        mod('Bodywork & aero', 'Rear wing'),
      ],
    );

    expect(find.textContaining('across 1 area'), findsOneWidget);
  });

  // ── The rows ──────────────────────────────────────────────────────

  testWidgets('a row is a title over its area', (tester) async {
    await draw(tester);

    expect(find.text('X-Force Long Tube Headers'), findsOneWidget);
    expect(find.text('Engine'), findsOneWidget);
  });

  testWidgets('what the owner wrote comes after the area', (tester) async {
    await draw(tester);

    expect(
      find.text('Tuning & ECU · By Motorsport and Performance'),
      findsOneWidget,
    );
  });

  testWidgets('an upgrade with no title is named by its area', (tester) async {
    await draw(tester, with_: <dynamic>[mod('Brakes', '')]);

    // Rather than a blank row with a chevron on it.
    expect(find.text('Brakes'), findsWidgets);
  });

  testWidgets('an area with no word for it falls back to Other', (
    tester,
  ) async {
    await draw(tester, with_: <dynamic>[mod('', 'Mystery part')]);

    expect(find.text('Mystery part'), findsOneWidget);
    expect(find.text('Other'), findsOneWidget);
    expect(find.byIcon(UpgradeAreas.other.icon), findsOneWidget);
  });

  testWidgets('each row carries its own area icon', (tester) async {
    await draw(tester);

    expect(find.byIcon(Icons.settings_outlined), findsOneWidget); // Engine
    expect(find.byIcon(Icons.bolt), findsOneWidget); // Tuning & ECU
    expect(find.byIcon(Icons.waves), findsOneWidget); // Suspension
    expect(find.byIcon(Icons.air), findsOneWidget); // Exhaust
  });

  testWidgets('upgrades in one area sit together', (tester) async {
    await draw(
      tester,
      with_: <dynamic>[
        mod('Exhaust', 'H-Pipe'),
        mod('Engine', 'Induction kit'),
        mod('Exhaust', 'Cat-back'),
      ],
    );

    // Engine is offered before Exhaust, and the two exhaust parts stay
    // next to each other rather than being split by it.
    double top(String title) => tester.getTopLeft(find.text(title)).dy;

    expect(top('Induction kit'), lessThan(top('H-Pipe')));
    expect(top('H-Pipe'), lessThan(top('Cat-back')));
  });

  testWidgets('a retired label keeps its own name on the row', (tester) async {
    await draw(
      tester,
      with_: <dynamic>[
        mod('Engine', 'Induction kit'),
        mod('Restoration', 'Shell respray'),
      ],
    );

    // Not folded into Other, which would tell somebody their
    // restoration was filed as miscellaneous.
    expect(find.text('Restoration'), findsOneWidget);
  });

  // ── The sheet ─────────────────────────────────────────────────────

  testWidgets('tapping a row opens the upgrade\'s page', (tester) async {
    await draw(tester);

    await tester.tap(find.text('Stage 1 Remap'));
    await tester.pumpAndSettle();

    // A page, not a sheet: the list has gone and the title is the
    // heading, which DlHeading renders uppercase.
    expect(find.text('STAGE 1 REMAP'), findsOneWidget);
    expect(find.text('Stage 1 Remap'), findsNothing);

    expect(find.text('TUNING & ECU'), findsOneWidget);
    expect(find.text('+15 bhp'), findsOneWidget);
    expect(find.text('Feb 2025'), findsOneWidget);
  });

  testWidgets('the page says which car it is on', (tester) async {
    // The tab knows the car; a mod row does not. An upgrade read on
    // its own is meaningless without it.
    await draw(tester);

    await tester.tap(find.text('Stage 1 Remap'));
    await tester.pumpAndSettle();

    expect(find.text('Fitted to'), findsOneWidget);
    expect(find.text('Ford Mustang Mach 1 · @drivelife'), findsOneWidget);
  });

  testWidgets('a factory option is said to be one, not given a gain', (
    tester,
  ) async {
    await draw(tester);

    await tester.tap(find.text('OEM Handling Pack'));
    await tester.pumpAndSettle();

    expect(find.text('Factory option'), findsOneWidget);
  });

  testWidgets('the owner is offered the edit', (tester) async {
    await draw(tester);

    await tester.tap(find.text('Steeda H-Pipe'));
    await tester.pumpAndSettle();

    expect(find.text('Edit this upgrade'), findsOneWidget);

    // The product link is for everybody; the edit is not.
    expect(find.text('Open the product page'), findsOneWidget);
  });

  testWidgets('somebody else is not', (tester) async {
    // Its own test rather than a second half of the one above:
    // pumping a new tree reuses the Navigator, so the first page
    // would still be on the stack.
    await draw(tester, isOwner: false);

    await tester.tap(find.text('Steeda H-Pipe'));
    await tester.pumpAndSettle();

    expect(find.text('Edit this upgrade'), findsNothing);
    expect(find.text('Open the product page'), findsOneWidget);
  });

  testWidgets('back returns to the list', (tester) async {
    // The owner's path: a pushed page, so coming back is a button. It
    // has to land on the list it was opened from.
    await draw(tester);

    await tester.tap(find.text('Steeda H-Pipe'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();

    // The row, and the headline above it: the list, not the page.
    expect(find.text('Steeda H-Pipe'), findsOneWidget);
    expect(find.textContaining('5 upgrades'), findsOneWidget);
  });

  // ── How it opens ──────────────────────────────────

  testWidgets('a viewer gets a panel over a backdrop', (tester) async {
    // Not a pushed page. Somebody reading a stranger's build should
    // still be able to see whose car it is behind the part.
    await draw(tester, isOwner: false);

    await tester.tap(find.text('Steeda H-Pipe'));
    await tester.pumpAndSettle();

    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.text('Fitted to'), findsOneWidget);
  });

  testWidgets('the owner gets a page, not a panel', (tester) async {
    // Theirs carries Edit, and editing pushes a form on top. A form
    // on a sheet on a tab is a stack nobody can see the bottom of.
    await draw(tester, isOwner: true);

    await tester.tap(find.text('Steeda H-Pipe'));
    await tester.pumpAndSettle();

    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('Fitted to'), findsOneWidget);
  });

  testWidgets('tapping the backdrop closes the panel', (tester) async {
    // The thing a panel gives a viewer that a page does not.
    await draw(tester, isOwner: false);

    await tester.tap(find.text('Steeda H-Pipe'));
    await tester.pumpAndSettle();

    await tester.tapAt(const Offset(195, 5));
    await tester.pumpAndSettle();

    expect(find.byType(BottomSheet), findsNothing);
    expect(find.textContaining('5 upgrades'), findsOneWidget);
  });

  testWidgets('back closes the panel too', (tester) async {
    await draw(tester, isOwner: false);

    await tester.tap(find.text('Steeda H-Pipe'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();

    expect(find.byType(BottomSheet), findsNothing);
    expect(find.textContaining('5 upgrades'), findsOneWidget);
  });

  // ── Nothing there ─────────────────────────────────────────────────

  testWidgets('an empty tab is still scrollable', (tester) async {
    await draw(tester, with_: const <dynamic>[]);

    // A bare Center here is what stopped a page scrolled down from
    // being scrolled back up: a NestedScrollView body with no inner
    // scrollable leaves the outer header with nothing driving it.
    expect(find.byType(Scrollable), findsWidgets);
    expect(find.textContaining('Tap Upgrades'), findsOneWidget);
  });

  testWidgets('somebody else is not told to add one', (tester) async {
    await draw(tester, with_: const <dynamic>[], isOwner: false);

    expect(find.text('No upgrades added yet'), findsOneWidget);
    expect(find.textContaining('Tap Upgrades'), findsNothing);
  });
}
