import 'package:drivelife/widgets/coach_mark.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// That a one-time tip is one-time, and points at the right thing.
///
/// ── THE RISK THIS GUARDS ────────────────────────────────────────────
///
/// Two failures, and both of them ship silently.
///
/// The first is a tip that comes back. Nothing in the app breaks, no
/// test fails, and everybody who has used it for a month gets an arrow
/// over their home screen every launch. It is the most annoying bug a
/// release can contain and the least likely to be noticed in review.
///
/// The second is a tip that points at nothing. A target measured
/// before layout has no size, and a rect of Rect.zero draws a ring in
/// the top-left corner over empty space - with the tip already marked
/// as seen, so it is one showing, wasted, with no way to get it back.
void main() {
  setUp(() {
    // SharedPreferences has no implementation under flutter test. The
    // in-memory map below is what makes "shown once" testable at all:
    // without it every read throws and seen() answers "already seen",
    // which would pass every test here for the wrong reason.
    final store = <String, Object>{};

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/shared_preferences'),
          (call) async => switch (call.method) {
            'getAll' => store,
            'setBool' => () {
              store['flutter.${call.arguments['key']}'] =
                  call.arguments['value'] as bool;

              return true;
            }(),
            'remove' => () {
              store.remove('flutter.${call.arguments['key']}');

              return true;
            }(),
            'clear' => () {
              store.clear();

              return true;
            }(),
            _ => null,
          },
        );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/shared_preferences'),
          null,
        );
  });

  group('shown once', () {
    test('a tip nobody has seen is not seen', () async {
      expect(await DlCoachMarks.seen('never_shown'), isFalse);
    });

    test('and is seen once it has been marked', () async {
      await DlCoachMarks.markSeen('watch_tab_v1');

      expect(await DlCoachMarks.seen('watch_tab_v1'), isTrue);
    });

    test('each tip is its own', () async {
      // A later release adds a tip; it must not be hidden by one
      // somebody read months ago, and must not reset that one either.
      await DlCoachMarks.markSeen('watch_tab_v1');

      expect(await DlCoachMarks.seen('ask_search_v1'), isFalse);
      expect(await DlCoachMarks.seen('watch_tab_v1'), isTrue);
    });

    test('reset brings one back', () async {
      await DlCoachMarks.markSeen('watch_tab_v1');
      await DlCoachMarks.reset(['watch_tab_v1']);

      expect(await DlCoachMarks.seen('watch_tab_v1'), isFalse);
    });
  });

  group('finding the target', () {
    testWidgets('measures a laid-out widget', (tester) async {
      final key = GlobalKey();

      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(key: key, width: 44, height: 44),
          ),
        ),
      );

      final rect = DlCoachMarks.rectOf(key);

      expect(rect, isNotNull);
      expect(rect!.width, 44);
      expect(rect.height, 44);
    });

    testWidgets('a key that is not in the tree is null, not zero', (
      tester,
    ) async {
      // Null rather than Rect.zero. A zero rect is a real rect to the
      // painter: it would draw a ring in the corner pointing at
      // nothing, which is how a renamed key ships unnoticed.
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));

      expect(DlCoachMarks.rectOf(GlobalKey()), isNull);
    });

    testWidgets('and so is a widget with no size', (tester) async {
      final key = GlobalKey();

      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(key: key, width: 0, height: 0),
          ),
        ),
      );

      expect(DlCoachMarks.rectOf(key), isNull);
    });
  });

  group('the overlay', () {
    Widget harness(Rect target) => MaterialApp(
      home: DlCoachMarkOverlay(
        tip: DlCoachTip(
          id: 'test',
          target: GlobalKey(),
          title: 'Watch',
          body: 'Find and watch your favourite creators here.',
        ),
        target: target,
      ),
    );

    testWidgets('says what it is pointing at', (tester) async {
      await tester.pumpWidget(harness(const Rect.fromLTWH(20, 700, 60, 60)));

      expect(find.text('Watch'), findsOneWidget);
      expect(
        find.text('Find and watch your favourite creators here.'),
        findsOneWidget,
      );
      expect(find.text('NEW'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a target low on screen gets the card above it', (
      tester,
    ) async {
      // The one thing that must never happen is the card covering what
      // it points at - which is exactly what a fixed position does to
      // a bottom nav bar.
      await tester.pumpWidget(harness(const Rect.fromLTWH(20, 720, 60, 60)));

      final card = tester.getRect(find.text('Watch'));

      expect(card.bottom, lessThan(720));
      expect(find.byIcon(Icons.arrow_drop_down_rounded), findsOneWidget);
    });

    testWidgets('and a target high on screen gets it below', (tester) async {
      await tester.pumpWidget(harness(const Rect.fromLTWH(20, 80, 60, 60)));

      final card = tester.getRect(find.text('Watch'));

      expect(card.top, greaterThan(140));
      expect(find.byIcon(Icons.arrow_drop_up_rounded), findsOneWidget);
    });

    testWidgets('an arrow for a target at the far left stays on the card', (
      tester,
    ) async {
      // A nav item at the very edge would otherwise put the arrow off
      // the end of the card it is attached to.
      await tester.pumpWidget(harness(const Rect.fromLTWH(0, 720, 40, 40)));

      final arrow = tester.getRect(
        find.byIcon(Icons.arrow_drop_down_rounded),
      );
      final width =
          tester.view.physicalSize.width / tester.view.devicePixelRatio;

      // The card spans 20 to width - 20, and the arrow is attached to
      // it. Outside that span it is an arrow floating in the scrim
      // pointing at a card edge.
      expect(arrow.left, greaterThanOrEqualTo(20.0));
      expect(arrow.right, lessThanOrEqualTo(width - 20));
      expect(tester.takeException(), isNull);
    });

    testWidgets('and one at the far right does too', (tester) async {
      final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;

      await tester.pumpWidget(
        harness(Rect.fromLTWH(width - 40, 720, 40, 40)),
      );

      final arrow = tester.getRect(
        find.byIcon(Icons.arrow_drop_down_rounded),
      );

      expect(arrow.left, greaterThanOrEqualTo(20.0));
      expect(arrow.right, lessThanOrEqualTo(width - 20));
      expect(tester.takeException(), isNull);
    });

    testWidgets('tapping anywhere closes it', (tester) async {
      // A tip with one dismiss target in the corner is a tip people
      // tap around and then report as stuck.
      var popped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => DlCoachMarkOverlay(
                    tip: DlCoachTip(
                      id: 'test',
                      target: GlobalKey(),
                      title: 'Watch',
                      body: 'Creators live here.',
                    ),
                    target: const Rect.fromLTWH(20, 700, 60, 60),
                  ),
                ),
              ).then((_) => popped = true),
              child: const Text('open'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('Watch'), findsOneWidget);

      // The middle of the screen, which is neither the card nor the
      // target - just scrim.
      await tester.tapAt(const Offset(200, 400));
      await tester.pumpAndSettle();

      expect(popped, isTrue);
      expect(find.text('Watch'), findsNothing);
    });

    testWidgets('it draws on a small phone without overflowing', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320 * 3, 568 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(harness(const Rect.fromLTWH(20, 500, 60, 60)));

      expect(tester.takeException(), isNull);
    });
  });
}
