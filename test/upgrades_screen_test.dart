import 'package:drivelife/screens/garage/mods/upgrade_areas.dart';
import 'package:drivelife/screens/garage/mods/upgrades_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The build sheet.
///
/// ── WHAT THIS GUARDS ────────────────────────────────────────────────
///
/// Two separate things.
///
/// The layout, at the widths and text sizes phones come in - the same
/// class of mistake that put a four point overflow in the reminders
/// tiles. flutter test has no real fonts and measures every glyph as a
/// square em, so these are stricter than a phone; the slack that buys
/// is roughly what a translation or a large accessibility size eats.
///
/// And the arithmetic. Every figure on the build sheet is derived -
/// the count, the claimed gain, which areas are still stock - and each
/// one has a way of being quietly wrong: counting Other as an area,
/// reading a missing bhp claim as a claim of zero, filing an upgrade
/// logged under an older version's wording into the wrong place.
void main() {
  Map<String, dynamic> mod(
    String type,
    String title, {
    Object? bhp,
    String? fitted,
    String? image,
    int factory = 0,
  }) {
    return {
      'id': title.hashCode,
      'mod_type': type,
      'title': title,
      'description': '',
      'product_link': '',
      'image': image ?? '',
      'bhp_gain': bhp,
      'fitted_at': fitted,
      'is_factory': factory,
      'created_at': '2025-02-01 10:00:00',
    };
  }

  final mods = <dynamic>[
    mod('Engine', 'X-Force Long Tube Headers', bhp: 12, fitted: '2025-02-10'),
    mod('Performance / ECU', 'Stage 1 Remap', bhp: 15, fitted: '2025-02-20'),
    mod('Suspension', 'Steeda Dual Rated Springs', fitted: '2024-06-04'),
    mod('Exhaust', 'Steeda H-Pipe', fitted: '2024-03-01'),
    mod('Exterior', 'OEM Handling Pack', factory: 1),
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
          child: UpgradesScreen(
            garageId: '1',
            mods: with_ ?? mods,
            onModsChanged: () async {},
            isOwner: isOwner,
            vehicleName: 'Ford Mustang Mach 1',
            vehicleBhp: '480',
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();
  }

  /// The areas offered as still stock, in the order they are offered.
  ///
  /// This is what is left of the figures the black header used to show:
  /// the counter and the segment bar are gone, so the only place the
  /// app still says which areas are untouched is these tiles.
  Future<List<String>> stockOffered(WidgetTester tester) async {
    await tester.scrollUntilVisible(find.text('STILL STOCK'), 300);

    return UpgradeAreas.counted
        .map((a) => a.shortLabel)
        .where((label) => find.text(label).evaluate().isNotEmpty)
        .toList();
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

  testWidgets('the still-stock tiles use the short names', (tester) async {
    await draw(tester, size: const Size(390, 844));

    await tester.scrollUntilVisible(find.text('STILL STOCK'), 300);

    // Two tiles to a row leaves about 90 points for the words, and a
    // label that does not fit is CUT rather than throwing - so this
    // would otherwise go wrong in silence.
    //
    // Measuring the fit here would not catch it either: flutter test
    // has no real fonts and gives every glyph a square em, so even
    // "Wheels & tyres" is reported as overflowing at a width where a
    // phone has room to spare. What is checkable is that the tiles ask
    // for the short name at all - the bound on how long those can get
    // is asserted in the area mapping group below.
    expect(find.text('Drivetrain'), findsOneWidget);
    expect(find.text('Drivetrain & transmission'), findsNothing);

    expect(find.text('Paint & wrap'), findsOneWidget);
    expect(find.text('Off-road'), findsOneWidget);

    // And an area whose own name is short enough keeps it, so there is
    // no second vocabulary on screen.
    expect(find.text('Brakes'), findsWidgets);
  });

  for (final scale in const [1.3, 1.6]) {
    testWidgets('fits at text scale $scale', (tester) async {
      await draw(tester, size: const Size(360, 640), textScale: scale);

      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('an empty build sheet is a sentence, not a blank', (
    tester,
  ) async {
    await draw(tester, with_: const []);

    expect(tester.takeException(), isNull);
    expect(find.text('NOTHING LOGGED YET'), findsOneWidget);

    // And no share button, because there is nothing to share.
    expect(find.text('Share build sheet'), findsNothing);
  });

  // ── The figures ───────────────────────────────────────────────────

  testWidgets('counts the upgrades and the areas they touch', (tester) async {
    await draw(tester);

    expect(find.text('5'), findsOneWidget); // upgrades fitted
    expect(find.text('480'), findsOneWidget); // power

    // Five of the sixteen areas are touched, said as the eleven that
    // are not. Nothing on this screen gives a score out of the areas -
    // not the header counter this used to assert, which is gone, and
    // not a bar - because the areas are this app's own division of a
    // car and a score out of them read as a mark being given.
    final stock = await stockOffered(tester);

    expect(stock, hasLength(11));
    expect(stock, isNot(contains('Engine')));
    expect(stock, contains('Brakes'));
  });

  testWidgets('no score out of the areas anywhere on screen', (tester) async {
    await draw(tester);

    expect(find.textContaining(RegExp(r'of \d+ areas')), findsNothing);
    expect(find.textContaining('areas modified'), findsNothing);
  });

  testWidgets('an area heading is not followed by a count', (tester) async {
    await draw(
      tester,
      with_: <dynamic>[
        mod('Engine', 'Induction kit'),
        mod('Engine', 'Cam cover'),
        mod('Brakes', 'Discs'),
      ],
    );

    // The number that used to sit on the right of each heading was
    // counting the cards directly underneath it.
    expect(find.text('ENGINE'), findsOneWidget);
    expect(find.text('2'), findsNothing);
    expect(find.text('1'), findsNothing);
  });

  testWidgets('adds up only the upgrades that claim something', (tester) async {
    await draw(tester);

    // 12 and 15. The springs, the H-pipe and the handling pack make no
    // claim, and a missing claim must not be read as a claim of zero.
    expect(find.text('+27'), findsOneWidget);
  });

  testWidgets('no claims at all shows a dash, not a zero', (tester) async {
    await draw(tester, with_: <dynamic>[mod('Engine', 'Induction kit')]);

    // "+0 bhp" would be this screen asserting the upgrade did nothing,
    // which nobody told it.
    expect(find.text('-'), findsOneWidget);
  });

  testWidgets('Other is not one of the counted areas', (tester) async {
    await draw(
      tester,
      with_: <dynamic>[mod('Engine', 'Induction kit'), mod('Other', 'Tow bar')],
    );

    // Two upgrades, one area. Letting Other count would take a real
    // area off the still-stock list for an upgrade that is not one.
    expect(await stockOffered(tester), hasLength(15));
  });

  testWidgets('a factory option is said to be one, not given a gain', (
    tester,
  ) async {
    await draw(tester);

    await tester.scrollUntilVisible(find.text('Factory option'), 250);

    expect(find.text('Factory option'), findsOneWidget);
  });

  testWidgets('an upgrade with no photo is offered the points', (tester) async {
    await draw(tester);

    await tester.scrollUntilVisible(find.text('Steeda H-Pipe'), 250);

    expect(find.text('Add a photo · +50 pts'), findsWidgets);
  });

  testWidgets('somebody else is not offered the owner controls', (
    tester,
  ) async {
    await draw(tester, isOwner: false);

    expect(find.text('Add upgrade'), findsNothing);
    expect(find.text('STILL STOCK'), findsNothing);
    expect(find.text('Add a photo · +50 pts'), findsNothing);
  });

  // ── Older data ────────────────────────────────────────────────────

  testWidgets('wording from older versions still lands in the right area', (
    tester,
  ) async {
    await draw(
      tester,
      with_: <dynamic>[
        mod('Wheels & Tyres', 'Michelin PS4S'),
        mod('Electronics', 'Head unit'),
      ],
    );

    // Two areas, both of which this app has since renamed rather than
    // dropped - so they count, and both come off the stock list.
    final stock = await stockOffered(tester);

    expect(stock, hasLength(14));
    expect(stock, isNot(contains('Wheels & tyres')));
    expect(stock, isNot(contains('Audio & tech')));
  });

  testWidgets('a word we no longer offer keeps its own heading', (
    tester,
  ) async {
    await draw(
      tester,
      with_: <dynamic>[
        mod('Engine', 'Induction kit'),
        mod('Restoration', 'Shell respray'),
      ],
    );

    // Filed under its own name, not folded into Other - and not
    // counted among the areas, because it is not one of them.
    expect(find.text('RESTORATION'), findsOneWidget);
    expect(await stockOffered(tester), hasLength(15));
  });

  group('area mapping', () {
    test('renames only where the new name means the same thing', () {
      expect(UpgradeAreas.canonical('Wheels & Tyres'), 'Wheels & tyres');
      expect(UpgradeAreas.canonical('Electronics'), 'Audio & tech');

      // The two the longer list renamed. Both are the same area under
      // a better word, which is the only thing that earns a rename.
      expect(UpgradeAreas.canonical('Performance / ECU'), 'Tuning & ECU');
      expect(UpgradeAreas.canonical('Exterior'), 'Bodywork & aero');

      expect(UpgradeAreas.canonical('Restoration'), 'Restoration');
      expect(UpgradeAreas.canonical('Maintenance'), 'Maintenance');

      // Paint and wrap are split out of the old Exterior rather than
      // folded into it, so nothing moves an owner's wrap for them.
      expect(
        UpgradeAreas.canonical('Paint, wrap & protection'),
        'Paint, wrap & protection',
      );
    });

    test('the list is the sixteen plus Other', () {
      expect(UpgradeAreas.counted.length, 16);
      expect(UpgradeAreas.all.length, 17);
      expect(UpgradeAreas.all.last.label, 'Other');

      // Every label distinct, and every one of them findable by the
      // word it is stored as - a duplicate would make one of them
      // unreachable through find().
      final labels = UpgradeAreas.all.map((a) => a.label).toSet();

      expect(labels.length, UpgradeAreas.all.length);

      for (final area in UpgradeAreas.all) {
        expect(UpgradeAreas.find(area.label)?.label, area.label);
      }
    });

    test('a short name never loses the end of a word', () {
      // The Still stock tiles are two to a row and cut what will not
      // fit. A short name that is itself cut is no better than the
      // long one, so the rule is that it has to be a whole phrase.
      for (final area in UpgradeAreas.all) {
        expect(
          area.shortLabel.length,
          lessThanOrEqualTo(16),
          reason: area.label,
        );
        expect(area.shortLabel.trim(), area.shortLabel, reason: area.label);
        expect(area.shortLabel.endsWith('.'), isFalse, reason: area.label);
        expect(area.shortLabel, isNotEmpty, reason: area.label);
      }

      // And where the full name already fits, there is no second word
      // for it to drift from.
      expect(UpgradeAreas.other.shortLabel, 'Other');
      expect(
        UpgradeAreas.counted.first.shortLabel,
        UpgradeAreas.counted.first.label,
      );
    });

    test('every area has an icon of its own', () {
      // They are the whole reason a seventeen-row dropdown is
      // readable: two rows with the same glyph is two rows nobody can
      // tell apart at a glance.
      final icons = UpgradeAreas.all.map((a) => a.icon).toSet();

      expect(icons.length, UpgradeAreas.all.length);
    });

    test('counts the areas and not Other', () {
      expect(UpgradeAreas.isCounted('Engine'), isTrue);
      expect(UpgradeAreas.isCounted('Electronics'), isTrue);
      expect(UpgradeAreas.isCounted('Exterior'), isTrue);
      expect(UpgradeAreas.isCounted('Security'), isTrue);
      expect(UpgradeAreas.isCounted('Other'), isFalse);
      expect(UpgradeAreas.isCounted('Restoration'), isFalse);
    });

    test('an old label stays selectable while its upgrade is open', () {
      // Otherwise opening a Restoration to fix a typo and pressing
      // save would file it as something else.
      final picker = UpgradeAreas.pickerFor('Restoration');

      expect(picker.length, UpgradeAreas.all.length + 1);
      expect(picker.last.label, 'Restoration');

      expect(UpgradeAreas.pickerFor('Engine').length, UpgradeAreas.all.length);
      expect(UpgradeAreas.pickerFor(null).length, UpgradeAreas.all.length);
    });
  });
}
