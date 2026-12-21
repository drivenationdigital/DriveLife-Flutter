import 'package:drivelife/screens/garage/mods/add_mods_screen.dart';
import 'package:drivelife/screens/garage/mods/upgrade_areas.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The Add upgrade form.
///
/// ── WHAT THIS GUARDS ────────────────────────────────────────────────
///
/// The form is fixed rows that can overflow sideways. Run at the widths
/// and text sizes phones come in, with the same caveat as the other
/// layout tests: flutter test has no real fonts and measures a glyph as
/// a square em, so it is stricter than a phone.
///
/// The area picker is a dropdown rather than the chips it once was,
/// and the icons survived that change - with seventeen areas they are
/// the only thing that makes a long menu scannable. They are what makes
/// "Tuning & ECU" and "Audio & tech" tellable apart at a glance.
/// Both the open menu and the closed field are checked here, because
/// the closed field is built by a different callback and getting that
/// wrong shows the right area with no icon, or overflows.
///
/// Also here: the one piece of behaviour on this screen that is not
/// obvious from reading it. An upgrade filed under a word this app no
/// longer offers keeps that word while it is being edited, so that
/// fixing a typo in a Restoration's title does not refile it.
void main() {
  Future<void> draw(
    WidgetTester tester, {
    Size size = const Size(390, 844),
    double textScale = 1.0,
    Map<String, dynamic>? editing,
    String? initialArea,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;

    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: AddModificationScreen(
            garageId: '1',
            mod: editing,
            initialArea: initialArea,
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();
  }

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

  for (final scale in const [1.3, 1.6]) {
    testWidgets('fits at text scale $scale', (tester) async {
      await draw(tester, size: const Size(360, 640), textScale: scale);

      expect(tester.takeException(), isNull);
    });
  }

  final areaField = find.byType(DropdownButtonFormField<String>);

  Future<void> openAreas(WidgetTester tester) async {
    await tester.tap(areaField);
    await tester.pumpAndSettle();
  }

  testWidgets('offers every area, and the points for a photo', (tester) async {
    await draw(tester);

    expect(find.text('+50 pts for your first photo'), findsOneWidget);

    await openAreas(tester);

    // findsWidgets and not findsOneWidget: the closed field keeps a
    // row per area in an IndexedStack and shows one of them, so each
    // label is in the tree twice once the menu is open.
    for (final label in const [
      'Engine',
      'Tuning & ECU',
      'Intake & cooling',
      'Exhaust',
      'Drivetrain & transmission',
    ]) {
      expect(find.text(label), findsWidgets, reason: label);
    }

    // Seventeen areas do not fit on a phone, so the menu scrolls - and
    // an area nobody can reach is an area that is not offered. Walked
    // to the end rather than asserted blind.
    //
    // Matched inside the menu's own scrollable: a ListView only builds
    // what is near the viewport, so "is it a descendant of this" is
    // also the answer to "has it been scrolled to". The copy of every
    // label that lives in the closed field's IndexedStack would
    // otherwise satisfy the finder without the menu moving at all.
    final menu = find.byType(Scrollable).last;

    for (final label in const [
      'Safety & track',
      'Security',
      'Off-road & utility',
      'Other',
    ]) {
      final row = find.descendant(of: menu, matching: find.text(label));

      await tester.scrollUntilVisible(row, 120, scrollable: menu);

      expect(row, findsWidgets, reason: label);
    }

    // The icons are the reason the chips were worth keeping.
    expect(find.byIcon(Icons.tire_repair), findsWidgets);
    expect(find.byIcon(Icons.bolt), findsWidgets);
  });

  testWidgets('nothing is chosen for a new upgrade', (tester) async {
    await draw(tester);

    // The hint is only drawn while the field is empty, so this is the
    // one assertion that cannot pass with something preselected.
    expect(find.text('Pick an area'), findsOneWidget);
  });

  testWidgets('opening on an area preselects it, icon and all', (tester) async {
    await draw(tester, initialArea: 'Brakes');

    expect(find.text('Pick an area'), findsNothing);

    // Which of the rows the closed field is showing. The index is the
    // only place the choice is visible without opening the menu, and
    // it has to follow the list rather than a number typed in here.
    final stack = tester.widget<IndexedStack>(
      find.descendant(of: areaField, matching: find.byType(IndexedStack)),
    );

    expect(
      stack.index,
      UpgradeAreas.all.indexWhere((a) => a.label == 'Brakes'),
    );

    expect(
      find.descendant(of: areaField, matching: find.text('Brakes')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: areaField,
        matching: find.byIcon(Icons.album_outlined),
      ),
      findsOneWidget,
    );
  });

  testWidgets('picking an area off the menu sticks', (tester) async {
    await draw(tester);
    await openAreas(tester);

    await tester.tap(find.text('Suspension').last);
    await tester.pumpAndSettle();

    expect(find.text('Pick an area'), findsNothing);

    final stack = tester.widget<IndexedStack>(
      find.descendant(of: areaField, matching: find.byType(IndexedStack)),
    );

    expect(
      stack.index,
      UpgradeAreas.all.indexWhere((a) => a.label == 'Suspension'),
    );
  });

  testWidgets('editing an old category keeps it on the list', (tester) async {
    await draw(
      tester,
      editing: const {
        'id': 1,
        'mod_type': 'Restoration',
        'title': 'Shell respray',
        'description': '',
        'product_link': '',
        'image': '',
      },
    );

    // The eleventh row on the dropdown. Without it, saving this
    // upgrade after fixing a typo would file it as something its owner
    // never chose.
    expect(find.text('Restoration'), findsOneWidget);
    expect(find.text('Edit upgrade'), findsOneWidget);

    // The page's own scroll view, named explicitly: every TextField on
    // this screen contains a Scrollable of its own, and the default
    // finder picks one of those.
    await tester.scrollUntilVisible(
      find.text('Delete upgrade'),
      250,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('Delete upgrade'), findsOneWidget);
  });

  testWidgets('a new upgrade is not offered a retired category', (
    tester,
  ) async {
    await draw(tester);

    expect(find.text('Restoration'), findsNothing);
    expect(find.text('Sponsored Upgrade'), findsNothing);
  });
}
