import 'package:drivelife/models/membership_tier.dart';
import 'package:drivelife/main.dart' show BottomNavProvider;
import 'package:drivelife/providers/account_provider.dart';
import 'package:drivelife/providers/membership_config_provider.dart';
import 'package:drivelife/providers/membership_provider.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/screens/subscription/plus_screen.dart';
import 'package:drivelife/services/membership_sync.dart';
import 'package:drivelife/services/subscription_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// A smoke test for the section's host screen.
///
/// Not a golden and not a layout check - it exists so that the
/// assembly of header, card, tab bar and three tabs cannot be broken
/// by an edit to any one of them without something going red. The
/// pieces have their own tests; this is the wiring.
void main() {
  // The events tab asks AuthService for a token and a last location
  // before it fetches. With no handler the secure-storage channel
  // never answers, the tab's skeleton shimmers on, and pumpAndSettle
  // spins until it gives up.
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (call) async => null,
        );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          null,
        );
  });

  Widget wrap(
    MembershipTier tier, {
    bool inTabStack = false,
    BottomNavProvider? nav,
  }) {
    final membership = MembershipProvider()..debugSetTier(tier);

    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: membership),
        ChangeNotifierProvider(create: (_) => AccountManager()),
        ChangeNotifierProvider(create: (_) => ThemeProvider()),
        ChangeNotifierProvider(create: (_) => MembershipConfigProvider()),
        ChangeNotifierProvider.value(value: nav ?? BottomNavProvider()),
        // The paywall borrows the app's one store from here.
        Provider<MembershipSync>.value(
          value: MembershipSync(membership, store: FakeSubscriptions()),
        ),
      ],
      child: MaterialApp(
        home: inTabStack
            // How the shell actually holds it: a child of an
            // IndexedStack that is built at launch and torn down
            // without ever having been the visible one.
            ? const IndexedStack(index: 0, children: [PlusScreen(), SizedBox()])
            : const PlusScreen(),
      ),
    );
  }

  _backArrow();

  testWidgets('a member lands on their card and three tabs', (tester) async {
    await tester.pumpWidget(wrap(MembershipTier.plus));

    expect(find.text('DRIVELIFE PLUS MEMBER'), findsOneWidget);

    expect(find.text('Discounts'), findsOneWidget);
    expect(find.text('Perks'), findsOneWidget);
    expect(find.text('Events'), findsOneWidget);
  });

  testWidgets('the tabs each draw something', (tester) async {
    await tester.pumpWidget(wrap(MembershipTier.supercharged));
    await tester.pumpAndSettle();

    // Discounts first. This screen has no client seam, so the offers
    // fetch fails here and the tab draws its empty state - which is
    // the thing worth pinning: a tab that cannot reach the server says
    // so, rather than shimmering for ever or going blank. The featured
    // banner is covered in partner_discount_test, which does inject a
    // client.
    expect(find.text('No offers in this category yet.'), findsOneWidget);

    await tester.tap(find.text('Perks'));
    await tester.pumpAndSettle();
    expect(find.text('Included with your membership'), findsOneWidget);

    await tester.tap(find.text('Events'));
    await tester.pumpAndSettle();
    expect(find.text('Member discounts only'), findsOneWidget);
  });

  testWidgets('a non-member gets the paywall, and disposes cleanly', (
    tester,
  ) async {
    // ── THE REGRESSION THIS PINS ──────────────────────────────────
    //
    // A non-member's build returns SubscribeScreen and never touches
    // the TabController. When the field was a lazy `late final`, the
    // first read of it was dispose() - which built a controller, asked
    // a deactivated element for its TickerMode, and threw "Looking up
    // a deactivated widget's ancestor is unsafe."
    //
    // Every non-member who opened the tab hit it. Tearing the screen
    // down WITHOUT it ever having been drawn is the whole test.
    await tester.pumpWidget(wrap(MembershipTier.none, inTabStack: true));
    await tester.pump(const Duration(seconds: 1));

    expect(find.byType(PlusScreen), findsOneWidget);
    // No member card: this is the paywall, not the member section.
    expect(find.text('DRIVELIFE PLUS MEMBER'), findsNothing);

    // Replace the whole tree, which unmounts PlusScreen.
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    await tester.pump(const Duration(seconds: 1));

    expect(tester.takeException(), isNull);
  });

  testWidgets('the card says which tier, not just "member"', (tester) async {
    await tester.pumpWidget(wrap(MembershipTier.supercharged));

    // Somebody paying for the top tier must not be shown the lower
    // tier's name on their own card.
    expect(find.text('DRIVELIFE SUPERCHARGED MEMBER'), findsOneWidget);
  });
}

/// The arrow out of the section.
///
/// It is drawn on a ROOT tab, which is unusual enough that both of its
/// behaviours are worth pinning: the section reads as a sub-page, so
/// the arrow has to do something sensible whether it was pushed or is
/// the bottom-bar destination.
void _backArrow() {
  testWidgets('as a tab, back returns to Home', (tester) async {
    final nav = BottomNavProvider()..setIndex(BottomNavProvider.plus);
    final membership = MembershipProvider()..debugSetTier(MembershipTier.plus);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: membership),
          ChangeNotifierProvider(create: (_) => AccountManager()),
          ChangeNotifierProvider.value(value: nav),
        ],
        child: const MaterialApp(home: PlusScreen()),
      ),
    );

    expect(nav.currentIndex, BottomNavProvider.plus);

    await tester.tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
    await tester.pumpAndSettle();

    // Nothing to pop, so it moves the bar rather than doing nothing.
    expect(nav.currentIndex, BottomNavProvider.home);
  });

  testWidgets('pushed, back pops instead', (tester) async {
    final nav = BottomNavProvider()..setIndex(BottomNavProvider.home);
    final membership = MembershipProvider()..debugSetTier(MembershipTier.plus);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: membership),
          ChangeNotifierProvider(create: (_) => AccountManager()),
          ChangeNotifierProvider.value(value: nav),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const PlusScreen()),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('DRIVELIFE PLUS MEMBER'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_back_ios_new_rounded));
    await tester.pumpAndSettle();

    // Popped back to the opener, and the bar was NOT moved.
    expect(find.text('open'), findsOneWidget);
    expect(nav.currentIndex, BottomNavProvider.home);
  });
}
