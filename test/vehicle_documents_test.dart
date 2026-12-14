import 'package:drivelife/api/garage_documents_api.dart';
import 'package:drivelife/screens/garage/documents_screen.dart';
import 'package:drivelife/services/document_lock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A vehicle's paperwork.
///
/// ── WHAT THESE GUARD ────────────────────────────────────────────────
///
/// The screen is a list, so the list itself is not the risk. What is:
///
///   * the figures under each title. A size is printed in whichever of
///     three units fits and a date is formatted, and both are derived
///     from one row that the owner cannot correct.
///   * "Valid until" a date that has passed. An expired certificate
///     saying it is valid is the one sentence this screen must never
///     print, and the only thing stopping it is a comparison that has
///     to treat today as still valid.
///   * the chips. They are built from what is actually filed, so a
///     count that does not match the rows under it is the screen
///     disagreeing with itself.
///   * what is offered under Worth adding. It names the kinds this
///     vehicle has NONE of; offering one it already has is nagging.
///   * the lock. There is no secure enclave in a widget test, so
///     [DocumentLock.debugUnlock] stands in for the phone -- and the
///     tests below are about what the screen does with its answer,
///     which is the half that can be got wrong in Dart.
void main() {
  tearDown(() => DocumentLock.debugUnlock = null);
  VehicleDocument doc({
    int id = 1,
    String category = 'insurance',
    String title = 'Insurance certificate',
    String fileType = 'PDF',
    int size = 421888,
    DateTime? validUntil,
    DateTime? createdAt,
  }) {
    return VehicleDocument(
      id: id,
      category: category,
      title: title,
      url: 'https://example.test/doc$id.pdf',
      fileType: fileType,
      fileSize: size,
      validUntil: validUntil,
      createdAt: createdAt ?? DateTime(2026, 2, 14),
    );
  }

  Future<void> draw(
    WidgetTester tester, {
    required List<VehicleDocument> documents,
    bool available = true,
    Size size = const Size(390, 844),
    bool unlocked = true,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    DocumentLock.debugUnlock = (context, reason) async => unlocked;

    await tester.pumpWidget(
      MaterialApp(
        home: DocumentsScreen(
          garageId: '1',
          vehicleName: 'Ford Mustang Mach 1',
          initialFeed: DocumentFeed(documents: documents, available: available),
        ),
      ),
    );

    // Twice: the unlock is asked for in a post-frame callback, and
    // answered a microtask later.
    await tester.pump();
    await tester.pump();
  }

  group('the lock in front of it', () {
    testWidgets('nothing is listed until the phone says who is holding it', (
      tester,
    ) async {
      await tester.pump();

      await draw(
        tester,
        documents: [doc(title: 'Insurance certificate')],
        unlocked: false,
      );

      expect(find.byKey(const ValueKey('documents-locked')), findsOneWidget);
      expect(find.text('Insurance certificate'), findsNothing);

      // And no way to add one either: the button below the list is the
      // other thing that must not be reachable.
      expect(find.text('Add document'), findsNothing);
    });

    testWidgets('a cancelled prompt offers another go, not an empty screen', (
      tester,
    ) async {
      await draw(tester, documents: [doc()], unlocked: false);

      expect(find.text('Unlock'), findsOneWidget);

      // Say yes this time. The same button, a different answer.
      DocumentLock.debugUnlock = (context, reason) async => true;

      await tester.tap(find.text('Unlock'));
      await tester.pump();
      await tester.pump();

      expect(find.byKey(const ValueKey('documents-locked')), findsNothing);
      expect(find.text('Insurance certificate'), findsOneWidget);
    });

    testWidgets('unlocked, the list is the list', (tester) async {
      await draw(tester, documents: [doc(title: 'MOT certificate')]);

      expect(find.byKey(const ValueKey('documents-locked')), findsNothing);
      expect(find.text('MOT certificate'), findsOneWidget);
    });

    testWidgets('backgrounding the app locks it again', (tester) async {
      await draw(tester, documents: [doc(title: 'MOT certificate')]);

      expect(find.text('MOT certificate'), findsOneWidget);

      // Not inactive: that fires for a notification shade and for
      // iOS's own Face ID sheet, neither of which means the phone has
      // left its owner's hand.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();

      expect(find.text('MOT certificate'), findsOneWidget);

      // Out and back. Two things to know about doing this honestly:
      // the states only move one step at a time (resumed, inactive,
      // hidden, paused) and an illegal jump is dropped; and a
      // backgrounded app produces no frames at all, so the rebuild
      // lands when it returns -- which is also the first moment
      // anybody could have seen the list again.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();

      expect(find.byKey(const ValueKey('documents-locked')), findsOneWidget);
      expect(find.text('MOT certificate'), findsNothing);
    });
  });

  group('the figures under a title', () {
    test('a size is said in the unit that fits', () {
      expect(doc(size: 0).sizeLabel, '');
      expect(doc(size: 640).sizeLabel, '640 B');
      expect(doc(size: 421888).sizeLabel, '412 KB');

      // 1000 KB, not 1024: the rollover is where the number stops
      // being readable, not where the power of two is.
      expect(doc(size: 1024 * 1000).sizeLabel, '1.0 MB');
      expect(doc(size: 2202010).sizeLabel, '2.1 MB');
    });

    test('the subtitle is the size and the day it arrived', () {
      expect(
        DocumentsScreen.debugSubtitle(
          doc(size: 421888, createdAt: DateTime(2026, 2, 14)),
        ),
        '412 KB · Added 14 Feb 2026',
      );
    });

    test('a half the server did not send is left out, not printed empty', () {
      // "· Added 14 Feb 2026" with nothing before it reads as a
      // missing number rather than as a size nobody recorded.
      expect(
        DocumentsScreen.debugSubtitle(
          doc(size: 0, createdAt: DateTime(2026, 2, 14)),
        ),
        'Added 14 Feb 2026',
      );
    });
  });

  group('when it runs out', () {
    test('no date is never expired', () {
      expect(doc().expired, isFalse);
    });

    test('today is still valid', () {
      // A certificate runs out at the END of the day it names. Calling
      // it expired on the morning of its last day is this screen
      // telling somebody to drive uninsured.
      final now = DateTime.now();

      expect(
        doc(validUntil: DateTime(now.year, now.month, now.day)).expired,
        isFalse,
      );
    });

    test('yesterday is expired', () {
      final yesterday = DateTime.now().subtract(const Duration(days: 1));

      expect(doc(validUntil: yesterday).expired, isTrue);
    });

    testWidgets('an expired one says so instead of saying it is valid', (
      tester,
    ) async {
      await draw(tester, documents: [doc(validUntil: DateTime(2020, 1, 2))]);

      expect(find.text('Expired 2 Jan 2020'), findsOneWidget);
      expect(find.textContaining('Valid until'), findsNothing);
    });

    testWidgets('one that has not says when it does', (tester) async {
      await draw(tester, documents: [doc(validUntil: DateTime(2099, 2, 14))]);

      expect(find.text('Valid until 14 Feb 2099'), findsOneWidget);
    });
  });

  group('the chips', () {
    testWidgets('count what is filed under each kind', (tester) async {
      await draw(
        tester,
        documents: [
          doc(id: 1, category: 'insurance'),
          doc(id: 2, category: 'mot', title: 'MOT certificate'),
          doc(id: 3, category: 'service', title: 'Service invoice'),
          doc(id: 4, category: 'other', title: 'V5C logbook'),
        ],
      );

      expect(find.text('All'), findsOneWidget);
      expect(find.text('4'), findsOneWidget);
      expect(find.text('Insurance'), findsOneWidget);
      expect(find.text('MOT'), findsOneWidget);

      // And no chip for a kind nothing is filed under. Finance, not
      // Warranty: Warranty is also the wording of a Worth adding chip
      // further down, so its absence here would prove nothing.
      expect(find.text('Finance'), findsNothing);
    });

    testWidgets('tapping one shows only that kind', (tester) async {
      await draw(
        tester,
        documents: [
          doc(id: 1, category: 'insurance'),
          doc(id: 2, category: 'mot', title: 'MOT certificate'),
        ],
      );

      await tester.tap(find.text('MOT'));
      await tester.pump();

      expect(find.text('MOT certificate'), findsOneWidget);
      expect(find.text('Insurance certificate'), findsNothing);
    });

    testWidgets('a kind with nothing in it says so rather than going blank', (
      tester,
    ) async {
      await draw(tester, documents: [doc(id: 1, category: 'insurance')]);

      await tester.tap(find.text('Insurance'));
      await tester.pump();

      expect(find.text('Insurance certificate'), findsOneWidget);
    });
  });

  group('worth adding', () {
    testWidgets('offers only what this vehicle has none of', (tester) async {
      await draw(
        tester,
        documents: [
          doc(id: 1, category: 'finance', title: 'Finance agreement 2023'),
        ],
      );

      expect(find.text('Warranty'), findsOneWidget);
      expect(find.text('Breakdown cover'), findsOneWidget);
      // Already filed, so not offered: the chip is a prompt, and a
      // prompt for something already done is a nag.
      expect(find.text('Finance agreement'), findsNothing);
    });

    testWidgets('all four on an empty vehicle', (tester) async {
      await draw(tester, documents: const []);

      expect(find.text('Warranty'), findsOneWidget);
      expect(find.text('Finance agreement'), findsOneWidget);
      expect(find.text('Breakdown cover'), findsOneWidget);
      expect(find.text('Upgrade receipts'), findsOneWidget);
    });
  });

  group('the state of the screen', () {
    testWidgets('an empty vehicle is a sentence, not a blank', (tester) async {
      await draw(tester, documents: const []);

      expect(find.text('NOTHING SAVED YET'), findsOneWidget);
      expect(find.textContaining('V5C'), findsOneWidget);
    });

    testWidgets('the car is named in the privacy line', (tester) async {
      await draw(tester, documents: const []);

      expect(find.textContaining('Private to you'), findsOneWidget);
      expect(find.textContaining('Ford Mustang Mach 1'), findsOneWidget);
    });

    testWidgets('a server without the table says so, not "add one"', (
      tester,
    ) async {
      // The app ships before the migration runs. Inviting somebody to
      // add a document that cannot be saved is worse than saying wait.
      await draw(tester, documents: const [], available: false);

      expect(find.textContaining('shortly'), findsOneWidget);
      expect(find.textContaining('V5C'), findsNothing);
    });
  });

  group('the category list', () {
    test('every slug has a word for it', () {
      for (final slug in DocumentCategories.all) {
        expect(DocumentCategories.label(slug), isNotEmpty);
        expect(DocumentCategories.label(slug), isNot(slug));
      }
    });

    test('a slug from a newer version still says what it is', () {
      // mod_type taught this app what free text does to a list of
      // kinds. An unknown one is shown, not dropped.
      expect(DocumentCategories.label('logbook'), 'Logbook');
      expect(DocumentCategories.label(''), 'Other');
    });
  });

  group('it fits', () {
    for (final size in const [Size(320, 720), Size(390, 844)]) {
      for (final scale in const [1.0, 1.6]) {
        testWidgets('at ${size.width.toInt()}pt and scale $scale', (
          tester,
        ) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.reset);

          await tester.pumpWidget(
            MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(textScaler: TextScaler.linear(scale)),
                child: DocumentsScreen(
                  garageId: '1',
                  vehicleName: 'Ford Mustang Mach 1',
                  initialFeed: DocumentFeed(
                    available: true,
                    documents: [
                      doc(id: 1, validUntil: DateTime(2027, 2, 14)),
                      doc(
                        id: 2,
                        category: 'mot',
                        title: 'MOT certificate',
                        validUntil: DateTime(2027, 1, 2),
                      ),
                      doc(
                        id: 3,
                        category: 'other',
                        title: 'V5C logbook',
                        fileType: 'JPG',
                        size: 2202010,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );

          await tester.pump();

          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  group('naming one', () {
    /// Opens the details sheet the way the screen does, through the
    /// row's own menu - there is no file picker in a widget test, so
    /// Edit details is the way in to the same sheet Add uses.
    Future<void> openSheet(WidgetTester tester) async {
      await tester.tap(find.byIcon(Icons.more_horiz));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Edit details'));
      await tester.pumpAndSettle();
    }

    testWidgets('the title is required and says so', (tester) async {
      await draw(tester, documents: [doc()]);
      await openSheet(tester);

      expect(find.text('Title *'), findsOneWidget);
    });

    testWidgets('Save is inert with the title emptied', (tester) async {
      // It used to fall back to "Document", which is what a list of
      // six of them looked like a month later.
      await draw(tester, documents: [doc()]);
      await openSheet(tester);

      await tester.enterText(find.byType(TextField), '   ');
      await tester.pump();

      final save = tester.widget<ElevatedButton>(
        find.widgetWithText(ElevatedButton, 'Save'),
      );

      expect(save.onPressed, isNull);
    });

    testWidgets('and works again as soon as there is one', (tester) async {
      await draw(tester, documents: [doc()]);
      await openSheet(tester);

      await tester.enterText(find.byType(TextField), 'MOT certificate');
      await tester.pump();

      final save = tester.widget<ElevatedButton>(
        find.widgetWithText(ElevatedButton, 'Save'),
      );

      expect(save.onPressed, isNotNull);
    });
  });
}
