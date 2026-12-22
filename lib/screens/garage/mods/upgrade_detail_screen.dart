import 'package:drivelife/utils/image_decode.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/screens/garage/mods/add_mods_screen.dart';
import 'package:drivelife/screens/garage/mods/upgrade_areas.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:drivelife/utils/navigation_helper.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

/// Reading one upgrade off a mod row.
///
/// Static and public so the list that opens this screen and the screen
/// itself cannot disagree about what an upgrade is called or which
/// area it is in - the row and its page are the same two strings, and
/// they were two copies of this code before.
abstract final class UpgradeFacts {
  /// The canonical area. Never empty: an upgrade filed under nothing,
  /// or under a word the app has retired, is Other.
  static String area(dynamic mod) {
    final raw = (mod['mod_type'] ?? '').toString().trim();

    return raw.isEmpty ? UpgradeAreas.other.label : UpgradeAreas.canonical(raw);
  }

  /// What it is called, falling back to its area - an upgrade with no
  /// title is still a row somebody has to be able to read.
  static String title(dynamic mod) {
    final title = (mod['title'] ?? '').toString().trim();

    return title.isEmpty ? area(mod) : title;
  }

  static String text(dynamic mod, String key) =>
      (mod[key] ?? '').toString().trim();

  /// A factory option is not something the owner fitted.
  static bool isFactory(dynamic mod) {
    final raw = mod['is_factory'];

    if (raw is bool) return raw;
    if (raw is num) return raw != 0;

    return raw?.toString() == '1' || raw?.toString() == 'true';
  }

  static int? bhp(dynamic mod) {
    final raw = mod['bhp_gain'];

    if (raw == null) return null;
    if (raw is num) return raw.toInt();

    return int.tryParse(raw.toString().trim());
  }

  /// When it went on, falling back to when it was recorded.
  static DateTime? when(dynamic mod) {
    final fitted = DateTime.tryParse(text(mod, 'fitted_at'));

    if (fitted != null) return fitted;

    return DateTime.tryParse(text(mod, 'created_at'));
  }
}

/// One upgrade, full screen.
///
/// ── WHY A PAGE AND NOT A SHEET ──────────────────────────────────────
///
/// This was a bottom sheet, on the grounds that an upgrade is a look
/// rather than a journey. What that missed is the photograph. An
/// upgrade is a part somebody chose, paid for and fitted, and the
/// picture of it is the whole reason anybody taps the row - a sheet
/// gives it two hundred points of a screen with the list still showing
/// behind, which is a thumbnail with a caption.
///
/// Full bleed, the part fills the top of the phone and the words sit
/// under it, the same shape the vehicle page uses for a car. Back and
/// share float on the image rather than sitting in a bar above it.
///
/// Pops `true` when the upgrade was edited, so the list behind it
/// knows to reload rather than redrawing the row it was opened from.
class UpgradeDetailScreen extends StatefulWidget {
  final String garageId;

  /// The row as the garage API sends it.
  final Map<String, dynamic> mod;

  /// Whether the person looking owns the car. Only they get Edit.
  final bool isOwner;

  /// "Ford Mustang Mach 1". Empty hides the Fitted to card, which
  /// would otherwise say "Fitted to" and then nothing.
  final String vehicleName;

  /// The owner's handle, without the @. Optional: an upgrade opened
  /// from a screen that does not know whose car it is still reads.
  final String ownerHandle;

  /// What the Fitted to card does when tapped.
  ///
  /// Null means the card is not tappable and carries no chevron -
  /// opened from a screen that IS the car, there is nowhere for it to
  /// go, and a chevron that does nothing is worse than no chevron.
  final VoidCallback? onOpenVehicle;

  /// Whether this is being shown as a panel over the page behind it
  /// rather than as a pushed page of its own.
  ///
  /// Changes two things and nothing else: the top corners are rounded
  /// by whoever presents it, and the hero's buttons stop reserving
  /// room for a status bar that is not over them any more.
  final bool sheet;

  const UpgradeDetailScreen({
    super.key,
    required this.garageId,
    required this.mod,
    required this.isOwner,
    this.vehicleName = '',
    this.ownerHandle = '',
    this.onOpenVehicle,
    this.sheet = false,
  });

  /// Open an upgrade, the way that person should get it.
  ///
  /// A viewer gets a panel over a dark backdrop: they are reading one
  /// part on somebody else's build, and the car's page staying visible
  /// behind the scrim is what says so. Tapping the backdrop closes it,
  /// which a pushed page gives them no equivalent of.
  ///
  /// The owner gets a pushed page, because theirs is a page they work
  /// on - it carries Edit, and editing pushes a form on top. A form
  /// stacked on a sheet stacked on a tab is a stack nobody can see
  /// the bottom of.
  ///
  /// Returns true when something changed and the list behind should
  /// reload.
  static Future<bool?> open(
    BuildContext context, {
    required String garageId,
    required Map<String, dynamic> mod,
    required bool isOwner,
    String vehicleName = '',
    String ownerHandle = '',
    VoidCallback? onOpenVehicle,
  }) {
    if (isOwner) {
      return NavigationHelper.navigateTo<bool>(
        context,
        UpgradeDetailScreen(
          garageId: garageId,
          mod: mod,
          isOwner: true,
          vehicleName: vehicleName,
          ownerHandle: ownerHandle,
          onOpenVehicle: onOpenVehicle,
        ),
      );
    }

    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      // Below the status bar, so the clock and the signal bars stay on
      // the backdrop rather than on the panel's photograph.
      useSafeArea: true,
      // The panel draws its own white and its own rounded corners; the
      // sheet's default surface behind them would show as a square
      // shoulder either side of the photograph.
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.6),
      // Short of the full height, so a band of backdrop is left above
      // it. That band is both what says there is a page underneath and
      // the thing you tap to get back to it — padding the panel
      // instead left the gap looking the same and tapping it doing
      // nothing, because a transparent inset is still the panel.
      //
      // A fraction of the constraints the sheet is given, not of
      // MediaQuery's size: the screen's height is the wrong question
      // here, and asking it collapsed the panel to nothing wherever
      // the ambient MediaQuery carried no size.
      builder: (_) => FractionallySizedBox(
        heightFactor: 0.92,
        alignment: Alignment.bottomCenter,
        child: ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
          child: UpgradeDetailScreen(
            garageId: garageId,
            mod: mod,
            isOwner: false,
            vehicleName: vehicleName,
            ownerHandle: ownerHandle,
            onOpenVehicle: onOpenVehicle,
            sheet: true,
          ),
        ),
      ),
    );
  }

  @override
  State<UpgradeDetailScreen> createState() => _UpgradeDetailScreenState();
}

class _UpgradeDetailScreenState extends State<UpgradeDetailScreen> {
  static const Color _gold = Color(ThemeProvider.PRIMARY_COLOR_CODE);
  static const Color _ink = Color(0xFF101010);
  static const Color _muted = Color(0xFF767676);
  static const Color _line = Color(0xFFE8E8E8);
  static const Color _tile = Color(0xFFF2F2F2);

  /// The gold the app writes small type in. The button gold is a fill
  /// colour and is too light to read as words on white.
  static const Color _goldInk = Color(0xFF8A6D2F);

  /// How much of the phone the photograph takes.
  ///
  /// A share of the height rather than a fixed 320: the point of the
  /// page is the part, and on a tall phone a fixed hero leaves it
  /// stranded in the top third with white below.
  static const double _heroShare = 0.42;

  dynamic get _mod => widget.mod;

  Future<void> _edit() async {
    final result = await NavigationHelper.navigateTo(
      context,
      AddModificationScreen(
        garageId: widget.garageId,
        mod: Map<String, dynamic>.from(widget.mod),
      ),
    );

    if (result == null || !mounted) return;

    // Back to the list, which reloads. Staying would leave this page
    // showing the upgrade as it was before it was edited.
    Navigator.pop(context, true);
  }

  Future<void> _share() async {
    final title = UpgradeFacts.title(_mod);
    final name = widget.vehicleName.trim();

    final where = name.isEmpty
        ? 'on DriveLife'
        : 'fitted to $name on DriveLife';

    await SharePlus.instance.share(
      ShareParams(
        text:
            '$title\n$where\n'
            'https://app.mydrivelife.com/vehicle/${widget.garageId}?ref=share',
        subject: title,
      ),
    );
  }

  Future<void> _openLink(String link) async {
    final url = Uri.tryParse(link);

    if (url == null) return;
    if (!await canLaunchUrl(url)) return;

    await launchUrl(url, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    // Light status bar icons over the dark photograph, put back on the
    // way out so the white screens behind do not inherit them.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      child: Scaffold(
        backgroundColor: Colors.white,
        extendBodyBehindAppBar: true,
        body: ListView(padding: EdgeInsets.zero, children: [_hero(), _body()]),
      ),
    );
  }

  // ── The photograph ─────────────────────────────────────────────────────────

  Widget _hero() {
    final image = UpgradeFacts.text(_mod, 'image');
    final top = MediaQuery.of(context).padding.top;
    final height = MediaQuery.of(context).size.height * _heroShare;

    return SizedBox(
      height: height,
      child: Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: [
          if (image.isEmpty)
            _noPhoto()
          else
            CachedNetworkImage(
              imageUrl: image,
              // Decoded for no wider than the screen; the source can be far wider.
              memCacheWidth: decodeWidthFor(context),
              fit: BoxFit.cover,
              placeholder: (_, __) => const ColoredBox(color: _ink),
              errorWidget: (_, __, ___) => _noPhoto(),
            ),
          Positioned(
            // In a panel the status bar is over the backdrop, not over
            // this, so reserving room for it would push the buttons a
            // notch's worth down the photograph for no reason.
            top: widget.sheet ? 12 : top + 8,
            left: 16,
            right: 16,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                _HeroButton(
                  icon: Icons.arrow_back_ios_new_rounded,
                  tooltip: 'Back',
                  onTap: () => Navigator.pop(context),
                ),
                _HeroButton(
                  icon: Icons.ios_share_rounded,
                  tooltip: 'Share this upgrade',
                  onTap: _share,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// What the top of the page is when nobody has photographed the part.
  ///
  /// The area's own glyph on the page's black, which is the same mark
  /// the row in the list carries - so a photograph arriving later
  /// replaces something that already looked deliberate rather than
  /// filling a hole.
  Widget _noPhoto() {
    return ColoredBox(
      color: _ink,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              UpgradeAreas.iconFor(UpgradeFacts.area(_mod)),
              size: 46,
              color: _gold.withValues(alpha: 0.55),
            ),
            if (widget.isOwner) ...[
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: _edit,
                icon: const Icon(Icons.add_a_photo_outlined, size: 17),
                label: const Text(
                  'Add a photo',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.3)),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // ── The words ──────────────────────────────────────────────────────────────

  Widget _body() {
    final description = UpgradeFacts.text(_mod, 'description');
    final link = UpgradeFacts.text(_mod, 'product_link');
    final when = UpgradeFacts.when(_mod);
    final bhp = UpgradeFacts.bhp(_mod);
    final factory = UpgradeFacts.isFactory(_mod);

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _areaPill(),
          const SizedBox(height: 14),
          DlHeading(
            UpgradeFacts.title(_mod),
            fontSize: 29,
            fontWeight: FontWeight.w900,
            color: _ink,
            height: 1.05,
          ),
          if (widget.vehicleName.trim().isNotEmpty) ...[
            const SizedBox(height: 18),
            _fittedTo(),
          ],
          if (when != null || bhp != null || factory) ...[
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (when != null) _chip(DateFormat('MMM yyyy').format(when)),
                // A factory option is not a gain somebody made and must
                // not be shown as one.
                if (factory)
                  _chip('Factory option', accent: true)
                else if (bhp != null)
                  _chip(bhp >= 0 ? '+$bhp bhp' : '$bhp bhp', accent: true),
              ],
            ),
          ],
          if (description.isNotEmpty) ...[
            const SizedBox(height: 24),
            DlHeading('Details', fontSize: 17, color: _ink),
            const SizedBox(height: 10),
            Text(
              description,
              style: DlType.body(fontSize: 15.5, color: _ink, height: 1.45),
            ),
          ],
          if (link.isNotEmpty) ...[
            const SizedBox(height: 22),
            _action(
              Icons.open_in_new,
              'Open the product page',
              () => _openLink(link),
            ),
          ],
          if (widget.isOwner) ...[
            SizedBox(height: link.isEmpty ? 22 : 10),
            _action(Icons.edit_outlined, 'Edit this upgrade', _edit),
          ],
        ],
      ),
    );
  }

  /// "ENGINE", gold on black.
  Widget _areaPill() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
      decoration: BoxDecoration(
        color: _ink,
        borderRadius: BorderRadius.circular(999),
      ),
      child: DlHeading(
        UpgradeFacts.area(_mod),
        fontSize: 12.5,
        color: _gold,
        letterSpacing: 1,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  /// "Fitted to / Ford Mustang Mach 1 · @drivelife".
  ///
  /// The one thing on this page that is not about the part: an upgrade
  /// read from a stranger's feed is meaningless without the car it is
  /// on, and the handle is how you get from a part to the person who
  /// chose it.
  Widget _fittedTo() {
    final handle = widget.ownerHandle.trim().replaceAll('@', '');

    final line = handle.isEmpty
        ? widget.vehicleName.trim()
        : '${widget.vehicleName.trim()} · @$handle';

    final card = Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: _tile,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: _ink,
              borderRadius: BorderRadius.circular(13),
            ),
            child: const Icon(
              Icons.directions_car_filled_outlined,
              size: 22,
              color: _gold,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Fitted to',
                  style: DlType.body(fontSize: 13, color: _muted),
                ),
                const SizedBox(height: 2),
                Text(
                  line,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DlType.body(
                    fontSize: 15,
                    color: _ink,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          if (widget.onOpenVehicle != null) ...[
            const SizedBox(width: 6),
            const Icon(Icons.chevron_right, size: 20, color: Color(0xFF9A9A9A)),
          ],
        ],
      ),
    );

    if (widget.onOpenVehicle == null) return card;

    return InkWell(
      onTap: widget.onOpenVehicle,
      borderRadius: BorderRadius.circular(16),
      child: card,
    );
  }

  Widget _chip(String label, {bool accent = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      decoration: BoxDecoration(
        color: accent ? _gold.withValues(alpha: 0.12) : _tile,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: DlType.body(
          fontSize: 12.5,
          color: accent ? _goldInk : _muted,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _action(IconData icon, String label, VoidCallback onTap) {
    return SizedBox(
      width: double.infinity,
      height: 50,
      child: OutlinedButton.icon(
        onPressed: onTap,
        icon: Icon(icon, size: 18),
        label: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            label,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
        ),
        style: OutlinedButton.styleFrom(
          foregroundColor: _ink,
          side: const BorderSide(color: _line),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
    );
  }
}

/// A round button that floats on the photograph.
///
/// Its own copy rather than the vehicle page's, which is private to
/// that file. Same shape deliberately: back is back everywhere.
class _HeroButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _HeroButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.black.withValues(alpha: 0.45),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 40,
            height: 40,
            child: Icon(icon, size: 17, color: Colors.white),
          ),
        ),
      ),
    );
  }
}
