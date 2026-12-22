import 'package:drivelife/utils/image_decode.dart';
import 'package:drivelife/widgets/points/points_reward.dart';
import 'package:drivelife/widgets/garage/photo_matches_sheet.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:drivelife/api/cloudflare_images.dart';
import 'package:drivelife/models/vehicle_guess.dart';
import 'package:drivelife/api/garage_api.dart';
import 'package:drivelife/data/vehicle_makes.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/providers/user_provider.dart';
import 'package:drivelife/screens/media_picker/media_picker_screen.dart';
import 'package:drivelife/services/app_error_logger.dart';
import 'package:drivelife/services/media_compressor.dart';
import 'package:drivelife/services/upload_quality_prefs.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:flutter/material.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:provider/provider.dart';

/// The most photographs one vehicle can carry.
///
/// A real limit rather than a round number: on the add screen every
/// pick is held in memory as well as on disk until Save, and a phone
/// picking twenty 12-megapixel photographs is killed before it finishes
/// uploading them.
///
/// Top level, and public, because the detail screen enforces the same
/// ceiling when photographs are added AFTER a vehicle exists. It had no
/// cap at all before, so a vehicle could be taken past the limit from
/// there while the add screen was still saying twelve was the maximum.
const int kMaxVehicleGalleryPhotos = 12;

class AddVehicleScreen extends StatefulWidget {
  final Map<String, dynamic>? vehicle;

  const AddVehicleScreen({super.key, this.vehicle});

  @override
  State<AddVehicleScreen> createState() => _AddVehicleScreenState();
}

class _AddVehicleScreenState extends State<AddVehicleScreen> {
  final _formKey = GlobalKey<FormState>();

  File? _imageFile;

  /// Photographs chosen for the gallery and not yet uploaded.
  ///
  /// Held until Save, like the cover. Uploading as they are picked would
  /// mean cancelling an edit left them attached — and on a new vehicle
  /// there is no id to attach them to yet.
  final List<File> _galleryPicks = [];

  /// The photographs already on the vehicle, cover first, as the API
  /// returns them: { id, image, url, is_cover }. Only ever populated in
  /// edit mode.
  ///
  /// Mutable order. Dragging reorders this list and nothing else — the
  /// first entry is the cover, so moving one to the front IS making it
  /// the cover, and Save sends the order.
  List<Map<String, dynamic>> _existingGallery = [];

  /// Photographs removed, by their stored value — the token the server
  /// matches on, which works for the cover as well as a gallery row.
  final Set<String> _galleryRemovals = {};

  /// Whether the order has been dragged since the screen opened.
  ///
  /// Tracked so Save only sends an order when there is one to send. A
  /// reorder call is harmless but it rewrites the cover column, and a
  /// screen that was only opened to fix a typo should not touch it.
  bool _orderChanged = false;

  bool _savingGallery = false;

  /// True while picked photographs are being shrunk.
  ///
  /// The picker closes as soon as they are chosen, and the compression
  /// that used to happen inside ImagePicker now runs after it — so
  /// without this there is a silent pause where nothing appears to have
  /// happened, which reads as the pick having failed.
  bool _preparingPhotos = false;
  String? _base64Image;
  bool _lookingUp = false;

  /// Which half of the ADD flow is showing: 1 photographs, 2 the form.
  ///
  /// ── WHY PHOTOGRAPHS COME FIRST ──────────────────────────────────
  ///
  /// They are the only thing everybody adding a vehicle already has.
  /// The form used to lead with a registration, which is a UK plate
  /// queried against a UK database — so for an import, a project car, a
  /// track car or any dream car it was a shortcut that could only fail,
  /// sitting in the field the form told you filled in all the others.
  ///
  /// Photographs work for all of them, and they were going to be asked
  /// for anyway. Asking for them first turns the rest of the form into
  /// a correction rather than an exercise.
  ///
  /// Editing is unaffected and never sees this: the vehicle already
  /// exists and its photographs are already attached.
  int _step = 1;

  /// True while the photographs are being read.
  bool _scanning = false;

  /// Whether somebody got tired of waiting and pressed Skip.
  ///
  /// ── WHY THE ANSWER IS STILL USED ────────────────────────────────
  ///
  /// Skip is about the WAITING, not about the scan. The request is
  /// already in flight and already paid for, so throwing its answer
  /// away would make the button cost something — and the scan is
  /// usually right, which is the whole reason it is here.
  ///
  /// So a late answer still fills in whatever is still blank, under
  /// the banner that says where it came from. What it may not do is
  /// move the screen: somebody who skipped is already typing, and a
  /// form that rearranges itself under a cursor is worse than a slow
  /// one.
  ///
  /// Nothing is overwritten either way — [_applyGuess] only ever
  /// writes into an empty field, and only picks a make if none is
  /// chosen.
  bool _scanSkipped = false;

  /// How many photographs are ready to send, and whether the server is
  /// looking at them yet.
  ///
  /// Shown as real progress rather than a timed sequence of ticks. The
  /// upload is most of the wait and is the part that varies — a dozen
  /// photographs on a bad connection is a different experience from two
  /// on wifi, and a progress list that cannot tell them apart is a
  /// loading spinner with extra steps.
  int _scanUploaded = 0;
  bool _scanIdentifying = false;

  /// What the scan thinks the vehicle is. See [VehicleGuess].
  VehicleGuess _guess = VehicleGuess.none;

  /// The scan ran, finished, and came back with nothing.
  ///
  /// ── WHY THIS NEEDED A FLAG OF ITS OWN ───────────────────────────
  ///
  /// Because "no guess" and "no scan" drew identically: an empty form
  /// with nothing said. Somebody who waited through the scan and
  /// somebody who skipped it saw the same screen, so a scan that had
  /// quietly failed was indistinguishable from one that was never
  /// asked for - which is how this reached a user before it reached
  /// us.
  ///
  /// Distinct from `_guess.hasGuess` being false, which is also true
  /// before the scan has run at all.
  bool _scanFoundNothing = false;

  /// True while the performance figures are being looked up.
  ///
  /// ── WHY THEY ARE NOT PART OF THE SCAN ───────────────────────────
  ///
  /// Identifying a car and recalling its figures are two different
  /// jobs. The first needs the photographs; the second needs nothing
  /// but the name. Asking one call to do both meant the form waited on
  /// the slower half before it could show the faster one.
  ///
  /// So the form opens as soon as the car is named, three fields spin
  /// quietly in the corner, and the figures drop in while somebody is
  /// already typing. If they never arrive, three fields stay empty on
  /// a form that is otherwise complete and already usable.
  bool _statsLoading = false;

  /// True while the number plate is being read.
  ///
  /// ── WHY THE PLATE IS ITS OWN PASS ───────────────────────────────
  ///
  /// Not for the same reason as the figures. Those need no photograph
  /// at all; this needs a BIGGER one.
  ///
  /// The scan sends 1024px images, which is plenty for a badge and a
  /// body shape. A plate on a three-quarter shot is about six per cent
  /// of the frame — sixty pixels across for seven characters — and at
  /// that size it is a resolution problem rather than a reading one.
  /// Which is why a plate that is perfectly clear in the photograph
  /// came back empty.
  ///
  /// So it goes again, bigger, after the form is already usable.
  bool _plateLoading = false;

  /// How many photographs the scan reads.
  ///
  /// ── TWO, AND IT USED TO BE FOUR ─────────────────────────────────
  ///
  /// Four was argued from evidence: front, rear, side and interior
  /// each settle something the others do not. True, and not what
  /// somebody is weighing while a screen says "Scanning your vehicle"
  /// at them.
  ///
  /// Two is about half the upload and most of the answer. Make and
  /// model come off the first usable photograph nearly every time;
  /// what the other pair buys is the VARIANT, which is already allowed
  /// to come back empty and already lands in a field somebody can
  /// correct.
  ///
  /// Kept in step with DL_GARAGE_ID_MAX_IMAGES, which caps it again at
  /// the other end. This one is what stops the extra megabytes leaving
  /// the phone in the first place, which is where the wait actually
  /// is.
  static const int _scanPhotoLimit = 2;

  /// Cloudflare ids for the photographs this scan uploaded, keyed by
  /// the path of the file each came from.
  ///
  /// ── WHY IT IS KEYED BY FILE ────────────────────────────────────
  ///
  /// So the gallery save can tell which pictures are already on
  /// Cloudflare. It used to be a plain list, and _saveGallery
  /// uploaded every pick from scratch - so the two the scan had
  /// already sent went up a SECOND time, the vehicle got the second
  /// copies, and the first pair were left on the account with their
  /// dl_temp_images rows already deleted by the claim. Permanent
  /// orphans, made by the very step meant to prevent them.
  ///
  /// Sent with the vehicle so the server can release the rows, and
  /// read by _saveGallery so nothing is uploaded twice.
  ///
  /// Empty when the scan fell back to sending bytes, which stores
  /// nothing and so has nothing to release or reuse.
  final Map<String, String> _scanMediaIds = {};

  /// Whether the vehicle has been created.
  ///
  /// Once it has, the scan photographs belong to it and nothing on
  /// this screen may delete them - see _popsFreely and _leave.
  ///
  /// This is a flag rather than an empty map because _saveGallery
  /// still needs to read the map afterwards, to recognise the
  /// pictures it has already uploaded. Emptying it was the first
  /// attempt and it quietly undid the reuse: the save ran after the
  /// create, found nothing, and uploaded everything again.
  bool _vehicleCreated = false;

  /// How many photographs the plate pass reads.
  ///
  /// The plate is on one end of the car, so a second angle is often
  /// the difference between reading it and not. A third is usually the
  /// interior.
  static const int _platePhotoLimit = 2;

  /// The largest photograph worth sending uncompressed.
  ///
  /// Only reached when compression fails — see [_scanPhotos]. A modern
  /// phone's original is several megabytes and base64 adds a third, so
  /// two of them is a request many servers simply refuse. Better to
  /// send one photograph than to have the whole scan rejected.
  /// The largest UNCOMPRESSED photograph worth sending as it is.
  ///
  /// ── WHY THIS IS NOT 4MB ANY MORE ────────────────────────────────
  ///
  /// It was, and 4MB is a size the server will not accept - so the
  /// last-resort rung could hand over a photograph that was certain
  /// to come back 413. "Some bytes are better than none" is only
  /// true of bytes that arrive.
  ///
  /// This rung exists for the iOS case where both compressors fail:
  /// compressWithFile cannot place a .heic path, and compressWithList
  /// can fail on the same file. When that happens nothing downstream
  /// can shrink it either - _fitScanPayload uses the same encoder -
  /// so a photograph over this size is dropped, with a line in the
  /// report saying why, rather than sent to be refused.
  ///
  /// Matched to the whole-request budget: a single photograph that
  /// fills it is still sendable on its own.
  static const int _rawPhotoCeiling = _scanPayloadCeiling;

  /// The most RAW image bytes one scan may send, across all photos.
  ///
  /// ── WHY 640KB AND NOT A ROUND MEGABYTE ──────────────────────────
  ///
  /// Because the bytes are not what travels. identifyVehicle base64s
  /// each photograph into a JSON body, and base64 is four characters
  /// for every three bytes - so the request is a THIRD larger than
  /// the number counted here.
  ///
  /// A real failure: two photographs totalling 1,020,676 bytes came
  /// back `identify HTTP 413`. That is a 1.36MB request, and nginx
  /// refuses anything over 1MB by default. The error log recorded
  /// 1,020,676 and looked comfortably under the limit, which is
  /// exactly why it was confusing.
  ///
  /// 640KB of bytes is about 875KB on the wire, which leaves room for
  /// the JSON around it and still fits a default server. Raising the
  /// server's limit is the better fix and is not something the app
  /// can do.
  static const int _scanPayloadCeiling = 640 * 1024;

  /// Quality steps to try when a scan is over [_scanPayloadCeiling].
  ///
  /// Not a loop over arbitrary numbers: each step is a real
  /// compromise, and stopping at the first one that fits means a
  /// scan is only ever as degraded as it had to be.
  static const List<({int size, int quality})> _scanShrinkSteps = [
    (size: 1024, quality: 60),
    (size: 800, quality: 55),
    (size: 640, quality: 45),
  ];

  /// Car or motorbike. Chosen before the make, because it decides
  /// which list of makes is offered - see lib/data/vehicle_makes.dart.
  VehicleType _vehicleType = VehicleType.car;

  String _ownership = 'current';
  DateTime? _ownedFrom;
  DateTime? _ownedTo;

  String? _make;
  final _modelCtrl = TextEditingController();
  final _variantCtrl = TextEditingController();
  final _regCtrl = TextEditingController();
  final _colourCtrl = TextEditingController();

  /// Odometer reading, in miles.
  ///
  /// Not asked for on a dream car: it is somebody else's car and its
  /// mileage is not a fact about them.
  final _mileageCtrl = TextEditingController();

  /// Where the figure in [_mileageCtrl] came from: 'mot' when a plate
  /// lookup filled it in, 'owner' the moment a person touches it.
  String _mileageSource = 'owner';

  /// The day that reading was taken, when it is known - an MOT reading
  /// is a fact about a date in the past. Null means "today", which is
  /// what a number somebody has just typed is.
  String? _mileageDate;

  /// Year of manufacture.
  ///
  /// Its own field rather than something derived from the registration
  /// lookup, because most cars in a garage have no UK reg to look up —
  /// imports, project cars, and every dream car. The lookup prefills it
  /// where it can and the owner can always correct it.
  final _yearCtrl = TextEditingController();
  final _descCtrl = TextEditingController();

  final _bhpCtrl = TextEditingController();
  final _zero62Ctrl = TextEditingController();
  final _topSpeedCtrl = TextEditingController();

  /// Whether this vehicle can be found and tagged by its plate.
  ///
  /// ── ON BY DEFAULT ───────────────────────────────────────────────
  ///
  /// It shipped off, which made the whole photo-matching side of the
  /// app opt-in — and the people it is FOR are the ones least likely
  /// to go looking for a switch they have never heard of. Somebody
  /// adding a car to a car-spotting app is not surprised to be found
  /// in photographs of it.
  ///
  /// It is still a switch, on the same screen, one tap from off, and
  /// an edit loads whatever the vehicle already has — so nothing that
  /// exists is changed by this.
  bool _taggingEnabled = true;

  /// Whether this car's content reaches the make/model/category groups.
  ///
  /// Defaults to TRUE, unlike the tagging switch above it. Every vehicle
  /// already in the database is in its matching groups, so the default
  /// has to be the behaviour that already exists -- and a car added on a
  /// build that predates the server column must not read as opted out.
  bool _interestGroupsEnabled = true;

  bool _saving = false;

  // ADD: Upload progress tracking
  bool _isUploading = false;
  double _uploadProgress = 0.0;
  String _uploadStatus = '';

  bool get _isEditMode => widget.vehicle != null;

  /// Is the details form the thing on screen?
  ///
  /// Always, when editing. See [_step].
  bool get _onForm => _isEditMode || _step == 2;

  /// Whether the registration lookup is offered in the UI.
  ///
  /// ── DISCONNECTED, NOT DELETED ───────────────────────────────────
  ///
  /// The lookup still works and [GarageAPI.lookupVehicleByReg] is still
  /// wired to it — a plate that resolves resolves exactly, which no
  /// amount of looking at photographs can match. What it cannot do is
  /// be the way IN to the form, because it only answers for UK-plated
  /// road cars and the garage is full of vehicles that are not that.
  ///
  /// A getter rather than a const so the analyser does not read the
  /// code behind it as dead and the lookup stays compiled, reachable
  /// and one word away from coming back.
  bool get _regLookupInUi => false;
  String? _existingImageUrl;

  /// The registration this vehicle already had, uppercased.
  ///
  /// A car added without one, or with the wrong one, only becomes findable in
  /// other people's photos when the plate is put right — and that happens on
  /// an edit, which is exactly where nothing looked.
  String _originalReg = '';

  @override
  void initState() {
    super.initState();
    _loadVehicleData();
    _loadDreamAllowance();
  }

  /// How many dream cars are left, from the server.
  ///
  /// Starts permissive. If the check has not come back, or the request
  /// failed, the option stays enabled and the server refuses — which is
  /// the right way round: the endpoint is the limit, and this is only
  /// here so somebody does not fill in a whole form to be told no.
  int _dreamsLeft = 1;

  /// Shown in the greyed-out label. Comes from the server so it cannot
  /// disagree with DL_MAX_DREAM_CARS.
  int _dreamLimit = 5;

  /// Editing a vehicle that is ALREADY a dream car must not be blocked
  /// by the limit it is itself part of — otherwise saving a change to
  /// one of your five would flip it to Current.
  bool get _canAddDream =>
      _dreamsLeft > 0 || (_isEditMode && _ownership == 'dream_car');

  Future<void> _loadDreamAllowance() async {
    final allowance = await GarageAPI.dreamAllowance();
    if (!mounted || allowance == null) return;

    setState(() {
      _dreamsLeft = allowance.remaining;
      _dreamLimit = allowance.limit;
    });
  }

  @override
  void dispose() {
    _modelCtrl.dispose();
    _variantCtrl.dispose();
    _regCtrl.dispose();
    _colourCtrl.dispose();
    _mileageCtrl.dispose();
    _yearCtrl.dispose();
    _descCtrl.dispose();
    _bhpCtrl.dispose();
    _zero62Ctrl.dispose();
    _topSpeedCtrl.dispose();
    super.dispose();
  }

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

  Future<void> _pickDate({
    required bool isFrom,
    required ThemeProvider theme,
  }) async {
    // final initial = (isFrom ? _ownedFrom : _ownedTo) ?? DateTime.now();
    final initial = isFrom
        ? (_ownedFrom ?? DateTime.now())
        : (_ownedTo ??
              _ownedFrom ??
              DateTime.now()); // prefer _ownedFrom as fallback
    final picked = await showDatePicker(
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: ColorScheme.light(
            primary: theme.primaryColor,
            onPrimary: Colors.white,
            onSurface: Colors.black,
          ),
          textButtonTheme: TextButtonThemeData(
            style: TextButton.styleFrom(foregroundColor: theme.primaryColor),
          ),
        ),
        child: child!,
      ),
      context: context,
      initialDate: initial,
      firstDate: DateTime(1950),
      lastDate: DateTime.now().add(const Duration(days: 365 * 20)),
      helpText: isFrom ? 'Select Owned From Date' : 'Select Owned To Date',
      confirmText: 'Select Date',
      selectableDayPredicate: (d) {
        if (!isFrom && _ownedFrom != null) {
          return d.isAfter(_ownedFrom!) || d.isAtSameMomentAs(_ownedFrom!);
        }
        return true;
      },
    );
    if (!mounted) return;
    if (picked == null) return;

    setState(() {
      if (isFrom) {
        _ownedFrom = picked;
        if (_ownedTo != null && _ownedTo!.isBefore(picked)) _ownedTo = null;
      } else {
        _ownedTo = picked;
      }
    });
  }

  String _fmtDate(DateTime? d) {
    if (d == null) return 'Select date';
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '$day/$m/$y';
  }

  bool get _showOwnedTo => _ownership == 'past';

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

  DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  void _loadVehicleData() {
    if (!_isEditMode) return;

    final v = widget.vehicle!;

    setState(() {
      // Before the make: an old row has no type, and a bike added
      // before this existed would otherwise show its make missing from
      // a car-only dropdown.
      _vehicleType = VehicleType.fromStored(v['vehicle_type']);
      _make = v['make']?.toString();
      _modelCtrl.text = v['model']?.toString() ?? '';
      _variantCtrl.text = v['variant']?.toString() ?? '';
      _regCtrl.text = v['registration']?.toString() ?? '';
      _originalReg = _regCtrl.text.trim().toUpperCase();
      _colourCtrl.text = v['colour']?.toString() ?? '';
      // Zero is how an empty column comes back, and "0 miles" in the
      // box reads as a claim rather than as a blank.
      final mileage = int.tryParse('${v['mileage'] ?? ''}') ?? 0;
      _mileageCtrl.text = mileage > 0 ? '$mileage' : '';
      _mileageSource = '${v['mileage_source'] ?? 'owner'}';
      _mileageDate = v['mileage_date']?.toString();
      _yearCtrl.text = v['year']?.toString() ?? '';
      _descCtrl.text = v['short_description']?.toString() ?? '';

      _bhpCtrl.text = v['vehicle_bhp']?.toString() ?? '';
      _zero62Ctrl.text = v['vehicle_062']?.toString() ?? '';
      _topSpeedCtrl.text = v['vehicle_top_speed']?.toString() ?? '';

      final primaryCar = v['primary_car']?.toString();
      if (primaryCar == '1') {
        _ownership = 'current';
      } else if (primaryCar == '2') {
        _ownership = 'dream_car';
      } else {
        _ownership = 'past';
      }

      _taggingEnabled = (v['allow_tagging']?.toString() == '1');

      // Absent means the server has not been migrated yet, which is the
      // same thing as "in the groups" -- so only an explicit 0 is off.
      _interestGroupsEnabled = v['include_in_groups']?.toString() != '0';

      _ownedFrom = _parseDate(v['owned_since']);
      _ownedTo = _parseDate(v['owned_until']);

      _existingImageUrl = v['cover_photo']?.toString();
      _existingGallery = ((v['gallery'] as List?) ?? const [])
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();

      // An older API that still sends gallery without the cover in it.
      // Without this the editor would show the cover nowhere and Save
      // would reorder it out of existence.
      final cover = '${v['cover_photo'] ?? ''}'.trim();

      if (cover.isNotEmpty &&
          !_existingGallery.any((row) => row['is_cover'] == true)) {
        _existingGallery.insert(0, {
          'id': 0,
          'image': cover,
          'url': cover,
          'is_cover': true,
        });
      }
    });
  }

  DateTime? _parseDate(dynamic dateValue) {
    if (dateValue == null) return null;

    final dateStr = dateValue.toString().trim();
    if (dateStr.isEmpty) return null;

    try {
      if (dateStr.contains('T') || dateStr.contains('-')) {
        return DateTime.parse(dateStr);
      }

      if (dateStr.contains('/')) {
        final parts = dateStr.split('/');
        if (parts.length == 3) {
          return DateTime(
            int.parse(parts[2]),
            int.parse(parts[1]),
            int.parse(parts[0]),
          );
        }
      }
    } catch (e) {
      print('Error parsing date "$dateStr": $e');
    }

    return null;
  }

  void _onSave() async {
    FocusScope.of(context).unfocus(); // 👈 dismisses keyboard
    if (!_formKey.currentState!.validate()) return;
    if (_saving) return;

    if (_make == null || _make!.isEmpty) {
      _toast('Please select a vehicle make');
      return;
    }

    if (_modelCtrl.text.trim().isEmpty) {
      _toast('Please enter a vehicle model');
      return;
    }

    final isDream = _ownership == 'dream_car';

    if (!isDream) {
      if (_ownedFrom != null && _ownedTo != null) {
        final from = _dateOnly(_ownedFrom!);
        final to = _dateOnly(_ownedTo!);
        if (to.isBefore(from)) {
          _toast('Owned to date cannot be less than owned from date');
          return;
        }
      }

      // if (_ownership == 'past' && _ownedTo == null) {
      //   _toast('Please enter the date you owned the vehicle to');
      //   return;
      // }
    }

    if (!_isEditMode &&
        (_imageFile == null || _base64Image == null || _base64Image!.isEmpty)) {
      _toast('Add at least one photo');
      return;
    }

    final currentUser = Provider.of<UserProvider>(context, listen: false).user;

    if (currentUser == null) {
      _toast('User not logged in');
      return;
    }

    final payload = <String, dynamic>{
      'make': _make,
      'model': _modelCtrl.text.trim(),
      'variant': _variantCtrl.text.trim(),
      'registration': _regCtrl.text.trim(),
      'colour': _colourCtrl.text.trim(),
      // Sent even when empty, so clearing it clears it. The server treats
      // an absent key as "leave alone" and an empty one as "no year",
      // which only works if this is always present.
      'year': _yearCtrl.text.trim(),
      // Always present, for the same reason as year: the server reads
      // an absent key as "leave it alone" so an older app cannot wipe
      // a mileage, and an empty one as "clear it".
      'vehicle_type': _vehicleType.stored,
      'mileage': _mileageCtrl.text.trim(),
      'mileage_source': _mileageSource,
      if (_mileageDate != null && _mileageDate!.isNotEmpty)
        'mileage_date': _mileageDate,
      'ownedFrom': _ownedFrom?.toIso8601String() ?? '',
      'ownedTo': _ownedTo?.toIso8601String() ?? '',
      'primary_car': _ownership,
      'allow_tagging': _taggingEnabled ? 1 : 0,
      'include_in_groups': _interestGroupsEnabled ? 1 : 0,
      'vehicle_period': _ownership,
      'description': _descCtrl.text.trim(),
      'vehicle_bhp': int.tryParse(_bhpCtrl.text.trim()) ?? 0,
      'vehicle_062': double.tryParse(_zero62Ctrl.text.trim()) ?? 0,
      'vehicle_top_speed': double.tryParse(_topSpeedCtrl.text.trim()) ?? 0,
    };

    if (_base64Image != null && _base64Image!.isNotEmpty) {
      payload['cover_photo'] = _base64Image;
    } else if (_existingImageUrl != null && _existingImageUrl!.isNotEmpty) {
      payload['cover_photo'] = _existingImageUrl;
    }

    // ── RELEASE THE SCAN PHOTOGRAPHS ─────────────────────────────
    //
    // The server deletes their dl_temp_images rows, which is what
    // stops them being reaped an hour from now. The images stay -
    // they belong to this vehicle as of this request.
    //
    // Only on create. Editing an existing vehicle never scanned
    // anything into that table, so there is nothing to release.
    if (!_isEditMode && _scanMediaIds.isNotEmpty) {
      // All but the cover's. Releasing an id tells the server to keep
      // that image forever, and the cover goes up separately as bytes
      // - so claiming the scan's copy of it would keep a photograph
      // nothing points at. Left unclaimed, the temp reaper takes it.
      final coverPath = _imageFile?.path;

      final keep = _scanMediaIds.entries
          .where((e) => e.key != coverPath)
          .map((e) => e.value)
          .join(',');

      if (keep.isNotEmpty) payload['temp_media_ids'] = keep;
    }

    setState(() {
      _saving = true;
      _isUploading = true;
      _uploadProgress = 0.0;
      _uploadStatus = 'Preparing upload...';
    });

    try {
      final dynamic res;

      if (_isEditMode) {
        res = await GarageAPI.updateVehicle(
          widget.vehicle!['id'].toString(),
          payload,
          currentUser.id.toString(),
          onUploadProgress: (current, total, percentage) {
            if (mounted) {
              setState(() {
                _uploadProgress = percentage;
                _uploadStatus = 'Uploading ${current + 1}/$total chunks';
              });
            }
          },
        );
      } else {
        res = await GarageAPI.addVehicleToGarage(
          payload,
          currentUser.id.toString(),
          onUploadProgress: (current, total, percentage) {
            if (mounted) {
              setState(() {
                _uploadProgress = percentage;
                _uploadStatus = 'Uploading ${current + 1}/$total chunks';
              });
            }
          },
        );
      }

      if (!mounted) return;

      final success = (res is Map) ? (res['success'] == true) : false;
      if (!success) {
        throw Exception(
          _isEditMode ? 'Failed to update vehicle' : 'Failed to add vehicle',
        );
      }

      // ── THE VEHICLE EXISTS, SO NOTHING HERE IS TEMPORARY ───────
      //
      // Set the instant the create succeeds. Everything that deletes
      // scan photographs checks this first, so setting it is what
      // makes it impossible to delete the pictures of a car that has
      // just been added - the leave prompt has nothing to offer, and
      // the pop guard lets the screen close without asking.
      //
      // The server refuses as well: release only touches rows that
      // are still unclaimed, and creating the vehicle claimed them.
      // Two guards for one mistake, because that mistake destroys
      // somebody's photographs and cannot be undone.
      _vehicleCreated = true;

      _toast(
        _isEditMode
            ? 'Vehicle updated successfully'
            : 'Vehicle added successfully',
      );

      // On an edit the response carries no id — update_garage_by_id_v2
      // returns { message, success } and nothing else — so taking it
      // from `res` gave null, and the ternary's fallback was dead code
      // the analyser had already flagged. The id of the vehicle being
      // edited is the one it was opened with.
      //
      // This is what stopped gallery changes applying on Update, and it
      // also stopped PhotoMatchesSheet appearing after a registration
      // was corrected: both are guarded on this id being real.
      // An if, not a ternary. `widget.vehicle?['id']` in the true arm
      // makes the parser read `?[` as a second conditional rather than
      // as a null-aware index — "Conditions must have a static type of
      // 'bool'" pointing at a line with no condition on it.
      // The server has the last word on the dream-car limit, and says
      // so with a code rather than only a message. The greyed-out
      // option should normally prevent this, but the allowance can go
      // stale while the form is open, or on another device.
      if (res['code'] == 'dream_limit') {
        _toast('${res['message'] ?? 'You have reached the dream car limit.'}');
        return;
      }

      final dynamic vehicleId;

      var pointsAwarded = 0;

      if (_isEditMode) {
        vehicleId = (widget.vehicle as Map?)?['id'];
      } else {
        vehicleId = (res as Map?)?['id'];

        // What the server actually paid, not what the button promised.
        // It is 0 for anybody who has already had this rule, so the
        // reward only appears when points genuinely changed hands.
        pointsAwarded =
            int.tryParse('${(res as Map?)?['points_awarded']}') ?? 0;
      }

      // Photos of this plate may already be on the site — the scan records
      // every registration it reads, matched to a garage or not, so a car
      // added today can turn up in galleries uploaded months ago. Asked before
      // leaving, because this screen is the only moment the answer is a
      // surprise worth having.
      //
      // A new vehicle, or an edit that changed the registration — the plate
      // is the only thing that finds a car in somebody else's photos, so a
      // corrected one is a first look just as much as a new car is. An edit
      // that leaves the plate alone has been through this already.
      // The gallery goes up here, not when it was picked: a new
      // vehicle has no id to attach photographs to until this point,
      // and an edit that was cancelled should not have left any behind.
      // vehicleId already resolves both cases a few lines above:
      // the id the save returned for a new vehicle, and the one it
      // was opened with for an edit.
      final savedId = vehicleId == null ? '' : '$vehicleId';
      // _orderChanged belongs here. Without it a pure reorder — no
      // photographs added, none removed — did not count as gallery
      // work, so _saveGallery never ran and the new order was never
      // sent. It dragged on screen and then quietly did nothing, which
      // is exactly what "reorder is not working" looked like.
      final hasGalleryWork =
          _galleryPicks.isNotEmpty ||
          _galleryRemovals.isNotEmpty ||
          _orderChanged;

      if (hasGalleryWork) {
        if (savedId.isEmpty) {
          // Said out loud rather than skipped. Losing a batch of
          // photographs silently after Save is how this went unnoticed
          // the first time.
          _toast('Saved, but the photos could not be attached.');
        } else {
          setState(() => _savingGallery = true);
          await _saveGallery(savedId);
          if (!mounted) return;
          setState(() => _savingGallery = false);
        }
      }

      final regChanged =
          _regCtrl.text.trim().toUpperCase() != _originalReg &&
          _regCtrl.text.trim().isNotEmpty;

      if (!_isEditMode || regChanged) {
        final garageId = int.tryParse('$vehicleId') ?? 0;
        if (garageId > 0) {
          await PhotoMatchesSheet.show(context, garageId);
          if (!mounted) return;
        }
      }

      // Last, and awaited. Everything above can push a sheet or a
      // dialog of its own, and a reward that fires in the middle of
      // that either stacks on top of it or is dismissed with it.
      //
      // show() ignores a zero, so there is no condition here to keep in
      // step with the server's rules.
      await PointsReward.show(
        context,
        points: pointsAwarded,
        reason: 'For adding a vehicle to your garage',
      );

      if (!mounted) return;

      Navigator.pop(context, _isEditMode ? 'updated' : vehicleId);
    } catch (e) {
      if (!mounted) return;

      final msg = (e is Map && e['message'] != null)
          ? e['message'].toString()
          : (e is Exception
                ? e.toString().replaceFirst('Exception: ', '')
                : (_isEditMode
                      ? 'Failed to update vehicle'
                      : 'Failed to add vehicle'));

      _toast(msg);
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

  Widget _sectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 10),
      child: Text(
        title,
        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
      ),
    );
  }

  Widget _card({required Widget child}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFE9E9E9)),
        ),
        child: child,
      ),
    );
  }

  /// One of the three performance fields, with its own spinner.
  ///
  /// ── WHY THE SPINNER IS IN THE FIELD ─────────────────────────────
  ///
  /// Because that is where the answer is going to land, and it is the
  /// only honest way to say "this one is still coming" about three
  /// fields out of a dozen. A banner over the form would claim the
  /// whole thing was loading when everything else is already typed
  /// into, and nothing at all would make three empty boxes look like
  /// three boxes nobody is going to fill.
  ///
  /// It goes away the moment a field has something in it, including
  /// something typed — somebody who has answered is not waiting.
  InputDecoration _statsDec(String label, String hint) {
    final base = _dec(label, hint: hint);

    if (!_statsLoading) return base;

    return base.copyWith(
      suffixIcon: const Padding(
        padding: EdgeInsets.all(14),
        child: SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: Color(0xFFAE9159),
          ),
        ),
      ),
      suffixIconConstraints: const BoxConstraints(minWidth: 44, minHeight: 44),
    );
  }

  InputDecoration _dec(String label, {String? hint}) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      // Pin the label colour in ALL states — stops the purple flash
      labelStyle: TextStyle(
        color: Colors.grey.shade600,
        fontSize: 15,
        fontWeight: FontWeight.w500,
      ),
      floatingLabelStyle: TextStyle(
        color:
            Colors.grey.shade600, // ← same grey when floated (was theme purple)
        fontSize: 13,
        fontWeight: FontWeight.w500,
      ),
      hintStyle: TextStyle(color: Colors.grey.shade400),
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      // ... keep whatever else you already have in here
    );
  }

  Widget _divider() =>
      const Divider(height: 1, thickness: 1, color: Color(0xFFEFEFEF));

  /// Current, Past or Dream, as three buttons rather than a menu.
  ///
  /// A dropdown made somebody open a menu to find out what the three
  /// choices were, and then closed again over the answer. Three of
  /// anything fits on a row, and which one is on is readable without
  /// tapping.
  /// Car or motorbike, above the make dropdown it governs.
  Widget _typePicker(ThemeProvider theme) {
    Widget tile(VehicleType value, IconData icon) {
      final on = _vehicleType == value;

      return Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _chooseType(value),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
            decoration: BoxDecoration(
              color: on
                  ? theme.primaryColor.withValues(alpha: 0.10)
                  : Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: on ? theme.primaryColor : const Color(0xFFE2E2E2),
                width: on ? 1.6 : 1,
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 20,
                  color: on ? theme.primaryColor : const Color(0xFF6B6B6B),
                ),
                const SizedBox(width: 8),
                Text(
                  value.label,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: on ? FontWeight.w800 : FontWeight.w600,
                    color: const Color(0xFF101010),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      child: Row(
        children: [
          tile(VehicleType.car, Icons.directions_car_filled_rounded),
          const SizedBox(width: 10),
          tile(VehicleType.bike, Icons.two_wheeler_rounded),
        ],
      ),
    );
  }

  /// Switch between car and bike, keeping the make if it is on both
  /// lists and clearing it if it is not.
  ///
  /// Clearing rather than keeping: a DropdownButtonFormField whose
  /// value is absent from its items throws, and silently leaving
  /// "Vauxhall" selected under Motorbike would be worse anyway.
  void _chooseType(VehicleType value) {
    if (_vehicleType == value) return;

    setState(() {
      _vehicleType = value;

      if (_make != null && !makesFor(value).contains(_make)) {
        _make = null;
      }
    });
  }

  /// Put the type where the chosen make can actually be found.
  ///
  /// For after a scan or a plate lookup, which pick a make from
  /// [kAllMakes] before anybody has said what kind of thing it is. A
  /// make on BOTH lists - BMW, Honda, Triumph - leaves the type alone,
  /// because the make says nothing about it and whatever the scan or
  /// the person already chose is the better guess.
  void _settleType() {
    final make = _make;

    if (make == null || makesFor(_vehicleType).contains(make)) return;

    _vehicleType = kBikeMakes.contains(make)
        ? VehicleType.bike
        : VehicleType.car;
  }

  Widget _ownershipPicker(ThemeProvider theme) {
    Widget tile(String value, IconData icon, String label) {
      final on = _ownership == value;

      // Dream is still shown when the allowance is used up, and says
      // why when it is tapped. Taking the option away would only
      // raise the question of where it went.
      final allowed = value != 'dream_car' || _canAddDream;

      final accent = !allowed
          ? Colors.grey.shade400
          : (on ? theme.primaryColor : const Color(0xFF6B6B6B));

      return Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            if (!allowed) {
              _toast('$_dreamLimit dream vehicles is the limit.');
              return;
            }

            setState(() {
              _ownership = value;
              if (_ownership != 'past') _ownedTo = null;
            });
          },
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
            decoration: BoxDecoration(
              color: on
                  ? theme.primaryColor.withValues(alpha: 0.10)
                  : Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: on ? theme.primaryColor : const Color(0xFFE2E2E2),
                width: on ? 1.6 : 1,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 21, color: accent),
                const SizedBox(height: 6),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: on ? FontWeight.w800 : FontWeight.w600,
                      color: !allowed
                          ? Colors.grey.shade400
                          : const Color(0xFF101010),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      child: Row(
        children: [
          tile('current', Icons.directions_car_filled_rounded, 'Current'),
          const SizedBox(width: 10),
          tile('past', Icons.history_rounded, 'Past'),
          const SizedBox(width: 10),
          tile('dream_car', Icons.auto_awesome_rounded, 'Dream'),
        ],
      ),
    );
  }

  /// Dropdowns get the field decoration's own padding rather than a wrapper of
  /// their own, so their caret lines up with the rows above and below.
  static const Widget _caret = Icon(
    Icons.keyboard_arrow_down_rounded,
    size: 22,
    color: Color(0xFF9A9A9A),
  );

  /// A date row built to read like the text fields around it: small grey label,
  /// value beneath, same 14px inset.
  Widget _dateRow({
    required String label,
    required DateTime? date,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _fmtDate(date),
                    style: TextStyle(
                      fontSize: 16,
                      color: date == null
                          ? Colors.grey.shade500
                          : Colors.black87,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.calendar_today_outlined,
              size: 18,
              color: Colors.grey.shade500,
            ),
          ],
        ),
      ),
    );
  }

  /// Whether to offer the registration lookup at all.
  ///
  /// It queries a UK vehicle database off a UK plate, so for anyone
  /// outside Britain it is a button that can only ever fail. Worse than
  /// useless: it is the field the form leads with and the one it tells
  /// you fills in all the others.
  ///
  /// Hidden only when we POSITIVELY know they are elsewhere. An account
  /// with no location fix yet has an empty country, and most of them are
  /// British — taking the shortcut away from a UK user on a maybe is the
  /// worse mistake of the two.
  ///
  /// GB covers Ireland too: dl_country_from_coords() puts IE in the GB
  /// region, and Irish plates are in the same database.
  bool get _canLookUpReg {
    final country = Provider.of<UserProvider>(
      context,
      listen: false,
    ).user?.lastLocation?.country.trim().toUpperCase();

    return country == null || country.isEmpty || country == 'GB';
  }

  Widget _autoFillButton() {
    const gold = Color(0xFFC4A062);

    return Tooltip(
      message: 'Auto fill from registration',
      child: Material(
        color: gold.withValues(alpha: 0.12),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _lookingUp ? null : _handleRegLookup,
          child: SizedBox(
            width: 36,
            height: 36,
            child: _lookingUp
                ? CircularProgressIndicator(
                    padding: EdgeInsets.all(14),
                    strokeWidth: 2,
                    color: gold,
                  )
                // A magnifying glass, not a wand. It looks the
                // registration up against a vehicle database — that is
                // a search, and a wand suggested something magical and
                // unspecified was about to happen to the form.
                : const Icon(Icons.search_rounded, size: 20, color: gold),
          ),
        ),
      ),
    );
  }

  /// Add photographs to the gallery.
  ///
  /// Capped, and the cap is a real one rather than a round number: every
  /// picked file is held in memory as well as on disk until Save, and a
  /// phone picking twenty 12-megapixel photographs will be killed before
  /// it finishes uploading them.
  static const int _maxGallery = kMaxVehicleGalleryPhotos;

  /// Shrinks picked photographs before they are held or uploaded.
  ///
  /// ── WHY THIS IS NOT OPTIONAL ───────────────────────────────────
  ///
  /// ImagePicker used to do it on the way out, via maxWidth/maxHeight
  /// and imageQuality. MediaPickerScreen deliberately does not: it
  /// hands back the ORIGINAL file so nothing is re-encoded for someone
  /// who only wanted to look at it. Twelve untouched 12-megapixel
  /// photographs is the better part of a hundred megabytes, held in
  /// memory until Save and then pushed up a phone uplink.
  ///
  /// So the resize moves here, to the compressor the rest of the app
  /// already uses — which also respects the user's upload quality
  /// setting rather than hard-coding 88.
  ///
  /// A failure keeps the original: a photograph that is too large is a
  /// slow upload, but one that is dropped is gone.
  Future<List<File>> _prepareForUpload(List<File> files) async {
    if (files.isEmpty) return const [];

    final quality = await UploadQualityPrefs.current();
    final out = <File>[];

    for (final file in files) {
      try {
        final prepared = await MediaCompressor.compressImage(
          file,
          quality: quality,
        );
        out.add(prepared.file);
      } catch (e) {
        debugPrint('[AddVehicle] compress failed for ${file.path}: $e');
        out.add(file);
      }
    }

    return out;
  }

  Future<void> _pickGalleryImages() async {
    final room = _maxGallery - _galleryCount;

    if (room <= 0) {
      _toast('That is the most photos a vehicle can have.');
      return;
    }

    final picked = await MediaPickerScreen.open(
      context,
      // ── THE TOTAL, AND WHAT IS ALREADY HELD ────────────────────
      //
      // Not `room`. Handed the remainder, the picker reports it as
      // the limit — "you can choose up to 3" on a vehicle that takes
      // twelve — because it cannot tell a cap from a remainder. It
      // enforces the first and displays the second.
      maxSelection: _maxGallery,
      alreadySelected: _galleryCount,
      confirmLabel: 'Add',
      title: 'Vehicle photos',
      // A vehicle gallery is photographs. There is nowhere for a clip
      // to play, and the upload path writes Cloudflare Images.
      allowVideo: false,
    );

    if (picked == null || picked.isEmpty || !mounted) return;

    setState(() => _preparingPhotos = true);

    final List<File> files;
    try {
      files = await _prepareForUpload(
        picked.take(room).map((item) => item.file).toList(),
      );
    } finally {
      // Cleared in a finally so a throw cannot strand the screen
      // showing "Preparing…" with no way back.
      if (mounted) setState(() => _preparingPhotos = false);
    }

    if (files.isEmpty || !mounted) return;

    setState(() => _galleryPicks.addAll(files));

    // On a new vehicle the first photograph is also the cover, and the
    // cover travels in the create payload rather than through the
    // gallery endpoints — those need a garage id, which a vehicle being
    // created has not got until Save returns one.
    //
    // So the first pick fills the slot the separate Vehicle Image
    // picker used to. One picker, and first is the cover everywhere.
    if (!_isEditMode && _imageFile == null && files.isNotEmpty) {
      await _setImage(files.first);
    }

    if (picked.length > room) {
      _toast('Added $room — that is the most a vehicle can have.');
    }
  }

  /// The photographs still on the vehicle, in order, after removals.
  List<Map<String, dynamic>> get _keptGallery => _existingGallery
      .where((row) => !_galleryRemovals.contains('${row['image']}'))
      .toList();

  /// How many photographs the vehicle will have once Save has run.
  int get _galleryCount => _keptGallery.length + _galleryPicks.length;

  /// Upload and attach whatever is pending. Called after the vehicle has
  /// an id, which on a new vehicle is only true once it has been saved.
  /// Apply every photograph change, in the order that keeps the
  /// vehicle consistent at each step.
  ///
  /// Removals, then additions, then the order. Doing the order last
  /// matters: it names every photograph the vehicle should have, so it
  /// has to run after the set has stopped changing — otherwise it would
  /// name one that was about to be deleted, or miss one about to arrive.
  /// Read the vehicle out of the photographs.
  ///
  /// ── NOTHING IS UPLOADED HERE ────────────────────────────────────
  ///
  /// This used to put the photographs on Cloudflare so the server could
  /// fetch them, which meant images existed before the vehicle did.
  /// Abandoning the flow left them orphaned, going back showed a
  /// photograph that had already been sent as new, and the bookkeeping
  /// to avoid sending it twice was a cache keyed on a temp file path.
  ///
  /// All of that was the price of a URL. The bytes go straight to our
  /// own endpoint instead, get read, and are dropped — so a scan leaves
  /// no trace and Save uploads exactly once, as it always did.
  /// Shrinks a scan until the request will be accepted.
  ///
  /// ── WHY THIS IS SEPARATE FROM THE COMPRESSION ABOVE ─────────────
  ///
  /// That loop asks "can I get usable bytes out of this photograph".
  /// This asks "will the server take all of them at once", and the
  /// answers are independent: two photographs that each compressed
  /// perfectly well can still add up to a request that is refused
  /// before a byte of it is read.
  ///
  /// Steps down through [_scanShrinkSteps] and stops at the first
  /// size that fits, so a scan is only ever as degraded as it had to
  /// be. If even the smallest step is too big, the last photograph
  /// is dropped rather than the request failing: one photograph
  /// identifies a car most of the time, and nothing identifies it
  /// none of the time.
  ///
  /// Mutates [photos] and records what it did in [attempts], which
  /// is what the failure report sends.
  Future<void> _fitScanPayload(
    List<({String key, Uint8List bytes})> photos,
    List<Map<String, Object>> attempts,
  ) async {
    int total() => photos.fold(0, (sum, p) => sum + p.bytes.length);

    if (photos.isEmpty || total() <= _scanPayloadCeiling) return;

    final before = total();

    for (final step in _scanShrinkSteps) {
      for (var i = 0; i < photos.length; i++) {
        try {
          final smaller = await FlutterImageCompress.compressWithList(
            photos[i].bytes,
            minWidth: step.size,
            minHeight: step.size,
            quality: step.quality,
          );

          // Only when it actually helped. A re-encode can come back
          // LARGER than it went in, and keeping that would make the
          // next step start from a worse place.
          if (smaller.isNotEmpty && smaller.length < photos[i].bytes.length) {
            photos[i] = (key: photos[i].key, bytes: smaller);
          }
        } catch (e) {
          debugPrint('[AddVehicle] shrink to ${step.size} failed: $e');
        }
      }

      if (total() <= _scanPayloadCeiling) break;
    }

    // Still too big. Better one photograph than a refused request.
    while (photos.length > 1 && total() > _scanPayloadCeiling) {
      photos.removeLast();
    }

    // ── AND IF ONE PHOTOGRAPH IS STILL TOO BIG ──────────────────
    //
    // Then it is one the encoder cannot touch - a HEIC that neither
    // compressor would open, which is why it arrived raw. Shrinking
    // it here uses that same encoder, so there is nothing further to
    // try.
    //
    // Dropped rather than sent. A request that is certain to be
    // refused tells the person nothing except that it failed, and
    // the empty-handed path below at least says what happened to
    // each photograph.
    if (photos.length == 1 && photos.first.bytes.length > _scanPayloadCeiling) {
      debugPrint(
        '[AddVehicle] one photo is ${photos.first.bytes.length} bytes and '
        'will not compress - dropping it rather than being refused',
      );

      photos.clear();
    }

    attempts.add({
      'shrunk_from': before,
      'shrunk_to': total(),
      'kept': photos.length,
    });

    debugPrint(
      '[AddVehicle] scan payload $before -> ${total()} bytes '
      'across ${photos.length} photo(s)',
    );
  }

  Future<void> _scanPhotos() async {
    if (_galleryPicks.isEmpty) return;

    setState(() {
      _scanning = true;
      _scanUploaded = 0;
      _scanIdentifying = false;

      // Per scan, not per screen. Going back a step and scanning again
      // is a fresh wait, and it deserves a Skip button that works.
      _scanSkipped = false;
    });

    // Paired with the file each came from, so an upload can be
    // looked up by path later - see _scanMediaIds. A plain list of
    // bytes loses that the moment one fails to compress and the
    // indexes stop lining up.
    final photos = <({String key, Uint8List bytes})>[];

    /// What happened to each photograph, for the failure report.
    final attempts = <Map<String, Object>>[];

    for (final file in _galleryPicks.take(_scanPhotoLimit)) {
      Uint8List? bytes;

      try {
        // Shrunk for the trip. The server reduces to 1024 before it
        // sends anything on, so a full-size phone photograph would be
        // megabytes of request body thrown away on arrival.
        bytes = await FlutterImageCompress.compressWithFile(
          file.path,
          minWidth: 1024,
          minHeight: 1024,
          quality: 80,
        );
      } catch (e) {
        debugPrint('[AddVehicle] compress failed for ${file.path}: $e');
      }

      // ── THREE WAYS, BECAUSE THE FIRST TWO BOTH FAIL ─────────────
      //
      // This used to be compressWithFile, then the raw file if it was
      // under a ceiling, then nothing. Both halves of that could fail
      // on the same photograph, and when they did the photograph was
      // dropped in silence: the progress row still counted it, the
      // scan posted an empty list, and identifyVehicle returned
      // without making a request at all. The screen went straight to
      // an empty form with no delay and nothing said why.
      //
      // That is precisely the report from the field - works on
      // Android, instant and empty on iOS - so the path now has a
      // middle rung that does not share a failure mode with either
      // neighbour.
      //
      //   1. compressWithFile  - cheapest, but reads the PATH, and an
      //                          extension it cannot place (.heic, a
      //                          cache file with no extension at all)
      //                          makes it return null or throw.
      //   2. compressWithList  - same encoder, handed BYTES. Nothing
      //                          about the path can reach it, and the
      //                          result is small, so the ceiling
      //                          below never applies to it.
      //   3. the raw bytes     - last resort, and only when small
      //                          enough that two of them will not have
      //                          the request refused for size.
      Uint8List? original;

      if (bytes == null) {
        try {
          original = await file.readAsBytes();
        } catch (e) {
          debugPrint('[AddVehicle] could not read ${file.path}: $e');
        }
      }

      if (bytes == null && original != null) {
        try {
          final shrunk = await FlutterImageCompress.compressWithList(
            original,
            minWidth: 1024,
            minHeight: 1024,
            quality: 80,
          );

          // Non-nullable, unlike compressWithFile - so a failure here
          // is an EMPTY list, not a null. Left as it came, that empty
          // list would satisfy the null check below, skip the raw
          // fallback, and then be dropped by the isNotEmpty test at
          // the bottom: the same silent loss this whole path exists
          // to stop, one rung further down.
          if (shrunk.isNotEmpty) bytes = shrunk;
        } catch (e) {
          debugPrint('[AddVehicle] compressWithList failed: $e');
        }
      }

      if (bytes == null && original != null) {
        if (original.length <= _rawPhotoCeiling) {
          bytes = original;
        } else {
          debugPrint(
            '[AddVehicle] ${file.path} is ${original.length} bytes and '
            'would not compress — too large to send as it is',
          );
        }
      }

      // What each photograph did, for the report below. Sizes and
      // extensions only: nothing here identifies the car or the owner.
      final dot = file.path.lastIndexOf('.');

      attempts.add({
        'ext': dot < 0 ? '' : file.path.substring(dot + 1).toLowerCase(),
        'raw': original?.length ?? -1,
        'sent': bytes?.length ?? 0,
      });

      if (bytes != null && bytes.isNotEmpty) {
        photos.add((key: file.path, bytes: bytes));
      }

      if (mounted) setState(() => _scanUploaded++);
    }

    // ── AND NOW MAKE IT FIT ──────────────────────────────────────
    //
    // Everything above is about getting SOMETHING out of each
    // photograph. The whole-request budget used to be applied here
    // too - and it is now applied only on the fallback path, because
    // Cloudflare takes up to 10MB and shrinking a photograph before
    // sending it there degrades what the scan sees for nothing.
    //
    // See the call in the fallback branch below.

    if (photos.isEmpty) {
      debugPrint(
        '[AddVehicle] no photographs could be prepared from '
        '${_galleryPicks.length} picked — nothing to scan',
      );

      // ── REPORTED, NOT JUST PRINTED ────────────────────────────────
      //
      // A debugPrint is only ever read by somebody holding the phone
      // in Xcode. This one was reported by a user, on a device nobody
      // here can attach to, and without this the only way to find out
      // would be to ask them to reproduce it for us.
      //
      // AppLogger carries the platform and app version on its own, so
      // "iOS only" shows up without anybody having to notice it.
      unawaited(
        AppLogger.logError(
          error: 'vehicle scan prepared no photographs',
          context: 'add_vehicle.scan',
          meta: {'picked': _galleryPicks.length, 'attempts': attempts},
        ),
      );
    }

    if (mounted) setState(() => _scanIdentifying = true);

    // ── CLOUDFLARE FIRST, BYTES AS THE FALLBACK ──────────────────
    //
    // Uploading to Cloudflare and sending ids is the path with no
    // size limit on it: nothing about the photographs touches our
    // web server's body limit, which is where the 413s came from.
    //
    // The old path is kept, not deleted, and runs when an upload
    // fails - a flaky connection on the Cloudflare leg should cost a
    // slower scan, not no scan. Both ask the same endpoint the same
    // question.
    final mediaIds = await GarageAPI.uploadScanPhotos(photos);

    // Held so creating the vehicle can release them. An add that is
    // abandoned sends nothing, which is the point: the server
    // expires them on its own - see temp-images.php.
    _scanMediaIds
      ..clear()
      ..addAll(mediaIds);

    if (mediaIds.isEmpty) {
      // Falling back to sending the bytes, which is the path with a
      // size limit on it - so now the budget applies. Two photos that
      // each compressed fine can still add up to more than the server
      // will accept, and it answers 413 without reading any of it.
      await _fitScanPayload(photos, attempts);
    }

    final guess = mediaIds.isEmpty
        // Only the bytes are needed here; the keys existed to match
        // uploads to files, and there are no uploads.
        ? await GarageAPI.identifyVehicle([
            for (final photo in photos) photo.bytes,
          ])
        : await GarageAPI.identifyVehicleFromMedia(mediaIds.values.toList());

    if (!mounted) return;

    setState(() {
      _guess = guess;
      _applyGuess(guess);
      _scanning = false;

      // Only when the scan actually ran to the end. A skipped scan
      // found nothing because nobody waited for it, which is not a
      // failure and must not be reported to anybody as one.
      _scanFoundNothing = !_scanSkipped && !guess.hasGuess;

      // The one thing a skipped scan does not get to do. See
      // [_scanSkipped]: the form is already open and being typed into.
      if (!_scanSkipped) _step = 2;
    });

    // Deliberately after the form is on screen, and deliberately not
    // awaited by anything the screen draws. Both run at once: neither
    // needs the other's answer, and run in sequence the second would
    // land a long way after the first.
    unawaited(_loadStats(guess));
    unawaited(_loadPlate());
  }

  /// Reads the plate from bigger copies of the same photographs.
  ///
  /// Re-compressed rather than kept: holding full-size bytes for two
  /// photographs through a whole scan is megabytes of memory on a
  /// phone, for something only needed if the field is still empty.
  Future<void> _loadPlate() async {
    if (_regCtrl.text.trim().isNotEmpty) return;
    if (_galleryPicks.isEmpty) return;

    setState(() => _plateLoading = true);

    final photos = <Uint8List>[];

    for (final file in _galleryPicks.take(_platePhotoLimit)) {
      Uint8List? bytes;

      try {
        bytes = await FlutterImageCompress.compressWithFile(
          file.path,
          // Bigger than the scan's 1024, which is the entire point.
          minWidth: 1800,
          minHeight: 1800,
          quality: 90,
        );
      } catch (e) {
        debugPrint('[AddVehicle] plate compress failed for ${file.path}: $e');
      }

      if (bytes != null && bytes.isNotEmpty) photos.add(bytes);
    }

    final plate = photos.isEmpty ? '' : await GarageAPI.readPlate(photos);

    if (!mounted) return;

    setState(() {
      _plateLoading = false;

      // Still only into an empty field. A minute has passed and
      // somebody may well have typed their own by now — theirs wins.
      if (plate.isNotEmpty && _regCtrl.text.trim().isEmpty) {
        _regCtrl.text = plate;

        // Remembered on the guess so "Not right?" clears it too. It
        // came from the same photographs as everything else.
        _guess = _guess.copyWithStats(registration: plate);
      }
    });
  }

  /// Fetches the three performance figures for whatever was identified.
  ///
  /// Text only — no photographs go up — so this is a fraction of the
  /// scan it used to be part of.
  Future<void> _loadStats(VehicleGuess guess) async {
    final model = guess.model.trim();

    // A make with no model is not a vehicle to look figures up for,
    // and asking anyway invites an average of a whole range.
    if (_make == null && guess.make.trim().isEmpty) return;
    if (model.isEmpty) return;

    // Nothing to fill. Somebody who has already typed their own
    // numbers, or come back to a part-filled form, is not waiting for
    // ours.
    if (_bhpCtrl.text.trim().isNotEmpty &&
        _zero62Ctrl.text.trim().isNotEmpty &&
        _topSpeedCtrl.text.trim().isNotEmpty) {
      return;
    }

    setState(() => _statsLoading = true);

    final stats = await GarageAPI.vehicleStats(
      // The matched dropdown entry where there is one, because that is
      // the spelling a database recognises — "Mercedes-Benz" rather
      // than "Mercedes".
      make: _make ?? guess.make,
      model: model,
      variant: guess.variant,
      year: guess.yearForField,
    );

    if (!mounted) return;

    setState(() {
      _statsLoading = false;

      // Still only into an empty field. A minute has passed and
      // somebody may well have typed their own by now — theirs wins.
      void fill(TextEditingController ctrl, String value) {
        if (ctrl.text.trim().isEmpty && value.isNotEmpty) ctrl.text = value;
      }

      fill(_bhpCtrl, stats.powerBhp);
      fill(_zero62Ctrl, stats.zeroTo62);
      fill(_topSpeedCtrl, stats.topSpeedMph);

      // Remembered on the guess, so "Not right?" clears these too —
      // they were recalled from the name the scan read, so disowning
      // the car disowns its numbers.
      _guess = _guess.copyWithStats(
        powerBhp: stats.powerBhp,
        zeroTo62: stats.zeroTo62,
        topSpeedMph: stats.topSpeedMph,
      );
    });
  }

  /// "Skip" — stop waiting, start typing.
  ///
  /// Goes to the form immediately and leaves the scan running. It is an
  /// escape from the wait rather than a cancellation: the answer, if it
  /// arrives, still fills in anything left blank.
  void _skipScan() {
    setState(() {
      _scanSkipped = true;
      _scanning = false;
      _step = 2;
    });
  }

  /// Fill in what the photographs said, without overwriting anybody.
  ///
  /// Only ever writes into a field that is empty. The scan runs once, on
  /// the way to a blank form, so in practice everything is empty — but
  /// going back a step and scanning again must not throw away a
  /// correction somebody has already made.
  void _applyGuess(VehicleGuess guess) {
    if (!guess.hasGuess) return;

    if (_make == null && guess.make.isNotEmpty) {
      // A literal comparison missed most of the common answers —
      // "Mercedes" against "Mercedes-Benz", "Citroën" against
      // "Citroen", "VW" against "Volkswagen". See
      // [VehicleGuess.matchMake], which is where that lives and where
      // it is tested.
      //
      // Still null rather than a wrong entry when nothing fits: the
      // banner names what the photographs said, so an unmatched make
      // is visible rather than silently replaced.
      _make = VehicleGuess.matchMake(guess.make, kAllMakes);
    }

    // Car or bike, before anything that depends on the make list.
    //
    // The scan's own answer first, because it looked at the thing. A
    // scan that did not settle it falls back to which list the matched
    // make is on, which decides the many marques that only make one
    // kind - and correctly leaves BMW, Honda and Triumph alone.
    if (guess.vehicleType == 'bike') {
      _vehicleType = VehicleType.bike;
    } else if (guess.vehicleType == 'car') {
      _vehicleType = VehicleType.car;
    } else {
      _settleType();
    }

    void fill(TextEditingController ctrl, String value) {
      if (ctrl.text.trim().isEmpty && value.isNotEmpty) ctrl.text = value;
    }

    fill(_modelCtrl, guess.model);
    fill(_variantCtrl, guess.variant);
    fill(_colourCtrl, guess.colour);

    // Not the year. A photograph shows a shape, and a shape covers a
    // whole generation - so the scan's year was right to within a few
    // either way, which is wrong in a box that holds one. The owner
    // types it.

    // ── THE PLATE, WHICH IS NOT JUST ANOTHER FIELD ────────────────
    //
    // Arrives uppercased with the spaces out, which is what the
    // registration lookup leaves behind when somebody types one, so a
    // plate read off a photograph and a plate typed by hand are the
    // same string.
    //
    // Worth being careful with because of what happens after Save: the
    // plate is what finds this car in other people's photographs, so a
    // wrong one offers somebody a gallery of a car that is not theirs.
    // The server reads it only when every character was certain, and
    // it sits here in a field, on screen, before any of that happens.
    fill(_regCtrl, guess.registration);

    // ── RECALLED FIGURES, NOT MEASURED ONES ───────────────────────
    //
    // Nothing in a photograph shows how fast a car is. These are the
    // manufacturer's published numbers for whatever variant the scan
    // read, so they carry the variant's uncertainty and add to it —
    // and a remapped or restored car's real figures were never
    // published at all.
    //
    // Which is why they go in like everything else here: only into an
    // empty field, and always editable. The server nulls all three
    // when it is unsure of the variant, so a base model's numbers do
    // not end up on a performance version.
    fill(_bhpCtrl, guess.powerBhp);
    fill(_zero62Ctrl, guess.zeroTo62);
    fill(_topSpeedCtrl, guess.topSpeedMph);
  }

  /// "Not right? Clear and enter manually".
  ///
  /// Empties everything the scan filled in rather than only hiding the
  /// banner. Someone who says the guess is wrong is telling us the
  /// fields under it are wrong too, and leaving a wrong make in place
  /// while removing the thing that explains where it came from is the
  /// worst of both.
  void _clearGuess() {
    setState(() {
      final guess = _guess;
      _guess = VehicleGuess.none;

      if (_make != null && _make!.toLowerCase() == guess.make.toLowerCase()) {
        _make = null;
      }

      void clear(TextEditingController ctrl, String value) {
        if (value.isNotEmpty && ctrl.text.trim() == value.trim()) ctrl.clear();
      }

      clear(_modelCtrl, guess.model);
      clear(_variantCtrl, guess.variant);
      clear(_colourCtrl, guess.colour);
      clear(_regCtrl, guess.registration);

      // The figures came from the variant. Saying the variant is wrong
      // says these are too.
      clear(_bhpCtrl, guess.powerBhp);
      clear(_zero62Ctrl, guess.zeroTo62);
      clear(_topSpeedCtrl, guess.topSpeedMph);
    });
  }

  Future<void> _saveGallery(String garageId) async {
    // Only on create: in edit mode the cover is already a stored token
    // and _imageFile is never set.
    final coverPath = _isEditMode ? null : _imageFile?.path;

    for (final image in _galleryRemovals) {
      await GarageAPI.removeGalleryPhoto(garageId: garageId, image: image);
    }

    final added = <String>[];

    for (final file in _galleryPicks) {
      // ── THE COVER IS NOT A GALLERY ROW ───────────────────────
      //
      // On a new vehicle the first pick becomes the cover, and the
      // cover travels in the create payload as bytes - so uploading
      // it here as well put the SAME photograph into Cloudflare
      // twice, under two different ids. The server's gallery list
      // puts the cover first and then skips a row whose stored id
      // matches it, which two ids never do - so every vehicle
      // created this way opened with its first photograph showing
      // twice in the slider, and paid for two copies of it.
      //
      // By path, because that is what _setImage was handed.
      if (coverPath != null && file.path == coverPath) continue;

      // ── ALREADY UP THERE? USE IT ─────────────────────────────
      //
      // The scan uploads the first couple of picks to Cloudflare to
      // work out what the car is. This used to upload every pick
      // from scratch, so those two went up a SECOND time: the
      // vehicle got the second copies, and the first pair sat on the
      // account with their dl_temp_images rows already deleted by
      // the claim - orphaned permanently, by the step meant to stop
      // orphans.
      //
      // Keyed by path, because that is the only thing the two lists
      // share. Matching by position breaks the moment a photograph
      // fails to compress and the indexes stop lining up.
      final existing = _scanMediaIds[file.path];

      if (existing != null) {
        added.add(existing);

        continue;
      }

      final id = await CloudflareImages.uploadAndGetId(
        bytes: await file.readAsBytes(),
        fileName:
            'garage_${garageId}_'
            '${DateTime.now().microsecondsSinceEpoch}.jpg',
      );

      if (id != null) added.add(id);
    }

    if (added.isNotEmpty) {
      await GarageAPI.addGalleryImages(garageId: garageId, imageIds: added);
    }

    // Only when the owner actually dragged something. The call rewrites
    // the cover column, and a screen opened to correct a registration
    // should not.
    if (!_orderChanged) return;

    final order = [
      ..._keptGallery.map((row) => '${row['image']}'),
      ...added,
    ].where((token) => token.trim().isNotEmpty).toList();

    if (order.isEmpty) return;

    await GarageAPI.setGalleryOrder(garageId: garageId, order: order);
  }

  /// The gallery strip: a tile per photograph, and one to add more.
  /// Three to a row, wrapping.
  ///
  /// This was a 92px horizontal strip, which is fine for two or three
  /// photographs and awkward past that: you end up scrolling sideways
  /// to find a tile AND dragging it inside the same sideways scroller,
  /// so the list runs away under your finger. A wrapping grid shows
  /// nine without scrolling at all, and a drag only ever has to cross
  /// cells that are already on screen.
  Widget _buildGallerySection() {
    final existing = _keptGallery;

    return _card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    _isEditMode
                        ? 'Hold and drag to reorder, or tap a photo to make '
                              'it the cover.'
                        : 'Add more once the vehicle is saved.',
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.35,
                      color: Colors.grey.shade500,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                // Shrinking a dozen photographs takes seconds, and the
                // picker has already closed by then. Without this the
                // screen sits there looking like the pick was ignored.
                if (_preparingPhotos)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Color(0xFFAE9159),
                        ),
                      ),
                      const SizedBox(width: 7),
                      Text(
                        'Preparing…',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.grey.shade500,
                        ),
                      ),
                    ],
                  )
                else
                  Text(
                    '$_galleryCount / $_maxGallery',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.grey.shade500,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),

            LayoutBuilder(
              builder: (context, constraints) {
                const spacing = 8.0;
                const columns = 3;

                // Floored, so three tiles plus two gaps can never come
                // to more than the width available. A rounding error
                // here wraps one tile onto a row of its own.
                final tile =
                    ((constraints.maxWidth - spacing * (columns - 1)) / columns)
                        .floorToDouble();

                return Wrap(
                  spacing: spacing,
                  runSpacing: spacing,
                  children: [
                    for (var i = 0; i < existing.length; i++)
                      _draggableTile(
                        index: i,
                        child: _galleryTile(
                          size: tile,
                          child: Image.network(
                            '${existing[i]['url']}',
                            // Decoded for no wider than the screen; the source can be far wider.
                            cacheWidth: decodeWidthFor(context),
                            width: tile,
                            height: tile,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => const ColoredBox(
                              color: Color(0xFFF0F0F0),
                              child: Icon(
                                Icons.broken_image,
                                color: Colors.grey,
                              ),
                            ),
                          ),
                          // The first one, whatever it is now. Not
                          // row['is_cover'], which is what the server
                          // last saw — reordering changes which is the
                          // cover and the badge has to follow the
                          // order, not the response.
                          isCover: i == 0,
                          // Tapping promotes it. Dragging from the
                          // ninth cell to the first is a long way and
                          // easy to drop halfway; this is the same
                          // outcome in one tap, which is why setting a
                          // cover no longer depends on dragging well.
                          onMakeCover: i == 0
                              ? null
                              : () => _reorderGallery(i, 0),
                          onRemove: () => setState(
                            () =>
                                _galleryRemovals.add('${existing[i]['image']}'),
                          ),
                        ),
                      ),

                    // Picked but not uploaded. Not draggable: a photo
                    // the server has never seen has no identity to send
                    // an order for, so these queue after the saved ones
                    // and take their position from the upload.
                    for (final file in _galleryPicks)
                      _galleryTile(
                        size: tile,
                        isNew: true,
                        child: Image.file(
                          file,
                          width: tile,
                          height: tile,
                          fit: BoxFit.cover,
                        ),
                        onRemove: () =>
                            setState(() => _galleryPicks.remove(file)),
                      ),

                    if (_galleryCount < _maxGallery) _addTile(tile),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  /// Move a saved photo, and remember that the order changed.
  ///
  /// _keptGallery is a filtered copy, so the new order has to be written
  /// back to the list it came from — with the removed ones left on the
  /// end, since they are on their way out anyway.
  void _reorderGallery(int from, int to) {
    if (from == to) return;

    setState(() {
      final kept = _keptGallery;
      final moved = kept.removeAt(from);
      kept.insert(to.clamp(0, kept.length), moved);

      _existingGallery = [
        ...kept,
        ..._existingGallery.where(
          (row) => _galleryRemovals.contains('${row['image']}'),
        ),
      ];

      _orderChanged = true;
    });
  }

  /// One saved tile, pick-up-able and drop-on-able.
  ///
  /// Hand-rolled rather than ReorderableListView because that reorders
  /// along one axis and cannot wrap — which is the whole reason the
  /// strip was hard to use. Draggable plus DragTarget works in a Wrap
  /// and needs no package.
  Widget _draggableTile({required int index, required Widget child}) {
    // Only saved photos can be reordered, and only in edit mode: a new
    // vehicle has no order on the server to rearrange yet.
    if (!_isEditMode) return child;

    return DragTarget<int>(
      onWillAcceptWithDetails: (details) => details.data != index,
      onAcceptWithDetails: (details) => _reorderGallery(details.data, index),
      builder: (context, candidate, _) {
        final hovering = candidate.isNotEmpty;

        return AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          // foregroundDecoration, NOT decoration.
          //
          // A border in `decoration` is laid out: it added 2px a side,
          // so three tiles came to 12px more than the width measured
          // for them and the third wrapped onto the next row — which
          // looked like an empty cell in the top right.
          //
          // foregroundDecoration paints over the child and takes no
          // space at all, so the tile stays exactly the size the grid
          // was divided into.
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            // Shows where it will land. Without it a drop is a guess,
            // because the tile being dragged covers the one under it.
            border: Border.all(
              color: hovering ? const Color(0xFFAE9159) : Colors.transparent,
              width: 2,
            ),
          ),
          child: LongPressDraggable<int>(
            data: index,
            feedback: Material(
              color: Colors.transparent,
              child: Opacity(
                opacity: 0.9,
                child: Transform.scale(scale: 1.06, child: child),
              ),
            ),
            // The gap it left, so the grid does not reflow mid-drag and
            // move the targets out from under the finger.
            childWhenDragging: Opacity(opacity: 0.25, child: child),
            child: child,
          ),
        );
      },
    );
  }

  /// The "add more" square, last in the grid.
  Widget _addTile(double size) {
    return InkWell(
      onTap: _pickGalleryImages,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFDDDDDD)),
        ),
        child: const Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.add, color: Colors.grey),
            SizedBox(height: 2),
            Text('Add', style: TextStyle(fontSize: 11.5, color: Colors.grey)),
          ],
        ),
      ),
    );
  }

  Widget _galleryTile({
    required Widget child,
    required VoidCallback onRemove,
    required double size,
    VoidCallback? onMakeCover,
    bool isNew = false,
    bool isCover = false,
  }) {
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: GestureDetector(
              onTap: onMakeCover,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: child,
              ),
            ),
          ),

          Positioned(
            top: -4,
            right: -4,
            child: GestureDetector(
              onTap: onRemove,
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: Colors.red,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 1.5),
                ),
                child: const Icon(Icons.close, color: Colors.white, size: 11),
              ),
            ),
          ),

          // First in the order, and therefore the cover. Said on the
          // tile rather than in a caption, because the whole point of
          // merging the two pickers was that the answer to "which one
          // is the cover" should be visible in the grid.
          if (isCover)
            Positioned(
              left: 4,
              bottom: 4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: const Color(0xFFAE9159),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: const Text(
                  'Cover',
                  style: TextStyle(color: Colors.white, fontSize: 10),
                ),
              ),
            )
          // Only on tiles that can become one, so it never shows on a
          // photo the server has not got yet.
          else if (onMakeCover != null)
            Positioned(
              left: 4,
              bottom: 4,
              child: GestureDetector(
                onTap: onMakeCover,
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Icon(
                    Icons.star_outline,
                    color: Colors.white,
                    size: 13,
                  ),
                ),
              ),
            ),

          if (isNew)
            Positioned(
              left: 4,
              bottom: 4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.green,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: const Text(
                  'New',
                  style: TextStyle(color: Colors.white, fontSize: 10),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _deleteVehicle(ThemeProvider theme) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: theme.cardColor,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        title: const Text(
          'Delete Vehicle',
          style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold),
        ),
        content: const Text(
          'Are you sure you want to delete this vehicle? This action cannot be undone.',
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

    if (confirmed != true) return;

    final currentUser = Provider.of<UserProvider>(context, listen: false).user;
    if (currentUser == null) {
      _toast('User not logged in');
      return;
    }

    setState(() => _saving = true);

    try {
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) =>
            Center(child: CircularProgressIndicator(color: theme.primaryColor)),
      );

      final res = await GarageAPI.deleteVehicle(
        widget.vehicle!['id'].toString(),
        currentUser.id.toString(),
      );

      if (!mounted) return;
      Navigator.of(context).pop();

      final success = (res is Map) ? (res?['success'] == true) : false;
      if (!success) {
        throw Exception('Failed to delete vehicle');
      }

      _toast('Vehicle deleted successfully');
      Navigator.pop(context, 'deleted');
    } catch (e) {
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop();

      final msg = (e is Map && e['message'] != null)
          ? e['message'].toString()
          : (e is Exception
                ? e.toString().replaceFirst('Exception: ', '')
                : 'Failed to delete vehicle');

      _toast(msg);
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  Future<void> _handleRegLookup() async {
    final reg = _regCtrl.text.trim().toUpperCase().replaceAll(' ', '');

    if (reg.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a registration first')),
      );
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() => _lookingUp = true);

    final res = await GarageAPI.lookupVehicleByReg(reg);

    if (!mounted) return;
    setState(() => _lookingUp = false);

    if (res == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Vehicle not found — check the reg and try again'),
        ),
      );
      return;
    }

    final data = _unwrapLookup(res);

    // The spec provider returns the same field in several places with varying
    // quality (ModelData is properly cased, DVLA/SMMT are SHOUTED), so each of
    // these reads the best source first and degrades to the rougher ones.
    final make = _lookupString(data, const [
      'ModelData.Make',
      'SmmtDetails.Marque',
      'VehicleIdentification.DvlaMake',
      'make',
    ]);
    final range = _lookupString(data, const [
      'ModelData.Range',
      'SmmtDetails.Range',
      'VehicleIdentification.DvlaModel',
      'model',
    ]);
    final fullModel = _lookupString(data, const ['ModelData.Model']);
    final variantBadge = _lookupString(data, const [
      'ModelData.ModelVariant',
      'SmmtDetails.Variant',
    ]);
    final colourRaw = _lookupString(data, const [
      'ColourDetails.CurrentColour',
      'ColourDetails.OriginalColour',
      'colour',
    ]);
    final fuelRaw = _lookupString(data, const [
      'ModelData.FuelType',
      'VehicleIdentification.DvlaFuelType',
      'SmmtDetails.FuelType',
      'fuel_type',
    ]);
    final aspiration = _lookupString(data, const [
      'PowerSource.IceDetails.Aspiration',
      'SmmtDetails.Aspiration',
    ]);
    final year = _lookupString(data, const [
      'VehicleIdentification.YearOfManufacture',
      'year_of_manufacture',
    ]);
    final bhp = _lookupString(data, const [
      'Performance.Power.Bhp',
      'SmmtDetails.PowerBhp',
    ]);
    final zeroToSixty = _lookupString(data, const [
      'Performance.Statistics.ZeroToSixtyMph',
    ]);
    final topSpeed = _lookupString(data, const [
      'Performance.Statistics.MaxSpeedMph',
      'SmmtDetails.MaxSpeedMph',
    ]);

    final isElectric =
        _lookupString(data, const ['PowerSource.VehicleType']).toUpperCase() ==
        'BEV';

    final model = _titleCase(range);
    final colour = _titleCase(colourRaw);
    final fuel = isElectric && fuelRaw.isEmpty
        ? 'Electric'
        : _titleCase(fuelRaw);

    // Engine size, e.g. "1.4L". Electric cars have none.
    final engine = isElectric
        ? ''
        : _engineLitres(
            _lookupString(data, const [
              'PowerSource.IceDetails.EngineCapacityLitres',
              'DvlaTechnicalDetails.EngineCapacityCc',
              'PowerSource.IceDetails.EngineCapacityCc',
              'SmmtDetails.EngineCapacity',
              'engine_capacity',
            ]),
          );

    // Trim — "Astra SRi T" minus the range gives "SRi T". Falls back to the
    // SHOUTED badge ("SRI"), which is left as-is: trim names are acronyms and
    // title-casing them reads worse than leaving them alone.
    var trim = '';
    if (fullModel.isNotEmpty &&
        range.isNotEmpty &&
        fullModel.toLowerCase().startsWith(range.toLowerCase())) {
      trim = fullModel.substring(range.length).trim();
    }
    if (trim.isEmpty) trim = variantBadge;

    final spec = [
      trim,
      engine,
      if (aspiration.toLowerCase().contains('turbo') &&
          !trim.toLowerCase().contains('turbo'))
        'Turbo',
      fuel,
    ].where((p) => p.isNotEmpty).join(' ');

    setState(() {
      // Make — match against the dropdown list (case-insensitive). A make the
      // list doesn't carry clears the field, so it can't keep showing the make
      // of the reg looked up before this one.
      final match = kAllMakes.firstWhere(
        (m) => m.toLowerCase() == make.toLowerCase(),
        orElse: () => '',
      );
      _make = match.isEmpty ? null : match;
      _settleType();

      _applyLookup(_modelCtrl, model);
      _applyLookup(_colourCtrl, colour);
      // The lookup has always found this and only ever used it to build
      // the description sentence. It is a real field now.
      _applyLookup(_yearCtrl, year);
      _applyLookup(_variantCtrl, spec);

      // Mileage comes from a different service to the rest of this -
      // MOT records, not the spec sheet - so it is absent far more
      // often than the others. Absent must not clear a figure the
      // owner has already typed, which is why this is not an
      // unconditional _applyLookup like the fields above it.
      final lookedUpMileage = _lookupString(data, const ['DlMileage']);

      if (_fmtNum(lookedUpMileage).isNotEmpty) {
        _mileageCtrl.text = _fmtNum(lookedUpMileage);
        _mileageSource = 'mot';
        _mileageDate = _lookupString(data, const ['DlMileageDate']);
      }

      _applyLookup(_bhpCtrl, _fmtNum(bhp));
      _applyLookup(_zero62Ctrl, _fmtNum(zeroToSixty));
      _applyLookup(_topSpeedCtrl, _fmtNum(topSpeed));

      // Short description — year / make / model / spec / colour summary
      final summary = [
        if (year.isNotEmpty) year,
        if (_make != null) _make!,
        if (model.isNotEmpty) model,
        if (spec.isNotEmpty) spec,
      ].join(' ').trim();
      _applyLookup(
        _descCtrl,
        summary.isEmpty
            ? ''
            : (colour.isNotEmpty ? '$summary in $colour' : summary),
      );

      // Owned from — seed with the date the vehicle was first registered.
      // Only a starting point: a second-hand car was first registered long
      // before this owner got it, so the user can still change it.
      final firstRegistered = _parseFirstRegistered(
        _lookupString(data, const [
          'VehicleIdentification.DateFirstRegistered',
          'VehicleIdentification.DateFirstRegisteredInUk',
          'month_first_registered',
        ]),
        year,
      );
      if (_ownership != 'dream_car') {
        _ownedFrom = firstRegistered;
        if (firstRegistered != null &&
            _ownedTo != null &&
            _ownedTo!.isBefore(firstRegistered)) {
          _ownedTo = null;
        }
      }

      // Normalise the reg field itself
      _regCtrl.text = reg;
    });

    final found = [
      year,
      _titleCase(make),
      model,
      spec,
    ].where((p) => p.isNotEmpty).join(' ');

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(found.isEmpty ? 'Vehicle found' : 'Found: $found'),
        backgroundColor: Colors.green.shade600,
      ),
    );
  }

  /// The spec document is sometimes handed back wrapped in another envelope.
  Map<String, dynamic> _unwrapLookup(Map<String, dynamic> res) {
    for (final key in const ['data', 'Data', 'vehicle', 'result']) {
      final inner = res[key];
      if (inner is Map &&
          (inner.containsKey('VehicleIdentification') ||
              inner.containsKey('ModelData'))) {
        return inner.cast<String, dynamic>();
      }
    }
    return res;
  }

  /// First non-empty value among [paths], each a dot-separated path into the
  /// nested lookup document, e.g. "Performance.Power.Bhp".
  String _lookupString(Map<String, dynamic> data, List<String> paths) {
    for (final path in paths) {
      dynamic node = data;
      for (final key in path.split('.')) {
        node = (node is Map && node.containsKey(key)) ? node[key] : null;
        if (node == null) break;
      }
      final value = node?.toString().trim() ?? '';
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  /// 148.0 -> "148", 7.8 -> "7.8", 0 / junk -> "" so it never autofills a zero.
  String _fmtNum(String raw) {
    final n = double.tryParse(raw);
    if (n == null || n <= 0) return '';
    return n == n.roundToDouble() ? n.round().toString() : n.toString();
  }

  /// Write a looked-up [value] into [ctrl]. Tapping Auto fill means "fill this
  /// form from this reg", so it overwrites whatever is there — including an
  /// earlier reg's answer, and including an empty [value], which clears the
  /// field rather than leaving a figure that belongs to a different vehicle.
  void _applyLookup(TextEditingController ctrl, String value) {
    ctrl.text = value;
  }

  /// "2017-06-19T00:00:00Z" -> 19 Jun 2017, "2022-10" -> 1 Oct 2022, falling
  /// back to 1 Jan of [year].
  DateTime? _parseFirstRegistered(dynamic firstRegistered, dynamic year) {
    final raw = firstRegistered?.toString().trim() ?? '';

    final iso = DateTime.tryParse(raw);
    if (iso != null) return DateTime(iso.year, iso.month, iso.day);

    final parts = raw.split('-');
    if (parts.length >= 2) {
      final y = int.tryParse(parts[0]);
      final m = int.tryParse(parts[1]);
      if (y != null && m != null && m >= 1 && m <= 12) {
        return DateTime(y, m, 1);
      }
    }

    final fallbackYear = int.tryParse(year?.toString().trim() ?? '');
    if (fallbackYear != null && fallbackYear > 1900) {
      return DateTime(fallbackYear, 1, 1);
    }

    return null;
  }

  /// 1399 (cc) or 1.4 (litres) -> "1.4L". '' when missing or unusable.
  String _engineLitres(dynamic capacity) {
    final value = double.tryParse(capacity?.toString().trim() ?? '');
    if (value == null || value <= 0) return '';
    final litres = value >= 100 ? value / 1000 : value;
    return '${litres.toStringAsFixed(1)}L';
  }

  String _titleCase(String input) {
    return input
        .toLowerCase()
        .split(' ')
        .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
  }

  /// Whether backing out needs no conversation.
  ///
  /// Two reasons it might: there are uploaded photographs that would
  /// be thrown away, or this is step two of a new add, where back
  /// means "back to the photographs" rather than "out of the flow".
  ///
  /// Editing never qualifies. Nothing in an edit is held in
  /// dl_temp_images, so there is nothing to lose and nothing to ask
  /// about.
  bool get _popsFreely =>
      (_vehicleCreated || _scanMediaIds.isEmpty) && (_isEditMode || _step != 2);

  /// Leaves the add, asking first when there is something to lose.
  ///
  /// ── WHY IT ASKS ────────────────────────────────────────────────
  ///
  /// Only when photographs have been uploaded for the scan and no
  /// vehicle has been created from them. That is the one state where
  /// backing out throws something away - everything else on this
  /// screen is typed and costs nothing to retype.
  ///
  /// Silent on the way out otherwise. A confirmation on every back is
  /// a dialog people learn to dismiss without reading, which makes
  /// the one that matters invisible.
  ///
  /// ── AND WHY IT DELETES THERE AND THEN ──────────────────────────
  ///
  /// An hour is a long time to leave a photograph on the account that
  /// somebody has just said they do not want. The server also expires
  /// them on a timer, and that stays - this only fires when the app
  /// is alive to send it, and a force-quit or a flat battery is
  /// exactly the abandoned add that produced orphans in the first
  /// place.
  Future<void> _leave() async {
    // Nothing to lose: either nothing was uploaded, or the vehicle
    // now owns what was. The second is the one that matters - without
    // it, closing this screen after adding a car would offer to
    // delete its photographs.
    if (_vehicleCreated || _scanMediaIds.isEmpty) {
      if (mounted) Navigator.pop(context);

      return;
    }

    final leaving = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Leave without adding?'),
        content: Text(
          _scanMediaIds.length == 1
              ? 'The photo you uploaded will be deleted.'
              : 'The ${_scanMediaIds.length} photos you uploaded will be '
                    'deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Keep adding'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Leave'),
          ),
        ],
      ),
    );

    if (leaving != true) return;

    // Captured before popping: the list is about to go out of scope
    // with the screen, and the call outlives both.
    final ids = _scanMediaIds.values.toList();

    _scanMediaIds.clear();

    if (mounted) Navigator.pop(context);

    // Not awaited before leaving. Deleting two images is two round
    // trips to Cloudflare, and holding somebody on a screen they have
    // just asked to leave - to watch it tidy up after itself - is the
    // thing the expiry exists to make unnecessary.
    unawaited(GarageAPI.releaseScanPhotos(ids));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    // ── THE SYSTEM BACK, NOT JUST THE BUTTON ─────────────────────
    //
    // A swipe on iOS and the back gesture on Android used to leave
    // without a word, which is the common way out of a screen and
    // the one the confirmation was missing.
    //
    // canPop is false ONLY when there is something to say - see
    // _popsFreely. Any other time the gesture behaves exactly as it
    // always has, because a screen that intercepts every back is a
    // screen that feels stuck.
    return PopScope(
      canPop: _popsFreely,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;

        // Step two of a new add goes back to the photographs, the
        // same as the arrow in the bar. Leaving from here would
        // throw away the upload that step one just paid for.
        if (!_isEditMode && _step == 2) {
          setState(() => _step = 1);

          return;
        }

        _leave();
      },
      child: Scaffold(
        backgroundColor: const Color(0xFFF6F6F6),
        appBar: AppBar(
          backgroundColor: Colors.white,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios, color: Colors.black),
            // Back from the form means back to the photographs, not out
            // of the flow. Leaving from step two would throw away the
            // upload that step one just paid for.
            //
            // Nothing is undone by going back: the picks, their uploaded
            // ids and anything already typed all survive, and returning
            // re-scans only what has not been sent.
            onPressed: _scanning
                ? null
                : () {
                    if (!_isEditMode && _step == 2) {
                      setState(() => _step = 1);
                      return;
                    }

                    _leave();
                  },
          ),
          centerTitle: true,
          title: Text(
            _isEditMode ? 'Edit Vehicle' : 'Add Vehicle',
            style: const TextStyle(
              color: Colors.black,
              fontSize: 18,
              fontWeight: FontWeight.w600,
            ),
          ),
          actions: [
            // The way out of the wait.
            //
            // The scan is normally quick, and when it is not there was
            // nothing to do but watch it — the back button is disabled
            // here, because leaving would throw away the preparation
            // step one just paid for. This leaves with the work intact:
            // it opens the form now and lets the answer catch up.
            if (_scanning)
              TextButton(
                onPressed: _skipScan,
                child: const Text(
                  'Skip',
                  style: TextStyle(
                    color: Color(0xFF6B6B6B),
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),

            // Nothing to save until there is a form. On the photographs
            // step it would be a button that either does nothing or
            // creates a vehicle with no make, which is worse.
            if (_onForm && !_scanning)
              TextButton(
                onPressed: _saving ? null : _onSave,
                child: _saving
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Color(0xFFAE9159),
                        ),
                      )
                    : Text(
                        _isEditMode ? 'Update' : 'Save',
                        style: const TextStyle(
                          color: Colors.black,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
              ),
          ],
          // Only while adding. Editing is one screen and always was, so a
          // progress bar over it would be counting to one.
          bottom: _isEditMode ? null : _stepBar(),
        ),
        body: _scanning
            ? _scanningBody()
            : !_onForm
            ? _photosBody()
            : _formBody(theme),
      ),
    );
  }

  Widget _formBody(ThemeProvider theme) {
    return Stack(
      children: [
        SafeArea(
          child: Form(
            key: _formKey,
            child: ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                // What the photographs said, and a way to disown it.
                if (_guess.hasGuess)
                  _guessBanner()
                else if (_scanFoundNothing)
                  _scanFailedNote(),

                // ── ON BOTH STEPS, DELIBERATELY ───────────────
                //
                // It was step one only, on the reasoning that the
                // photographs had already been asked for. That is
                // true and it is not the point: step two is where
                // somebody checks what the scan made of them, and
                // "enter details manually" drops the banner and left
                // a form with no sign that any photograph existed.
                // Add one more, or swap the cover, and the only way
                // back was the Back button.
                _sectionTitle('Vehicle Gallery'),
                _buildGallerySection(),

                _sectionTitle('Ownership Type'),
                _card(
                  child: Column(
                    children: [
                      _ownershipPicker(theme),
                      if (_ownership != 'dream_car') ...[
                        _divider(),
                        _dateRow(
                          label: 'Owned From',
                          date: _ownedFrom,
                          onTap: () => _pickDate(isFrom: true, theme: theme),
                        ),
                      ],
                      if (_showOwnedTo) ...[
                        _divider(),
                        _dateRow(
                          label: 'Owned To',
                          date: _ownedTo,
                          onTap: () => _pickDate(isFrom: false, theme: theme),
                        ),
                      ],
                    ],
                  ),
                ),

                _sectionTitle('Vehicle Details'),
                _card(
                  child: Column(
                    children: [
                      // Registration first. For a UK car it is the
                      // field that fills in every other one — typing a
                      // plate and tapping search populates make,
                      // model, year and colour — so asking for it last
                      // meant either typing all of that by hand or
                      // discovering the shortcut after the work.
                      //
                      // The field stays wherever you are: a plate is
                      // still worth recording, and it is what matches
                      // a car in somebody else's photographs. Only the
                      // lookup is UK-only.
                      TextFormField(
                        controller: _regCtrl,
                        textCapitalization: TextCapitalization.characters,
                        decoration: _plateLoading
                            ? _dec(
                                'Registration',
                                hint: 'Reading the plate…',
                              ).copyWith(
                                suffixIcon: const Padding(
                                  padding: EdgeInsets.all(14),
                                  child: SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Color(0xFFAE9159),
                                    ),
                                  ),
                                ),
                                suffixIconConstraints: const BoxConstraints(
                                  minWidth: 44,
                                  minHeight: 44,
                                ),
                              )
                            : _regLookupInUi && _canLookUpReg
                            ? _dec(
                                'Registration',
                                hint: 'Your vehicle reg',
                              ).copyWith(
                                suffixIcon: Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: _autoFillButton(),
                                ),
                                suffixIconConstraints: const BoxConstraints(
                                  minWidth: 48,
                                  minHeight: 48,
                                ),
                              )
                            : _dec('Registration', hint: 'Your vehicle plate'),
                      ),
                      _divider(),
                      _typePicker(theme),
                      _divider(),
                      DropdownButtonFormField<String>(
                        dropdownColor: theme.cardColor,
                        focusColor: theme.primaryColor,
                        initialValue: _make,
                        isExpanded: true,
                        icon: _caret,
                        decoration: _dec(
                          'Vehicle Make *',
                          hint: 'Please Select',
                        ),
                        items: makesFor(_vehicleType)
                            .map(
                              (m) => DropdownMenuItem(value: m, child: Text(m)),
                            )
                            .toList(),
                        validator: (v) {
                          if (v == null || v.isEmpty) {
                            return 'Please select a make';
                          }
                          return null;
                        },
                        onChanged: (v) => setState(() => _make = v),
                      ),
                      _divider(),
                      TextFormField(
                        controller: _modelCtrl,
                        decoration: _dec('Model *', hint: 'Your vehicle model'),
                        validator: (v) => (v == null || v.trim().isEmpty)
                            ? 'Model is required'
                            : null,
                      ),
                      _divider(),
                      TextFormField(
                        controller: _variantCtrl,
                        decoration: _dec(
                          'Variant',
                          hint: 'Add any vehicle variant info',
                        ),
                      ),
                      _divider(),
                      TextFormField(
                        controller: _yearCtrl,
                        keyboardType: TextInputType.number,
                        maxLength: 4,
                        decoration: _dec(
                          'Year',
                          hint: 'e.g. 1972',
                        ).copyWith(counterText: ''),
                        validator: (value) {
                          final text = (value ?? '').trim();

                          // Optional. Plenty of owners will not know it,
                          // and refusing to save a car over a blank year
                          // would be a worse outcome than not having one.
                          if (text.isEmpty) return null;

                          final year = int.tryParse(text);

                          if (year == null) return 'Numbers only';

                          // 1885 is the Benz Patent-Motorwagen; next year
                          // is allowed because model years run ahead of
                          // the calendar.
                          if (year < 1885 || year > DateTime.now().year + 1) {
                            return 'Check the year';
                          }

                          return null;
                        },
                      ),
                      if (_ownership != 'dream_car') ...[
                        _divider(),
                        TextFormField(
                          controller: _mileageCtrl,
                          keyboardType: TextInputType.number,
                          decoration: _dec(
                            'Mileage',
                            hint:
                                _mileageSource == 'mot' && _mileageDate != null
                                ? 'From MOT records, ${_mileageDate!}'
                                : 'Current odometer reading',
                          ),
                          // Touching it makes it theirs. The date goes
                          // with it: a figure they have corrected is
                          // today's, not the MOT's.
                          onChanged: (_) {
                            if (_mileageSource != 'owner') {
                              setState(() {
                                _mileageSource = 'owner';
                                _mileageDate = null;
                              });
                            }
                          },
                          validator: (value) {
                            final text = (value ?? '').trim().replaceAll(
                              RegExp(r'[^0-9]'),
                              '',
                            );

                            // Optional, like the year. Plenty of people
                            // will not know it and refusing the save
                            // would be the worse outcome.
                            if (text.isEmpty) return null;

                            final miles = int.tryParse(text);

                            if (miles == null) return 'Numbers only';
                            if (miles > 2000000) return 'Check the mileage';

                            return null;
                          },
                        ),
                      ],
                      _divider(),
                      TextFormField(
                        controller: _colourCtrl,
                        decoration: _dec('Colour', hint: 'Your vehicle colour'),
                      ),
                      _divider(),
                      TextFormField(
                        controller: _descCtrl,
                        decoration: _dec(
                          'Short Description',
                          hint: 'Add a short description of your vehicle',
                        ),
                        maxLength: 200,
                        maxLines: 3,
                      ),
                    ],
                  ),
                ),

                _sectionTitle('Vehicle Stats'),
                _card(
                  child: Column(
                    children: [
                      TextFormField(
                        controller: _bhpCtrl,
                        keyboardType: TextInputType.number,
                        decoration: _statsDec('Power (BHP)', 'Enter BHP'),
                      ),
                      _divider(),
                      TextFormField(
                        controller: _zero62Ctrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: _statsDec(
                          '0 - 62mph time',
                          'Enter 0-62 time',
                        ),
                      ),
                      _divider(),
                      TextFormField(
                        controller: _topSpeedCtrl,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: _statsDec(
                          'Top Speed (MPH)',
                          'Enter top speed',
                        ),
                      ),
                    ],
                  ),
                ),

                _sectionTitle('Vehicle Tagging'),
                _card(
                  child: Column(
                    children: [
                      SwitchListTile(
                        title: const Text(
                          "Allow this vehicle to be discovered & tagged via it's registration",
                        ),
                        value: _taggingEnabled,
                        activeThumbColor: theme.primaryColor,
                        onChanged: (v) => setState(() => _taggingEnabled = v),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              _taggingEnabled
                                  ? Icons.visibility_outlined
                                  : Icons.lock_outline,
                              size: 16,
                              color: Colors.grey.shade600,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _taggingEnabled
                                    ? 'When we read this registration in '
                                          'someone\'s photo, we tag your '
                                          'vehicle and let you know. Nothing '
                                          'appears until you accept it.'
                                    : 'Nobody can tag this vehicle, and its '
                                          'registration will not be found in '
                                          'anyone\'s photos — including '
                                          'photos of it that already exist.',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  height: 1.4,
                                  color: Colors.grey.shade600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),

                      const Divider(height: 1),

                      SwitchListTile(
                        title: const Text(
                          'Include my vehicle in interest groups',
                        ),
                        value: _interestGroupsEnabled,
                        activeThumbColor: theme.primaryColor,
                        onChanged: (v) =>
                            setState(() => _interestGroupsEnabled = v),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              _interestGroupsEnabled
                                  ? Icons.groups_outlined
                                  : Icons.lock_outline,
                              size: 16,
                              color: Colors.grey.shade600,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _interestGroupsEnabled
                                    ? 'Content posted of this vehicle will '
                                          'display in relevant make, model '
                                          'and category groups.'
                                    : 'This vehicle and its content stay out '
                                          'of the make, model and category '
                                          'groups. Groups you have joined '
                                          'yourself are unaffected.',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  height: 1.4,
                                  color: Colors.grey.shade600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                if (_isEditMode) ...[
                  const SizedBox(height: 32),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: SizedBox(
                      width: double.infinity,
                      height: 50,
                      child: OutlinedButton(
                        onPressed: _saving ? null : () => _deleteVehicle(theme),
                        style: OutlinedButton.styleFrom(
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                          side: const BorderSide(color: Colors.red),
                          foregroundColor: Colors.red,
                        ),
                        child: _saving
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.red,
                                ),
                              )
                            : const Text(
                                'Delete Vehicle',
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),

        // ADD: Upload progress overlay
        if (_isUploading)
          Container(
            color: Colors.black54,
            child: Center(
              child: Card(
                margin: const EdgeInsets.all(32),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(
                        value: _uploadProgress,
                        strokeWidth: 6,
                        color: theme.primaryColor,
                        backgroundColor: Colors.grey[300],
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'Uploading ${(_uploadProgress * 100).toInt()}%',
                        style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      // Text(
                      //   _uploadStatus,
                      //   textAlign: TextAlign.center,
                      //   style: const TextStyle(
                      //     fontSize: 14,
                      //     color: Colors.grey,
                      //   ),
                      // ),
                      const SizedBox(height: 16),
                      LinearProgressIndicator(
                        value: _uploadProgress,
                        backgroundColor: Colors.grey[300],
                        color: theme.primaryColor,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// The two-segment bar under the title: "Step 1 of 2 … Photos".
  PreferredSizeWidget _stepBar() {
    const gold = Color(0xFFAE9159);

    final second = _onForm && !_scanning;

    final label = _scanning
        ? 'Scanning'
        : second
        ? 'Vehicle info'
        : 'Photos';

    Widget segment(bool filled) => Expanded(
      child: Container(
        height: 4,
        decoration: BoxDecoration(
          color: filled ? gold : const Color(0xFFE6E6E6),
          borderRadius: BorderRadius.circular(999),
        ),
      ),
    );

    return PreferredSize(
      preferredSize: const Size.fromHeight(46),
      child: Container(
        color: Colors.white,
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                segment(true),
                const SizedBox(width: 8),
                segment(second),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Text(
                  'Step ${second ? 2 : 1} of 2',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF0B0B0B),
                  ),
                ),
                const Spacer(),
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 13,
                    color: Color(0xFF8A8A8A),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Step one: photographs, and nothing else to think about.
  Widget _photosBody() {
    final ready = _galleryPicks.isNotEmpty && !_preparingPhotos;

    return SafeArea(
      child: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(0, 18, 0, 24),
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 0),
                  child: DlHeading(
                    'Start with photos',
                    fontSize: 28,
                    color: Color(0xFF0B0B0B),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Text(
                    'Add a few shots of your vehicle. Ideally, your cover '
                    'should be a front three-quarter shot with the whole '
                    'vehicle in view.',
                    style: TextStyle(
                      fontSize: 15,
                      height: 1.4,
                      color: Color(0xFF6B6B6B),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                _sectionTitle('Vehicle Gallery'),
                _buildGallerySection(),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(top: BorderSide(color: Color(0xFFEDEDED))),
            ),
            child: SizedBox(
              width: double.infinity,
              height: 52,
              child: FilledButton(
                // Disabled rather than hidden: a button that is there
                // and greyed says a photograph is what unlocks it, and
                // one that appears from nowhere says nothing at all.
                onPressed: ready ? _scanPhotos : null,
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFAE9159),
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: const Color(0xFFE6E6E6),
                  disabledForegroundColor: const Color(0xFF9A9A9A),
                  shape: const StadiumBorder(),
                ),
                child: const Text(
                  'Continue',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The wait, with the photographs being read behind it.
  Widget _scanningBody() {
    // Only the ones the scan actually reads, so the count cannot say
    // "2 of 9" and then stop at four.
    final total = _galleryPicks.length < _scanPhotoLimit
        ? _galleryPicks.length
        : _scanPhotoLimit;

    final uploaded = _scanUploaded.clamp(0, total);

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(28, 40, 28, 28),
        children: [
          if (_galleryPicks.isNotEmpty)
            Center(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Image.file(
                  _galleryPicks.first,
                  width: 260,
                  height: 170,
                  fit: BoxFit.cover,
                  // The cover is a File that was readable a moment ago,
                  // so this is close to impossible — and a crash on a
                  // progress screen would lose the upload behind it.
                  errorBuilder: (_, __, ___) => Container(
                    width: 260,
                    height: 170,
                    color: const Color(0xFFF0F0F0),
                  ),
                ),
              ),
            ),
          const SizedBox(height: 30),
          const Center(
            child: DlHeading(
              'Scanning your vehicle',
              fontSize: 26,
              color: Color(0xFF0B0B0B),
            ),
          ),
          const SizedBox(height: 8),
          const Center(
            child: Text(
              // No number in it. Any figure here is a promise that
              // a slow connection breaks, and the Skip button in the
              // corner is the answer for anybody who has waited long
              // enough to go looking for one.
              "Sit tight, this won't take long",
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, color: Color(0xFF6B6B6B)),
            ),
          ),
          const SizedBox(height: 28),

          // ── TWO ROWS, BOTH REAL ───────────────────────────────────
          //
          // There is one call to the server, so there are two things
          // happening: the photographs going up, and the answer coming
          // back. A third tick would be a timed animation pretending to
          // be a stage, and the moment it is out of step with the wait
          // it stops meaning anything.
          _scanRow(
            done: total > 0 && uploaded >= total,
            active: !_scanIdentifying,
            label: total > 1
                ? 'Preparing photos ($uploaded of $total)'
                : 'Preparing photo',
            doneLabel: total > 1 ? 'Photos ready' : 'Photo ready',
          ),
          const SizedBox(height: 14),
          _scanRow(
            done: false,
            active: _scanIdentifying,
            label: 'Identifying make and model',
            doneLabel: 'Identifying make and model',
          ),
        ],
      ),
    );
  }

  Widget _scanRow({
    required bool done,
    required bool active,
    required String label,
    required String doneLabel,
  }) {
    const gold = Color(0xFFAE9159);

    return Row(
      children: [
        SizedBox(
          width: 24,
          height: 24,
          child: done
              ? const Icon(Icons.check_circle, color: gold, size: 24)
              : active
              ? const Padding(
                  padding: EdgeInsets.all(2),
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    valueColor: AlwaysStoppedAnimation(gold),
                  ),
                )
              : Container(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: const Color(0xFFDDDDDD),
                      width: 2,
                    ),
                  ),
                ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            done ? doneLabel : label,
            style: TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w700,
              color: (done || active)
                  ? const Color(0xFF0B0B0B)
                  : const Color(0xFF9A9A9A),
            ),
          ),
        ),
      ],
    );
  }

  /// "We think this is a PORSCHE 911 GT3 TOURING".
  ///
  /// Says where the answer came from, and offers to take it back. A
  /// prefilled form with no explanation is the version people accept
  /// without reading; naming the guess as a guess is what makes the
  /// fields under it get checked.
  /// Shown when the scan finished and recognised nothing.
  ///
  /// Deliberately not an error dialog and not red. Nothing has gone
  /// wrong for the person reading it - the form below works perfectly
  /// well typed in by hand, which is what it is telling them to do.
  /// What it must NOT do is leave them staring at an empty form
  /// wondering whether the app is broken, which is what happened
  /// before and what got reported.
  Widget _scanFailedNote() {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFF4F4F4),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE4E4E4)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.info_outline_rounded,
            size: 20,
            color: Color(0xFF6B6B6B),
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'We could not read your photos well enough to fill this '
              'in. Add the details below, or enter your registration '
              'and tap search.',
              style: TextStyle(
                fontSize: 13.5,
                height: 1.35,
                color: Color(0xFF4A4A4A),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _guessBanner() {
    const gold = Color(0xFFAE9159);

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFBF6EC),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: gold),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_galleryPicks.isNotEmpty) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.file(
                _galleryPicks.first,
                width: 58,
                height: 44,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) =>
                    const SizedBox(width: 58, height: 44),
              ),
            ),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'WE THINK THIS IS A',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.6,
                    color: gold,
                  ),
                ),
                const SizedBox(height: 3),
                DlHeading(
                  _guess.label,
                  fontSize: 20,
                  color: const Color(0xFF0B0B0B),
                ),
                const SizedBox(height: 6),
                GestureDetector(
                  onTap: _clearGuess,
                  child: const Text(
                    'Not right? Clear and enter manually',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF0B0B0B),
                      decoration: TextDecoration.underline,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
