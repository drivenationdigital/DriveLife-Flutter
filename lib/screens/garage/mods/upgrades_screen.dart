import 'package:cached_network_image/cached_network_image.dart';
import 'package:drivelife/api/garage_api.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/screens/garage/mods/add_mods_screen.dart';
import 'package:drivelife/screens/garage/mods/upgrade_areas.dart';
import 'package:drivelife/screens/garage/mods/upgrade_detail_screen.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';

/// How the list is arranged.
enum _Grouping { area, timeline }

/// A car's build sheet.
///
/// WHAT THIS SCREEN IS FOR
///
/// The old one was a list of upgrades grouped by type, and it answered
/// "what has been done" one card at a time. The question people
/// actually ask of somebody's car is the summary - how many, how much
/// power, how far through - and the question an OWNER asks is "what
/// have I not logged yet". Neither was on the screen.
///
/// So the top is a build sheet: the count, the power, the gain, and
/// how many of the nine areas have been touched. The bottom is Still
/// stock, which is the areas that have not - the one part of this
/// screen that tells you something by being empty.
///
/// WHERE THE NUMBERS COME FROM
///
/// POWER is the vehicle's own bhp figure, typed in on the vehicle
/// page. GAINED is the sum of what each upgrade claims, and claims are
/// optional, so it is shown only when at least one upgrade makes one.
/// Neither is measured and the screen does not pretend otherwise.
class UpgradesScreen extends StatefulWidget {
  final String garageId;
  final List<dynamic> mods;
  final Future<void> Function() onModsChanged;
  final bool isOwner;

  /// For the build sheet header. Both optional: this screen is also
  /// reached for somebody else's car, where it is given what it is
  /// given.
  final String? vehicleName;
  final String? vehicleBhp;

  const UpgradesScreen({
    super.key,
    required this.garageId,
    required this.mods,
    required this.onModsChanged,
    required this.isOwner,
    this.vehicleName,
    this.vehicleBhp,
  });

  @override
  State<UpgradesScreen> createState() => _UpgradesScreenState();
}

class _UpgradesScreenState extends State<UpgradesScreen> {
  // ── Palette ────────────────────────────────────────────────────────────────

  static const Color _gold = Color(ThemeProvider.PRIMARY_COLOR_CODE);
  static const Color _ink = Color(0xFF101010);
  static const Color _tile = Color(0xFFF2F2F2);
  static const Color _line = Color(0xFFE2E2E2);
  static const Color _muted = Color(0xFF767676);

  _Grouping _grouping = _Grouping.area;

  late List<dynamic> _mods = widget.mods;

  // ── Reading one upgrade ────────────────────────────────────────────────────

  String _type(dynamic mod) {
    final raw = (mod['mod_type'] ?? '').toString().trim();
    return raw.isEmpty ? UpgradeAreas.other.label : UpgradeAreas.canonical(raw);
  }

  String _title(dynamic mod) => (mod['title'] ?? '').toString();

  String? _image(dynamic mod) {
    final raw = (mod['image'] ?? '').toString();
    return raw.isEmpty ? null : raw;
  }

  bool _isFactory(dynamic mod) {
    final raw = mod['is_factory'];
    return raw != null && raw.toString() != '0';
  }

  /// The power an upgrade claims, or null for no claim.
  ///
  /// Null and 0 are different answers. 0 is somebody saying it gained
  /// nothing, which is worth a chip; null is nobody having said, which
  /// is not.
  int? _bhp(dynamic mod) {
    final raw = mod['bhp_gain'];

    if (raw == null || raw.toString().trim().isEmpty) return null;

    return int.tryParse(raw.toString().trim());
  }

  /// When it went on the car, falling back to when it was logged.
  ///
  /// [fittedKnown] says which of the two this is, because "Feb 2025"
  /// meaning "fitted then" and "Feb 2025" meaning "typed in then" are
  /// different claims and the card should not blur them.
  DateTime? _when(dynamic mod) {
    final fitted = DateTime.tryParse((mod['fitted_at'] ?? '').toString());
    if (fitted != null) return fitted;

    return DateTime.tryParse((mod['created_at'] ?? '').toString());
  }

  bool _fittedKnown(dynamic mod) =>
      DateTime.tryParse((mod['fitted_at'] ?? '').toString()) != null;

  // ── The build sheet ────────────────────────────────────────────────────────

  /// Which of the nine have something in them.
  Set<String> get _touched {
    final out = <String>{};

    for (final mod in _mods) {
      final type = _type(mod);
      if (UpgradeAreas.isCounted(type)) out.add(type.toLowerCase());
    }

    return out;
  }

  /// The nine with nothing in them, in the order they are offered.
  List<UpgradeArea> get _stock {
    final touched = _touched;

    return UpgradeAreas.counted
        .where((a) => !touched.contains(a.label.toLowerCase()))
        .toList();
  }

  /// The total claimed gain, or null when nobody has claimed anything.
  int? get _gained {
    var total = 0;
    var any = false;

    for (final mod in _mods) {
      final bhp = _bhp(mod);

      if (bhp != null) {
        total += bhp;
        any = true;
      }
    }

    return any ? total : null;
  }

  // ── Grouping ───────────────────────────────────────────────────────────────

  /// Upgrades by area, in the order the areas are offered, with any
  /// older label this app no longer offers after them.
  List<MapEntry<String, List<dynamic>>> get _byArea {
    final groups = <String, List<dynamic>>{};

    for (final mod in _mods) {
      groups.putIfAbsent(_type(mod), () => []).add(mod);
    }

    final ordered = <MapEntry<String, List<dynamic>>>[];

    for (final area in UpgradeAreas.all) {
      final found = groups.remove(area.label);
      if (found != null) ordered.add(MapEntry(area.label, found));
    }

    // Whatever is left is a label from an older version of this app -
    // Maintenance, Restoration. Listed last and under its own name,
    // because filing somebody's restoration under Other would be this
    // screen deciding it was miscellaneous.
    final leftovers = groups.keys.toList()..sort();

    for (final key in leftovers) {
      ordered.add(MapEntry(key, groups[key]!));
    }

    return ordered;
  }

  /// Newest first, by when it was fitted.
  List<dynamic> get _byDate {
    final rows = [..._mods];

    rows.sort((a, b) {
      final x = _when(a);
      final y = _when(b);

      if (x == null && y == null) return 0;
      if (x == null) return 1;
      if (y == null) return -1;

      return y.compareTo(x);
    });

    return rows;
  }

  // ── Actions ────────────────────────────────────────────────────────────────

  /// Reload, here and on the page underneath.
  ///
  /// Both, deliberately. This screen is a pushed route, so the list it
  /// was handed never changes: the vehicle page rebuilding its own
  /// copy does nothing for the route sitting on top of it. The old
  /// screen had the same gap and it barely showed, because it was a
  /// list of cards. Here every number in the build sheet is derived
  /// from this list, so a stale one reports the wrong count, the wrong
  /// gain and the wrong areas until you back out and come in again.
  Future<void> _refresh() async {
    final fetched = await GarageAPI.getVehicleMods(widget.garageId);

    if (mounted && fetched != null) setState(() => _mods = fetched);

    // After ours, so the vehicle page behind is right too - its mod
    // count and its Upgrades tab both read from it.
    await widget.onModsChanged();
  }

  Future<void> _openAdd({String? area}) async {
    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            AddModificationScreen(garageId: widget.garageId, initialArea: area),
      ),
    );

    if (result != null) await _refresh();
  }

  /// Tapping an upgrade: edit it if it is yours, read it if it is not.
  ///
  /// It used to do nothing at all for anybody but the owner - a row
  /// with a photograph and a description that could not be opened.
  Future<void> _openEdit(dynamic mod) async {
    if (!widget.isOwner) {
      await UpgradeDetailScreen.open(
        context,
        garageId: widget.garageId,
        mod: Map<String, dynamic>.from(mod as Map),
        isOwner: false,
        vehicleName: (widget.vehicleName ?? '').trim(),
      );

      return;
    }

    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => AddModificationScreen(
          garageId: widget.garageId,
          mod: Map<String, dynamic>.from(mod as Map),
        ),
      ),
    );

    if (result != null) await _refresh();
  }

  Future<void> _share() async {
    final name = (widget.vehicleName ?? '').trim();
    final lines = <String>[];

    lines.add(name.isEmpty ? 'Build sheet' : '$name - build sheet');
    lines.add('');

    for (final entry in _byArea) {
      for (final mod in entry.value) {
        final bhp = _bhp(mod);
        final suffix = bhp == null ? '' : '  (${_bhpLabel(bhp)})';

        lines.add('${entry.key}: ${_title(mod)}$suffix');
      }
    }

    final gained = _gained;

    if (gained != null) {
      lines.add('');
      lines.add('Total claimed: ${_bhpLabel(gained)}');
    }

    lines.add('');
    lines.add('Built with DriveLife');

    await SharePlus.instance.share(ShareParams(text: lines.join('\n')));
  }

  // ── Formatting ─────────────────────────────────────────────────────────────

  String _bhpLabel(int bhp) => bhp >= 0 ? '+$bhp bhp' : '$bhp bhp';

  String _monthLabel(DateTime date) => DateFormat('MMM yyyy').format(date);

  // ── Pieces ─────────────────────────────────────────────────────────────────

  Widget _buildSheet() {
    final touched = _touched.length;
    final total = UpgradeAreas.counted.length;
    final left = total - touched;
    final gained = _gained;
    final bhp = (widget.vehicleBhp ?? '').trim();

    return Container(
      margin: const EdgeInsets.fromLTRB(20, 4, 20, 16),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _ink,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const DlHeading(
            'Build sheet',
            fontSize: 13,
            color: _gold,
            letterSpacing: 1.1,
          ),
          const SizedBox(height: 4),
          DlHeading(
            widget.vehicleName?.trim().isNotEmpty == true
                ? widget.vehicleName!.trim()
                : 'This car',
            fontSize: 29,
            color: Colors.white,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 16),
          const Divider(height: 1, color: Color(0xFF333333)),
          const SizedBox(height: 16),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _stat('Upgrades', _mods.length.toString(), 'fitted'),
                ),
                const VerticalDivider(width: 17, color: Color(0xFF333333)),
                Expanded(
                  child: _stat(
                    'Power',
                    bhp.isEmpty ? '-' : bhp,
                    bhp.isEmpty ? '' : 'bhp',
                  ),
                ),
                const VerticalDivider(width: 17, color: Color(0xFF333333)),
                Expanded(
                  child: _stat(
                    'Gained',
                    // A dash and not a zero. Nobody claiming anything
                    // is not the same as everybody claiming nothing.
                    gained == null
                        ? '-'
                        : (gained >= 0 ? '+$gained' : '$gained'),
                    gained == null ? '' : 'bhp',
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          // The "5 of 9 areas modified" headline that used to sit here
          // is gone. The nine areas are this app's own division of a
          // car, not a standard, so a score out of them read as a mark
          // somebody was being given - and the bar below says the same
          // thing without putting a number on anybody's build.
          Text(
            left == 0 ? 'Nothing left stock' : '$left still stock',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13.5, color: Color(0xFF9E9E9E)),
          ),
          const SizedBox(height: 10),
          Row(
            // The gap narrows as the areas multiply. At sixteen
            // segments across a 320pt phone a 5pt gap is wider than
            // half a segment, and the bar stops reading as a bar and
            // starts reading as a row of dots.
            children: List.generate(total, (i) {
              final gap = total > 12 ? 3.0 : 5.0;

              return Expanded(
                child: Container(
                  height: 5,
                  margin: EdgeInsets.only(right: i == total - 1 ? 0 : gap),
                  decoration: BoxDecoration(
                    color: i < touched ? _gold : const Color(0xFF3A3A3A),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              );
            }),
          ),
          if (_mods.isNotEmpty) ...[
            const SizedBox(height: 18),
            SizedBox(
              height: 48,
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _share,
                icon: const Icon(Icons.ios_share, size: 18),
                label: const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    'Share build sheet',
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: _gold,
                  side: const BorderSide(color: _gold),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _stat(String label, String value, String unit) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        DlHeading(label, fontSize: 12, color: _gold, letterSpacing: 1.0),
        const SizedBox(height: 5),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                value,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 25,
                  height: 1,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -0.5,
                ),
              ),
              if (unit.isNotEmpty) ...[
                const SizedBox(width: 3),
                Text(
                  unit,
                  style: const TextStyle(
                    color: Color(0xFF9E9E9E),
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// Which arrangement the list is in.
  ///
  /// One track with two positions rather than two separate pills. A
  /// 48pt capsule filled black is the shape this app uses for something
  /// to press, so the old pair read as two actions - and they were
  /// doing it directly above a gold Add upgrade button, which is an
  /// actual action.
  ///
  /// By area is the position it opens in and stays that way. It is the
  /// only one of the two that answers "what has been done to this car"
  /// without making somebody read dates, and Timeline is the one you
  /// go looking for.
  Widget _groupingToggle() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: _tile,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          children: [
            Expanded(child: _groupingButton('By area', _Grouping.area)),
            Expanded(child: _groupingButton('Timeline', _Grouping.timeline)),
          ],
        ),
      ),
    );
  }

  Widget _groupingButton(String label, _Grouping value) {
    final selected = _grouping == value;

    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        onTap: () => setState(() => _grouping = value),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: selected ? _line : Colors.transparent),
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                color: selected ? _ink : _muted,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// One upgrade.
  ///
  /// [showArea] is off in the By area view, where the heading above
  /// already says it, and on in Timeline, where it is the only thing
  /// saying which part of the car this touched.
  Widget _card(dynamic mod, {required bool showArea}) {
    final image = _image(mod);
    final bhp = _bhp(mod);
    final when = _when(mod);
    final factory = _isFactory(mod);
    final description = (mod['description'] ?? '').toString();

    return GestureDetector(
      onTap: () => _openEdit(mod),
      behavior: HitTestBehavior.opaque,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _line),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (image != null)
              CachedNetworkImage(
                imageUrl: image,
                height: 170,
                width: double.infinity,
                fit: BoxFit.cover,
                placeholder: (_, __) => Container(height: 170, color: _tile),
                errorWidget: (_, __, ___) => const SizedBox.shrink(),
              ),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  if (image == null) ...[
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        color: _ink,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        UpgradeAreas.iconFor(_type(mod)),
                        size: 22,
                        color: _gold,
                      ),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (showArea || image != null) ...[
                          DlHeading(
                            _type(mod),
                            fontSize: 12.5,
                            color: const Color(0xFF8A6D2F),
                            letterSpacing: 0.9,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 3),
                        ],
                        Text(
                          _title(mod),
                          style: const TextStyle(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w700,
                            color: _ink,
                            height: 1.25,
                          ),
                        ),
                        if (description.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          Text(
                            description,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13.5,
                              color: _muted,
                              height: 1.3,
                            ),
                          ),
                        ],
                        const SizedBox(height: 9),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            if (when != null)
                              _chip(
                                _monthLabel(when),
                                // Said plainly when the date is the
                                // day it was typed in rather than the
                                // month it went on the car.
                                tooltip: _fittedKnown(mod)
                                    ? 'Fitted ${_monthLabel(when)}'
                                    : 'Logged ${_monthLabel(when)}',
                              ),
                            if (factory)
                              _chip('Factory option', accent: true)
                            else if (bhp != null)
                              _chip(_bhpLabel(bhp), accent: true),
                            if (image == null && widget.isOwner)
                              _addPhotoChip(mod),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (widget.isOwner) ...[
                    const SizedBox(width: 6),
                    const Icon(
                      Icons.chevron_right,
                      size: 20,
                      color: Color(0xFFAAAAAA),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chip(String text, {bool accent = false, String? tooltip}) {
    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: accent ? const Color(0xFFF4EBD8) : _tile,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: accent ? const Color(0xFF7A5F21) : const Color(0xFF444444),
        ),
      ),
    );

    return tooltip == null ? chip : Tooltip(message: tooltip, child: chip);
  }

  Widget _addPhotoChip(dynamic mod) {
    return GestureDetector(
      onTap: () => _openEdit(mod),
      child: CustomPaint(
        painter: const DashedBorder(colour: Color(0xFFCBB68A), radius: 999),
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: 11, vertical: 5),
          child: Text(
            'Add a photo · +50 pts',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: Color(0xFF8A6D2F),
            ),
          ),
        ),
      ),
    );
  }

  Widget _stillStock() {
    final stock = _stock;

    if (stock.isEmpty || !widget.isOwner) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 14, 20, 6),
          child: DlHeading('Still stock', fontSize: 21, color: _ink),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 0, 20, 14),
          child: Text(
            'Done something here? Tap an area to log it.',
            style: TextStyle(fontSize: 14, color: _muted),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          // TWO TILES A ROW, AND ONE ON THE SMALLEST PHONES.
          //
          // Half of a 320pt phone leaves about 54 points for the
          // label, which is not enough for any of the longer areas
          // even cut short. Above that the tiles use UpgradeArea's
          // shortLabel, which is what makes a sixteen-area list fit a
          // two-column grid at all.
          child: LayoutBuilder(
            builder: (_, constraints) {
              final perRow = constraints.maxWidth >= 320 ? 2 : 1;

              return Column(
                children: [
                  for (var i = 0; i < stock.length; i += perRow)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: _stockTile(stock[i])),
                            if (perRow == 2) ...[
                              const SizedBox(width: 10),
                              Expanded(
                                child: i + 1 < stock.length
                                    ? _stockTile(stock[i + 1])
                                    : const SizedBox.shrink(),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _stockTile(UpgradeArea area) {
    return GestureDetector(
      onTap: () => _openAdd(area: area.label),
      // Opaque: an outline with no fill has nothing to catch a tap
      // that lands between the icon and the plus.
      behavior: HitTestBehavior.opaque,
      child: CustomPaint(
        painter: const DashedBorder(radius: 14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
          child: Row(
            children: [
              Icon(area.icon, size: 19, color: _muted),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  area.shortLabel,
                  maxLines: 2,
                  // Ellipsis rather than the default clip: a label that
                  // ran out of room should say so, not stop mid-glyph.
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: _ink,
                    height: 1.2,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              const Icon(Icons.add, size: 18, color: _gold),
            ],
          ),
        ),
      ),
    );
  }

  Widget _empty() {
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
      decoration: BoxDecoration(
        color: _tile,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const DlHeading('Nothing logged yet', fontSize: 24, color: _ink),
          const SizedBox(height: 6),
          Text(
            widget.isOwner
                ? 'Add the first upgrade and the build sheet fills itself in.'
                : 'This car has no upgrades on its build sheet.',
            style: const TextStyle(fontSize: 14.5, height: 1.4, color: _muted),
          ),
        ],
      ),
    );
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  void didUpdateWidget(covariant UpgradesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (!identical(oldWidget.mods, widget.mods)) _mods = widget.mods;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new, color: _ink, size: 20),
          onPressed: () => Navigator.pop(context),
        ),
        centerTitle: true,
        title: const Text(
          'Upgrades',
          style: TextStyle(
            color: _ink,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
        actions: [
          if (_mods.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.ios_share, color: _ink, size: 21),
              tooltip: 'Share build sheet',
              onPressed: _share,
            ),
        ],
      ),
      body: RefreshIndicator(
        color: _gold,
        onRefresh: _refresh,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            _buildSheet(),

            if (_mods.isEmpty)
              _empty()
            else ...[
              _groupingToggle(),
              if (_grouping == _Grouping.area)
                ..._byArea.map(_areaSection)
              else
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Column(
                    children: _byDate
                        .map((m) => _card(m, showArea: true))
                        .toList(),
                  ),
                ),
            ],

            _stillStock(),
          ],
        ),
      ),
      bottomNavigationBar: !widget.isOwner
          ? null
          : SafeArea(
              minimum: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: SizedBox(
                height: 56,
                child: ElevatedButton.icon(
                  onPressed: () => _openAdd(),
                  icon: const Icon(Icons.add, size: 21),
                  label: const FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      'Add upgrade',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _gold,
                    foregroundColor: _ink,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
              ),
            ),
    );
  }

  Widget _areaSection(MapEntry<String, List<dynamic>> entry) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            // The heading alone. The count that used to sit on the
            // right of it was counting the cards directly underneath
            // it, which anybody can see.
            child: DlHeading(
              entry.key,
              fontSize: 16,
              color: _ink,
              letterSpacing: 0.8,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          ...entry.value.map((m) => _card(m, showArea: false)),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}
