import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/screens/garage/mods/upgrade_areas.dart';
import 'package:drivelife/screens/garage/mods/upgrade_detail_screen.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:flutter/material.dart';

/// The Upgrades tab on a vehicle page.
///
/// ── WHY IT IS A LIST AND NOT CARDS ──────────────────────────────────
///
/// This tab answers one question - what has been done to this car - and
/// it is read by somebody scrolling a stranger's page. The cards it
/// replaced were a heading per area, a count beside it, and a panel per
/// upgrade carrying a description, a photo and a link, which meant five
/// upgrades filled a screen and a half and the answer took scrolling to
/// assemble.
///
/// One row each, in the order the areas are offered, with the area's
/// own icon: the whole build is one glance and the detail is one tap.
/// The full build sheet - power, gained, the stock bar, photos, share -
/// is the Upgrades screen, which the owner's button already opens.
///
/// ── WHERE A ROW GOES ────────────────────────────────────────────────
///
/// [UpgradeDetailScreen.open], which decides how.
///
/// A viewer gets it as a near full height panel over a dark backdrop.
/// This was a short sheet once and that was the wrong shape for the
/// photograph - a picture of a part two hundred points tall with the
/// list showing behind it is a thumbnail with a caption. The panel
/// keeps what the short sheet had, which is somewhere to tap to get
/// out and the car's page still being there, and gives the part the
/// same room a page did.
///
/// The owner gets the page pushed instead. See the note on
/// [UpgradeDetailScreen.open] for why the two differ.
class VehicleUpgradesTab extends StatefulWidget {
  final String garageId;
  final List<dynamic> mods;
  final bool isOwner;
  final VoidCallback onModsChanged;

  /// "Ford Mustang Mach 1" and the owner's handle, for the Fitted to
  /// card on an upgrade's page. The mod rows carry neither - they are
  /// facts about the car this tab is already on.
  final String vehicleName;
  final String ownerHandle;

  const VehicleUpgradesTab({
    super.key,
    required this.garageId,
    required this.mods,
    required this.isOwner,
    required this.onModsChanged,
    this.vehicleName = '',
    this.ownerHandle = '',
  });

  @override
  State<VehicleUpgradesTab> createState() => _VehicleUpgradesTabState();
}

class _VehicleUpgradesTabState extends State<VehicleUpgradesTab>
    with AutomaticKeepAliveClientMixin {
  static const Color _gold = Color(ThemeProvider.PRIMARY_COLOR_CODE);
  static const Color _ink = Color(0xFF101010);
  static const Color _muted = Color(0xFF767676);
  static const Color _line = Color(0xFFE8E8E8);

  /// Kept alive so the list holds its scroll offset across tab swipes.
  ///
  /// Nothing to refetch - the mods arrive from the screen above - but
  /// without this the list is rebuilt from the top every time.
  @override
  bool get wantKeepAlive => true;

  // ── Reading a row ──────────────────────────────────────────────────────────

  /// Through UpgradeFacts, which the upgrade's own page reads too: the
  /// row and the page it opens have to call the same upgrade the same
  /// thing, and they were two copies of these readers before.
  String _area(dynamic mod) => UpgradeFacts.area(mod);

  String _title(dynamic mod) => UpgradeFacts.title(mod);

  String _text(dynamic mod, String key) => UpgradeFacts.text(mod, key);

  /// "Engine", or "Tuning & ECU · By Motorsport and Performance".
  ///
  /// The area first, always, because it is the thing the icon beside it
  /// is about. Whatever the owner wrote comes after it, cut to a line -
  /// the full text is in the sheet.
  String _subtitle(dynamic mod) {
    final area = _area(mod);
    final description = _text(mod, 'description').replaceAll('\n', ' ');

    return description.isEmpty ? area : '$area · $description';
  }

  /// Upgrades in the order the areas are offered, then anything filed
  /// under a word this app no longer has, alphabetically.
  ///
  /// Grouped only to be flattened: the tab shows one flat list, but a
  /// list in insertion order would scatter the three exhaust parts
  /// through it, and an area's icon repeating three times in a row is
  /// what makes the column scannable.
  List<dynamic> get _ordered {
    final groups = <String, List<dynamic>>{};

    for (final mod in widget.mods) {
      groups.putIfAbsent(_area(mod), () => []).add(mod);
    }

    final out = <dynamic>[];

    for (final area in UpgradeAreas.all) {
      final found = groups.remove(area.label);
      if (found != null) out.addAll(found);
    }

    final leftovers = groups.keys.toList()..sort();

    for (final key in leftovers) {
      out.addAll(groups[key]!);
    }

    return out;
  }

  int get _areaCount => widget.mods.map(_area).toSet().length;

  // ── Opening one ────────────────────────────────────────────────────────────

  Future<void> _open(dynamic mod) async {
    final changed = await UpgradeDetailScreen.open(
      context,
      garageId: widget.garageId,
      mod: Map<String, dynamic>.from(mod as Map),
      isOwner: widget.isOwner,
      vehicleName: widget.vehicleName,
      ownerHandle: widget.ownerHandle,
      // Back, not onward. This tab IS the car's page, so the Fitted
      // to card has nowhere to push to - it closes the upgrade and
      // leaves somebody where they already were.
      onOpenVehicle: () => Navigator.pop(context),
    );

    if (changed == true) widget.onModsChanged();
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    super.build(context);

    if (widget.mods.isEmpty) {
      // Scrollable, not a bare Center. This is a NestedScrollView body:
      // if the visible tab has no inner scrollable the outer header has
      // nothing to drive it, and a page already scrolled down cannot be
      // scrolled back up - which is what swiping onto an empty tab did.
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          const SizedBox(height: 48),
          Center(
            child: Text(
              widget.isOwner
                  ? 'Nothing added yet. Tap Upgrades to start the build.'
                  : 'No upgrades added yet',
              textAlign: TextAlign.center,
              style: DlType.body(fontSize: 14, color: _muted),
            ),
          ),
        ],
      );
    }

    final rows = _ordered;

    return ListView.separated(
      key: PageStorageKey<String>('garage-mods-${widget.garageId}'),
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      // One extra for the headline, which scrolls with the list rather
      // than pinning: it is a fact about the list, not a control.
      itemCount: rows.length + 1,
      separatorBuilder: (_, i) => i == 0
          ? const SizedBox.shrink()
          : const Divider(height: 1, color: _line),
      itemBuilder: (_, i) => i == 0 ? _headline() : _row(rows[i - 1]),
    );
  }

  /// "5 upgrades across 5 areas".
  Widget _headline() {
    final count = widget.mods.length;
    final areas = _areaCount;

    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 12, 0, 10),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: count == 1 ? '1 upgrade' : '$count upgrades',
              style: DlType.body(
                fontSize: 16,
                color: _ink,
                fontWeight: FontWeight.w700,
              ),
            ),
            TextSpan(
              text: areas == 1 ? ' across 1 area' : ' across $areas areas',
              style: DlType.body(fontSize: 16, color: _muted),
            ),
          ],
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  Widget _row(dynamic mod) {
    return InkWell(
      onTap: () => _open(mod),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: _ink,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(
                UpgradeAreas.iconFor(_area(mod)),
                size: 24,
                color: _gold,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _title(mod),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DlType.body(
                      fontSize: 16.5,
                      color: _ink,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    _subtitle(mod),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DlType.body(fontSize: 13.5, color: _muted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.chevron_right, size: 20, color: Color(0xFFBBBBBB)),
          ],
        ),
      ),
    );
  }
}
