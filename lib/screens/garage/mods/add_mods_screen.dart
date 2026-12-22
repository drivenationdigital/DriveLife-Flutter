import 'package:drivelife/utils/image_decode.dart';
import 'dart:convert';
import 'dart:io';

import 'package:drivelife/api/garage_api.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/providers/user_provider.dart';
import 'package:drivelife/screens/garage/mods/upgrade_areas.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:drivelife/widgets/points/points_reward.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

/// Add or edit one upgrade.
///
/// WHAT CHANGED AND WHY
///
/// The area was a dropdown of twelve, and three of the twelve were not
/// areas of a car at all - Maintenance, Restoration, Sponsored Upgrade
/// sat in the same list as Brakes. Areas are now chips, nine of them
/// plus Other, and they are the same nine the build sheet counts. An
/// upgrade already filed under one of the old words keeps it, and
/// keeps it selectable while being edited: see UpgradeAreas.pickerFor.
///
/// Three things are asked for that were not before - power gained,
/// when it was fitted, and whether it came from the factory. All three
/// are optional and all three are what the build sheet is made of. An
/// upgrade with none of them still saves and still shows.
class AddModificationScreen extends StatefulWidget {
  final String garageId;
  final Map<String, dynamic>? mod; // For edit mode

  /// Which area chip to start on, when the screen was opened from an
  /// empty slot under Still stock.
  final String? initialArea;

  const AddModificationScreen({
    super.key,
    required this.garageId,
    this.mod,
    this.initialArea,
  });

  @override
  State<AddModificationScreen> createState() => _AddModificationScreenState();
}

class _AddModificationScreenState extends State<AddModificationScreen> {
  // ── Palette ────────────────────────────────────────────────────────────────

  static const Color _gold = Color(ThemeProvider.PRIMARY_COLOR_CODE);
  static const Color _ink = Color(0xFF101010);
  static const Color _tile = Color(0xFFF2F2F2);
  static const Color _line = Color(0xFFE2E2E2);
  static const Color _muted = Color(0xFF767676);
  static const Color _cream = Color(0xFFFBF7EF);

  // ── State ──────────────────────────────────────────────────────────────────

  File? _imageFile;
  String? _base64Image;
  String? _existingImageUrl;

  String? _area;
  final _titleCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _linkCtrl = TextEditingController();
  final _bhpCtrl = TextEditingController();

  DateTime? _fittedAt;
  bool _isFactory = false;

  bool _saving = false;
  bool _isUploading = false;
  double _uploadProgress = 0.0;
  String _uploadStatus = '';

  bool get _isEdit => widget.mod != null;

  bool get _hasPhoto =>
      _imageFile != null ||
      (_existingImageUrl != null && _existingImageUrl!.isNotEmpty);

  @override
  void initState() {
    super.initState();
    _load();
    _descCtrl.addListener(_onDescChanged);
  }

  @override
  void dispose() {
    _descCtrl.removeListener(_onDescChanged);
    _titleCtrl.dispose();
    _descCtrl.dispose();
    _linkCtrl.dispose();
    _bhpCtrl.dispose();
    super.dispose();
  }

  /// Only the counter depends on the description, but it has to be
  /// rebuilt on every keystroke, so this is the whole listener.
  void _onDescChanged() => setState(() {});

  void _load() {
    if (!_isEdit) {
      final wanted = widget.initialArea;

      if (wanted != null && UpgradeAreas.find(wanted) != null) {
        _area = UpgradeAreas.canonical(wanted);
      }

      return;
    }

    final m = widget.mod!;

    final stored = (m['mod_type'] ?? '').toString().trim();
    _area = stored.isEmpty ? null : UpgradeAreas.canonical(stored);

    _titleCtrl.text = (m['title'] ?? '').toString();
    _descCtrl.text = (m['description'] ?? '').toString();
    _linkCtrl.text = (m['product_link'] ?? '').toString();
    _existingImageUrl = (m['image'] ?? '').toString();

    if (_existingImageUrl!.isEmpty) _existingImageUrl = null;

    final bhp = m['bhp_gain'];
    if (bhp != null && bhp.toString().isNotEmpty) {
      _bhpCtrl.text = bhp.toString();
    }

    _fittedAt = DateTime.tryParse((m['fitted_at'] ?? '').toString());

    final factory = m['is_factory'];
    _isFactory = factory != null && factory.toString() != '0';
  }

  // ── Photo ──────────────────────────────────────────────────────────────────

  Future<void> _setImage(File file) async {
    final bytes = await file.readAsBytes();
    final b64 = base64Encode(bytes);

    final lower = file.path.toLowerCase();
    final mime = lower.endsWith('.png')
        ? 'image/png'
        : lower.endsWith('.webp')
        ? 'image/webp'
        : 'image/jpeg';

    if (!mounted) return;

    setState(() {
      _imageFile = file;
      _base64Image = 'data:$mime;base64,$b64';
    });
  }

  Future<void> _pickImage() async {
    final source = await _askSource();
    if (source == null) return;

    final picker = ImagePicker();
    final x = await picker.pickImage(source: source, imageQuality: 85);

    if (!mounted || x == null) return;

    await _setImage(File(x.path));
  }

  Future<ImageSource?> _askSource() {
    return showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: _line,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            const SizedBox(height: 8),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined, color: _ink),
              title: const Text('Choose from library'),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined, color: _ink),
              title: const Text('Take a photo'),
              onTap: () => Navigator.pop(context, ImageSource.camera),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  void _removeImage() {
    setState(() {
      _imageFile = null;
      _base64Image = null;
      _existingImageUrl = null;
    });
  }

  // ── Fitted date ────────────────────────────────────────────────────────────

  Future<void> _pickFitted() async {
    final now = DateTime.now();

    final picked = await showDatePicker(
      context: context,
      initialDate: _fittedAt ?? now,
      firstDate: DateTime(now.year - 40),
      // Not the future. An upgrade is something that happened.
      lastDate: now,
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: const ColorScheme.light(
            primary: _gold,
            onPrimary: Colors.white,
            onSurface: _ink,
          ),
        ),
        child: child!,
      ),
    );

    if (picked != null) setState(() => _fittedAt = picked);
  }

  // ── Saving ─────────────────────────────────────────────────────────────────

  void _toast(String msg) {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _onSave() async {
    if (_saving) return;

    if (_area == null || _area!.isEmpty) {
      _toast('Pick which area it belongs to');
      return;
    }

    if (_titleCtrl.text.trim().isEmpty) {
      _toast('Give the upgrade a name');
      return;
    }

    final user = Provider.of<UserProvider>(context, listen: false).user;

    if (user == null) {
      _toast('User not logged in');
      return;
    }

    final payload = <String, dynamic>{
      'garage_id': widget.garageId,
      'mod_type': _area,
      'mod_title': _titleCtrl.text.trim(),
      'mod_description': _descCtrl.text.trim(),
      'product_link': _linkCtrl.text.trim(),
      // Always sent, empty included: clearing the bhp box has to be
      // able to take the chip back off the card.
      'bhp_gain': _bhpCtrl.text.trim(),
      'fitted_at': _fittedAt == null
          ? ''
          : DateFormat('yyyy-MM-dd').format(_fittedAt!),
      'is_factory': _isFactory ? 1 : 0,
    };

    final uploading = _base64Image != null && _base64Image!.isNotEmpty;

    if (uploading) {
      payload['mod_image'] = _base64Image;
    } else if (_existingImageUrl != null && _existingImageUrl!.isNotEmpty) {
      payload['mod_image'] = _existingImageUrl;
    } else if (_isEdit && (widget.mod!['image'] ?? '').toString().isNotEmpty) {
      // Said explicitly, because sending nothing means "leave it
      // alone" and that is how Remove photo used to do nothing at all.
      payload['remove_image'] = 1;
    }

    setState(() {
      _saving = true;
      _isUploading = uploading;
      _uploadProgress = 0.0;
      _uploadStatus = uploading ? 'Getting the photo ready...' : '';
    });

    void progress(int current, int total, double percentage) {
      if (!mounted || !uploading) return;

      setState(() {
        _uploadProgress = percentage;
        _uploadStatus = 'Uploading ${current + 1} of $total';
      });
    }

    try {
      final dynamic res = _isEdit
          ? await GarageAPI.updateVehicleMod(
              payload,
              widget.mod!['id'].toString(),
              user.id.toString(),
              onUploadProgress: progress,
            )
          : await GarageAPI.addVehicleMod(
              payload,
              user.id.toString(),
              onUploadProgress: progress,
            );

      if (!mounted) return;

      final ok = res is Map && res['success'] == true;

      if (!ok) {
        throw Exception(
          res is Map && res['message'] != null
              ? res['message'].toString()
              : 'Could not save the upgrade',
        );
      }

      // What the server actually paid, not what the photo card
      // promised. 0 for a second photo on the same upgrade, and 0 past
      // the lifetime cap, and show() ignores a 0 - so there is no
      // condition here to keep in step with the rules.
      // No `is Map` guard: res has been one since the check above, and
      // the analyzer knows it.
      final earned = int.tryParse('${res['points_awarded'] ?? 0}') ?? 0;

      // The toast OR the reward, never both. They occupy the same
      // corner of the screen and the reward already says the save
      // worked by existing.
      if (earned <= 0) {
        _toast(_isEdit ? 'Upgrade updated' : 'Upgrade saved');
      } else {
        // Awaited, and before the pop. The overlay goes in the root
        // overlay so it would survive popping, but context would not:
        // showing after the pop means reading a dead element.
        await PointsReward.show(
          context,
          points: earned,
          reason: 'For the first photo on an upgrade',
        );

        if (!mounted) return;
      }

      Navigator.pop(context, _isEdit ? 'updated' : 'added');
    } catch (e) {
      if (!mounted) return;

      _toast(
        e is Exception
            ? e.toString().replaceFirst('Exception: ', '')
            : 'Could not save the upgrade',
      );
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _isUploading = false;
          _uploadProgress = 0.0;
          _uploadStatus = '';
        });
      }
    }
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete upgrade'),
        content: const Text(
          'This removes it from your build sheet, along with its photo. '
          'It cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    final user = Provider.of<UserProvider>(context, listen: false).user;

    if (user == null) {
      _toast('User not logged in');
      return;
    }

    setState(() => _saving = true);

    try {
      final res = await GarageAPI.deleteVehicleMod(
        widget.mod!['id'].toString(),
        user.id.toString(),
      );

      if (!mounted) return;

      // res?[...] and not a promoted res[...]: deleteVehicleMod is
      // typed Map<String, dynamic>?, and `is Map` tests the unrelated
      // Map<dynamic, dynamic>, so it does not promote.
      if (res?['success'] != true) {
        throw Exception('Could not delete the upgrade');
      }

      _toast('Upgrade deleted');
      Navigator.pop(context, 'deleted');
    } catch (e) {
      if (!mounted) return;

      _toast(
        e is Exception
            ? e.toString().replaceFirst('Exception: ', '')
            : 'Could not delete the upgrade',
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // ── Pieces ─────────────────────────────────────────────────────────────────

  Widget _section(String title, {Widget? trailing}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 26, 20, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(child: DlHeading(title, fontSize: 21, color: _ink)),
          if (trailing != null) trailing,
        ],
      ),
    );
  }

  Widget _label(String text, {Widget? trailing}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: const TextStyle(fontSize: 14, color: _muted),
            ),
          ),
          if (trailing != null) trailing,
        ],
      ),
    );
  }

  InputDecoration _field(String hint) {
    return InputDecoration(
      counterText: '',
      hintText: hint,
      hintStyle: const TextStyle(color: _muted, fontSize: 15),
      filled: true,
      fillColor: _tile,
      contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
    );
  }

  Widget _photoCard() {
    if (_hasPhoto) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Stack(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: SizedBox(
                width: double.infinity,
                height: 190,
                child: _imageFile != null
                    ? Image.file(_imageFile!, fit: BoxFit.cover)
                    : Image.network(
                        _existingImageUrl!,
                        // Decoded for no wider than the screen; the source can be far wider.
                        cacheWidth: decodeWidthFor(context),
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => Container(
                          color: _tile,
                          child: const Icon(
                            Icons.broken_image_outlined,
                            size: 36,
                            color: _muted,
                          ),
                        ),
                      ),
              ),
            ),
            Positioned(
              top: 10,
              right: 10,
              child: Row(
                children: [
                  _photoAction(Icons.edit_outlined, _pickImage, 'Change photo'),
                  const SizedBox(width: 8),
                  _photoAction(Icons.close, _removeImage, 'Remove photo'),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: GestureDetector(
        onTap: _pickImage,
        // Opaque: the card is a dashed outline over a tinted fill, and
        // a tap between its lines of text still means "add a photo".
        behavior: HitTestBehavior.opaque,
        child: CustomPaint(
          painter: const DashedBorder(colour: Color(0xFFCBB68A)),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 26, horizontal: 16),
            decoration: BoxDecoration(
              color: _cream,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: const BoxDecoration(
                    color: _ink,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.photo_camera_outlined,
                    color: _gold,
                    size: 25,
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Add a photo',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: _ink,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Show it off.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 14.5, color: _muted),
                ),
                const SizedBox(height: 8),
                const Text(
                  '+50 pts for your first photo',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF8A6D2F),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _photoAction(IconData icon, VoidCallback onTap, String tooltip) {
    return Material(
      color: Colors.black.withValues(alpha: 0.55),
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: Tooltip(
        message: tooltip,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: 36,
            height: 36,
            child: Icon(icon, size: 17, color: Colors.white),
          ),
        ),
      ),
    );
  }

  /// Which part of the car this upgrade touched.
  ///
  /// A dropdown, where this used to be eleven chips in a Wrap. The
  /// chips ran four rows deep on a 360pt screen and more than that at
  /// a large text size, which pushed the thing somebody actually came
  /// here to do - name the upgrade - below the fold. It is one choice
  /// from a fixed list, which is the shape a dropdown is for, and it
  /// now matches every other field on the form.
  ///
  /// THE ICONS STAY, AND NOT ONLY IN THE MENU
  ///
  /// They are what makes "Performance / ECU" and "Audio & tech"
  /// tellable apart without reading, and the closed field shows the
  /// chosen area's icon as well, so the answer still looks like a part
  /// of a car rather than a line of text. That is what
  /// [selectedItemBuilder] is for: without it the closed field would
  /// render the menu row, which is laid out for the width of the menu
  /// and overflows the field.
  Widget _areaPicker(List<UpgradeArea> areas) {
    // Never hand the field a value that is not on its list.
    // DropdownButtonFormField asserts on that rather than ignoring it,
    // and the one way in is a stored mod_type this app has retired -
    // exactly the row somebody is most likely to be editing.
    final current = areas.any((a) => a.label == _area) ? _area : null;

    return DropdownButtonFormField<String>(
      initialValue: current,
      isExpanded: true,
      dropdownColor: Colors.white,
      borderRadius: BorderRadius.circular(14),
      decoration: _field('Pick an area'),
      icon: const Icon(Icons.keyboard_arrow_down, color: _muted),
      selectedItemBuilder: (_) =>
          areas.map((area) => _areaRow(area, tight: true)).toList(),
      items: areas
          .map(
            (area) => DropdownMenuItem<String>(
              value: area.label,
              child: _areaRow(area),
            ),
          )
          .toList(),
      onChanged: (picked) => setState(() => _area = picked),
    );
  }

  /// One area, as a row of icon and name.
  ///
  /// [tight] is the closed field, where the row has to fit the width of
  /// the input and the long labels ellipsise. In the open menu there is
  /// room, and a label that wrapped to two lines there would be easier
  /// to read than one cut short.
  Widget _areaRow(UpgradeArea area, {bool tight = false}) {
    final text = Text(
      area.label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        fontSize: 15.5,
        fontWeight: FontWeight.w600,
        color: _ink,
      ),
    );

    return Row(
      mainAxisSize: tight ? MainAxisSize.max : MainAxisSize.min,
      children: [
        Icon(area.icon, size: 19, color: _gold),
        const SizedBox(width: 10),
        tight ? Expanded(child: text) : Flexible(child: text),
      ],
    );
  }

  Widget _factoryCard() {
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 14, 10, 14),
      decoration: BoxDecoration(
        color: _tile,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Factory option',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: _ink,
                  ),
                ),
                SizedBox(height: 3),
                Text(
                  'Specced from new, not fitted later',
                  style: TextStyle(fontSize: 13.5, color: _muted, height: 1.3),
                ),
              ],
            ),
          ),
          Switch(
            value: _isFactory,
            activeThumbColor: Colors.white,
            activeTrackColor: _ink,
            onChanged: (v) => setState(() => _isFactory = v),
          ),
        ],
      ),
    );
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final areas = UpgradeAreas.pickerFor(_isEdit ? _area : null);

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
        title: Text(
          _isEdit ? 'Edit upgrade' : 'Add upgrade',
          style: const TextStyle(
            color: _ink,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.only(top: 4, bottom: 28),
        children: [
          _photoCard(),

          if (_isUploading) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: _uploadProgress > 0 ? _uploadProgress : null,
                      minHeight: 5,
                      backgroundColor: _tile,
                      valueColor: const AlwaysStoppedAnimation<Color>(_gold),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _uploadStatus,
                    style: const TextStyle(fontSize: 12.5, color: _muted),
                  ),
                ],
              ),
            ),
          ],

          // ── Area ────────────────────────────────────────────────────
          _section('Which area?'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: _areaPicker(areas),
          ),

          // ── What ────────────────────────────────────────────────────
          _section('What did you fit?'),
          _label('Upgrade name'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: TextField(
              controller: _titleCtrl,
              textCapitalization: TextCapitalization.words,
              maxLength: 120,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              decoration: _field('e.g. Steeda H-Pipe'),
            ),
          ),

          _label(
            'Tell people about it',
            trailing: Text(
              '${_descCtrl.text.characters.length}/500',
              style: const TextStyle(fontSize: 13, color: _muted),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: TextField(
              controller: _descCtrl,
              maxLines: 4,
              maxLength: 500,
              textCapitalization: TextCapitalization.sentences,
              style: const TextStyle(fontSize: 15.5),
              decoration: _field(
                'Why you chose it, how it sounds, what changed',
              ),
            ),
          ),

          // ── The build sheet numbers ─────────────────────────────────
          _section('For the build sheet'),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
            child: Text(
              _isFactory
                  // Said here rather than buried by the toggle: a
                  // factory option is a spec, and a spec has no gain
                  // over the car it came on.
                  ? 'All optional. A factory option has no gain to claim '
                        'over the standard car.'
                  : 'All optional. Leave anything you are not sure of blank.',
              style: const TextStyle(fontSize: 14, color: _muted, height: 1.35),
            ),
          ),

          _label('Power gained'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                SizedBox(
                  width: 130,
                  child: TextField(
                    controller: _bhpCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      signed: true,
                    ),
                    inputFormatters: [
                      // Signed, because a decat or a lighter flywheel
                      // can read lower and still be the upgrade.
                      FilteringTextInputFormatter.allow(RegExp(r'^-?\d{0,4}')),
                    ],
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                    decoration: _field('0'),
                  ),
                ),
                const SizedBox(width: 12),
                const Text(
                  'bhp',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: _muted,
                  ),
                ),
              ],
            ),
          ),

          _label('When was it fitted?'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: GestureDetector(
              onTap: _pickFitted,
              child: Container(
                height: 58,
                padding: const EdgeInsets.symmetric(horizontal: 18),
                decoration: BoxDecoration(
                  color: _tile,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _fittedAt == null
                            ? 'Pick a month'
                            : DateFormat('MMMM yyyy').format(_fittedAt!),
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: _fittedAt == null ? _muted : _ink,
                        ),
                      ),
                    ),
                    if (_fittedAt != null)
                      GestureDetector(
                        onTap: () => setState(() => _fittedAt = null),
                        child: const Padding(
                          padding: EdgeInsets.only(right: 10),
                          child: Icon(Icons.close, size: 18, color: _muted),
                        ),
                      ),
                    const Icon(
                      Icons.calendar_today_outlined,
                      size: 19,
                      color: _ink,
                    ),
                  ],
                ),
              ),
            ),
          ),

          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
            child: _factoryCard(),
          ),

          _label('Where you got it (optional)'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: TextField(
              controller: _linkCtrl,
              keyboardType: TextInputType.url,
              style: const TextStyle(fontSize: 15.5),
              decoration: _field('https://'),
            ),
          ),

          if (_isEdit)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 22, 20, 0),
              child: TextButton.icon(
                onPressed: _saving ? null : _delete,
                icon: const Icon(Icons.delete_outline, size: 19),
                label: const Text(
                  'Delete upgrade',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFFC62828),
                  minimumSize: const Size(double.infinity, 48),
                ),
              ),
            ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: SizedBox(
          height: 56,
          child: ElevatedButton(
            onPressed: _saving ? null : _onSave,
            style: ElevatedButton.styleFrom(
              backgroundColor: _gold,
              disabledBackgroundColor: _gold.withValues(alpha: 0.5),
              foregroundColor: _ink,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            child: _saving
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: _ink,
                    ),
                  )
                : FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      _isEdit ? 'Save changes' : 'Save upgrade',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// A dashed outline for a card that is an invitation rather than a
/// thing: an empty photo slot, an area with nothing in it yet.
class DashedBorder extends CustomPainter {
  final Color colour;
  final double radius;

  const DashedBorder({this.colour = const Color(0xFFCFCFCF), this.radius = 18});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = colour;

    final outline = Path()
      ..addRRect(
        RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)),
      );

    const dash = 6.0;
    const gap = 5.0;

    for (final metric in outline.computeMetrics()) {
      var distance = 0.0;

      while (distance < metric.length) {
        final end = distance + dash < metric.length
            ? distance + dash
            : metric.length;

        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance = end + gap;
      }
    }
  }

  @override
  bool shouldRepaint(DashedBorder old) =>
      old.colour != colour || old.radius != radius;
}
