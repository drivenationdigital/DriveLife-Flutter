import 'dart:async';

import 'package:drivelife/models/membership_tier.dart';
import 'package:drivelife/providers/account_provider.dart';
import 'package:drivelife/services/saved_offers.dart';
import 'package:drivelife/main.dart' show BottomNavProvider;
import 'package:drivelife/providers/membership_provider.dart';
import 'package:drivelife/screens/subscription/plus_discounts_tab.dart';
import 'package:drivelife/screens/subscription/plus_events_tab.dart';
import 'package:drivelife/screens/subscription/plus_perks_tab.dart';
import 'package:drivelife/screens/subscription/plus_theme.dart';
import 'package:drivelife/screens/subscription/subscribe_screen.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:drivelife/widgets/membership/plus_member_card.dart';
import 'package:drivelife/widgets/membership/plus_wordmark.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

/// DriveLife Plus: the bottom-bar destination a member lands on.
///
/// ── TWO ENTIRELY DIFFERENT SCREENS BEHIND ONE TAB ───────────────────
///
/// A member gets this: their card, their perks, their discounts.
/// Somebody who is not a member gets the paywall - the existing
/// [SubscribeScreen], not a cut-down copy of this one with everything
/// greyed out.
///
/// The swap is here rather than in the shell so that every route to
/// the section - the tab, a deep link, the profile row - lands on the
/// right one of the two without each caller having to ask.
///
/// ── AND WHY IT IGNORES LIGHT MODE ───────────────────────────────────
///
/// See [PlusPalette]. Black and gold in both themes, on purpose.
/// ── AND WHY THERE IS NO BOTTOM BAR UNDER IT ─────────────────────────
///
/// The shell removes its own bar on this destination. The section has
/// a header and a row of tabs of its own, and a third row of
/// navigation under those read as two apps stacked. The back arrow in
/// the header is the way out: it pops if there is anything to pop and
/// otherwise returns to Home.
///
/// It follows that this screen does NOT take the shell's chrome
/// controller. There is no bar here to slide, and reporting scrolls
/// into it would have hidden the bar on every other destination.
class PlusScreen extends StatefulWidget {
  const PlusScreen({super.key});

  @override
  State<PlusScreen> createState() => _PlusScreenState();
}

class _PlusScreenState extends State<PlusScreen>
    with SingleTickerProviderStateMixin {
  /// ── BUILT IN initState, NOT AS A LAZY `late final` ────────────────
  ///
  /// This read `late final TabController _tabs = TabController(...)`,
  /// which crashed every non-member who opened the tab.
  ///
  /// A non-member's build returns the paywall and never mentions
  /// [_tabs], so the initialiser never runs. The first read of the
  /// field is then `_tabs.dispose()` in [dispose] — which CONSTRUCTS
  /// the controller at dispose time, and `vsync: this` looks up a
  /// TickerMode ancestor on an element that is already deactivated:
  /// "Looking up a deactivated widget's ancestor is unsafe."
  ///
  /// Eager construction has no such hole. Do not fold it back into
  /// the declaration.
  late final TabController _tabs;

  /// Bookmarked offers. Lives here rather than in the Discounts tab so
  /// the detail screen's bookmark survives the tab being rebuilt, and
  /// is read from and written to [SavedOffers] so it survives the app
  /// being closed - which it did not, and was the whole complaint.
  Set<String> _saved = {};

  /// Who [_saved] belongs to. The shell keys this screen by account, so
  /// switching accounts builds a new State and reads the right set -
  /// but the id is still needed to write with.
  String get _userId =>
      context.read<AccountManager>().activeUser?.id.toString() ?? '';

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 3, vsync: this);
    unawaited(_loadSaved());
  }

  /// Read the bookmarks off the disk, once.
  Future<void> _loadSaved() async {
    final id = _userId;

    if (id.isEmpty) return;

    final saved = await SavedOffers.forUser(id);

    if (!mounted) return;

    setState(() => _saved = saved);
  }

  /// Bookmark an offer, or take the bookmark off.
  ///
  /// The set comes back from the store rather than being mutated here,
  /// so the screen and the disk cannot disagree about what is saved.
  Future<void> _toggleSaved(String offerId) async {
    final id = _userId;

    if (id.isEmpty) return;

    final saved = await SavedOffers.toggle(id, offerId);

    if (!mounted) return;

    // A new Set, so a rebuild is not relying on the old one having
    // been mutated underneath the tab.
    setState(() => _saved = saved.toSet());
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tier = context.watch<MembershipProvider>().tier;

    if (!tier.isMember) return const SubscribeScreen();

    // ── THIS SECTION OWNS ITS STATUS BAR ──────────────────────────
    //
    // The shell lists Plus as full-bleed, so it draws no spacer above
    // this screen and no white strip behind the clock. In exchange
    // this screen has to do both halves itself:
    //
    //   * SafeArea below, for the inset the shell is no longer adding
    //   * light status-bar icons, because dark ones on black vanish
    //
    // AnnotatedRegion rather than setting it imperatively, so leaving
    // the tab puts the previous style back and the white screens
    // around it do not inherit a white clock.
    //
    // Both platforms, opposite senses: iOS asks what the BACKGROUND is
    // (dark), Android asks what the ICONS should be (light). Setting
    // one and not the other is how this ends up right on one platform
    // and invisible on the other.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      child: Scaffold(
        backgroundColor: PlusPalette.background,
        // The bottom is deliberately NOT inset: the shell sets
        // extendBody so the bar floats over the content, and each tab
        // keeps clear of it with DlBottomNav.clearance.
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              _Header(tier: tier),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                child: PlusMemberCard(tier: tier),
              ),
              TabBar(
                controller: _tabs,
                labelColor: PlusPalette.text,
                unselectedLabelColor: PlusPalette.subtext,
                indicatorColor: PlusPalette.gold,
                indicatorWeight: 3,
                indicatorSize: TabBarIndicatorSize.tab,
                dividerColor: PlusPalette.line,
                labelStyle: DlType.body(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
                unselectedLabelStyle: DlType.body(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
                tabs: const [
                  Tab(text: 'Discounts'),
                  Tab(text: 'Perks'),
                  Tab(text: 'Events'),
                ],
              ),
              Expanded(
                child: TabBarView(
                  controller: _tabs,
                  children: [
                    PlusDiscountsTab(
                      tier: tier,
                      saved: _saved,
                      onToggleSaved: (id) => unawaited(_toggleSaved(id)),
                    ),
                    PlusPerksTab(tier: tier),
                    PlusEventsTab(tier: tier),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final MembershipTier tier;

  const _Header({required this.tier});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 56,
      child: Row(
        children: [
          SizedBox(
            width: 56,
            child: IconButton(
              icon: const Icon(
                Icons.arrow_back_ios_new_rounded,
                color: PlusPalette.text,
                size: 20,
              ),
              onPressed: () => _back(context),
            ),
          ),
          const Expanded(child: Center(child: PlusWordmark())),
          SizedBox(
            width: 56,
            child: IconButton(
              tooltip: 'Membership options',
              icon: const Icon(
                Icons.more_horiz_rounded,
                color: PlusPalette.text,
              ),
              onPressed: () => _showMenu(context),
            ),
          ),
        ],
      ),
    );
  }

  /// Leaves the section.
  ///
  /// ── WHY THE ARROW EXISTS ON A ROOT TAB ────────────────────────────
  ///
  /// It normally would not: a back arrow with nothing behind it is a
  /// dead control. But this section is a place you go INTO rather than
  /// one of the five you move between - it is black where the app is
  /// white, it has its own header, and it fills the screen. People
  /// read it as a sub-page and look for the way out.
  ///
  /// So the arrow means what it looks like it means, with two
  /// behaviours depending on how the section was reached:
  ///
  ///   * pushed as a route (from the profile, or a deep link) - pop,
  ///     which is the ordinary thing
  ///   * as the bottom-bar destination - back to Home, the tab people
  ///     came from and the one the app opens on
  ///
  /// Home rather than the previously selected tab, which would mean
  /// BottomNavProvider keeping a history for one arrow. "Back goes
  /// home" is a rule somebody can learn; "back goes wherever you last
  /// were" is one they have to remember.
  void _back(BuildContext context) {
    if (Navigator.of(context).canPop()) {
      Navigator.pop(context);
      return;
    }

    context.read<BottomNavProvider>().setIndex(BottomNavProvider.home);
  }

  void _showMenu(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: PlusPalette.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(
                Icons.workspace_premium_rounded,
                color: PlusPalette.goldText,
              ),
              title: Text(
                'Manage membership',
                style: DlType.body(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: PlusPalette.text,
                ),
              ),
              subtitle: Text(
                'DriveLife ${tier.label}',
                style: DlType.body(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  color: PlusPalette.subtext,
                ),
              ),
              onTap: () {
                Navigator.pop(sheet);
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const SubscribeScreen()),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
