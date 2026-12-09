import 'package:drivelife/screens/garage/mods/add_mods_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The Add upgrade form.
///
/// ── WHAT THIS GUARDS ────────────────────────────────────────────────
///
/// The ten area chips are a Wrap, which cannot overflow sideways - but
/// an individual chip can, and the rest of the form is fixed rows that
/// can. Run at the widths and text sizes phones come in, with the same
/// caveat as the other layout tests: flutter test has no real fonts
/// and measures a glyph as a square em, so it is stricter than a
/// phone.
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

  testWidgets('offers every area, and the points for a photo', (tester) async {
    await draw(tester);

    expect(find.text('Engine'), findsOneWidget);
    expect(find.text('Performance / ECU'), findsOneWidget);
    expect(find.text('Audio & tech'), findsOneWidget);
    expect(find.text('Other'), findsOneWidget);

    expect(find.text('+50 pts for your first photo'), findsOneWidget);
  });

  testWidgets('opening on an area preselects it', (tester) async {
    await draw(tester, initialArea: 'Brakes');

    final chip = tester.widget<AnimatedContainer>(
      find
          .ancestor(
            of: find.text('Brakes'),
            matching: find.byType(AnimatedContainer),
          )
          .first,
    );

    expect((chip.decoration as BoxDecoration).color, const Color(0xFF101010));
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

    // The eleventh chip. Without it, saving this upgrade after fixing
    // a typo would file it as something its owner never chose.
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
