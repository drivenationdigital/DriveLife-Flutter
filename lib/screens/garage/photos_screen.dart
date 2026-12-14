import 'package:cached_network_image/cached_network_image.dart';
import 'package:drivelife/api/cloudflare_images.dart';
import 'package:drivelife/api/garage_api.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/screens/garage/add_vehicle_screen.dart'
    show kMaxVehicleGalleryPhotos;
import 'package:drivelife/screens/garage/mods/add_mods_screen.dart'
    show DashedBorder;
import 'package:drivelife/screens/media_picker/media_picker_screen.dart';
import 'package:drivelife/services/media_compressor.dart';
import 'package:drivelife/services/upload_quality_prefs.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:drivelife/widgets/image_viewer_screen.dart';
import 'package:flutter/material.dart';

/// Pick photographs, send them to Cloudflare, and attach them.
///
/// Lives here rather than on either screen because both the vehicle
/// page and this one add photographs, and the loop is the part with the
/// decisions in it - resize before upload, one at a time, keep what
/// landed when one fails. Two copies of that is two sets of behaviour.
///
/// Returns the gallery as the server now has it, or null when nothing
/// was added. Says why in a snack bar itself; the caller only has to
/// own the spinner.
Future<List<Map<String, dynamic>>?> pickAndAddVehiclePhotos(
  BuildContext context, {
  required String garageId,
  required int alreadyHave,
}) async {
  void say(String message) {
    if (!context.mounted) return;

    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  final picked = await MediaPickerScreen.open(
    context,
    // The same ceiling the add screen enforces, whose message calls it
    // "the most photos a vehicle can have".
    maxSelection: kMaxVehicleGalleryPhotos,
    alreadySelected: alreadyHave,
    confirmLabel: 'Add',
    title: 'Vehicle photos',
    allowVideo: false,
  );

  if (picked == null || picked.isEmpty) return null;

  final ids = <String>[];
  final quality = await UploadQualityPrefs.current();

  // One at a time rather than in parallel. Six at once on a phone
  // connection is six requests competing for the same uplink, which is
  // slower overall - and if one fails midway, the ones that landed are
  // still recorded by the POST below.
  for (final item in picked) {
    var file = item.file;

    // MediaPickerScreen hands back the ORIGINAL on purpose, so the
    // resize image_picker used to do has to happen here or a
    // 12-megapixel photograph goes up whole. A compressor failure
    // keeps the original rather than dropping the photograph: slow
    // beats lost.
    try {
      final prepared = await MediaCompressor.compressImage(
        file,
        quality: quality,
      );
      file = prepared.file;
    } catch (e) {
      debugPrint('[VehiclePhotos] compress failed for ${file.path}: $e');
    }

    final id = await CloudflareImages.uploadAndGetId(
      bytes: await file.readAsBytes(),
      fileName:
          'garage_${garageId}_'
          '${DateTime.now().microsecondsSinceEpoch}.jpg',
    );

    if (id != null) ids.add(id);
  }

  if (ids.isEmpty) {
    // Specifically the upload, not the recording. The two failed the
    // same way before - a photograph that reached Cloudflare but was
    // never attached looked identical to one that never left.
    say('Could not upload to Cloudflare.');
    return null;
  }

  final gallery = await GarageAPI.addGalleryImages(
    garageId: garageId,
    imageIds: ids,
  );

  if (gallery != null) {
    // Read the vehicle back rather than trusting what the attach
    // returned.
    //
    // The attach endpoint answers with the gallery TABLE - the rows
    // this upload just went into - while the order and remove
    // endpoints answer with the merged list that has the cover first.
    // Taking the attach's answer as the whole gallery therefore
    // dropped the cover and promoted the newest upload into its place,
    // which is what put a just-added photograph under the Cover badge.
    //
    // Fixed at the other end too, in dl_garage_images_add. This stays
    // because the app has to be right against a server that has not
    // had that fix yet, and one GET after an upload costs nothing.
    final vehicle = await GarageAPI.getGarageById(garageId);
    final fresh = (vehicle?['gallery'] as List?)
        ?.map((row) => Map<String, dynamic>.from(row as Map))
        .toList();

    if (fresh != null && fresh.isNotEmpty) return fresh;
  }

  if (gallery == null) {
    final why = GarageAPI.lastGalleryError;

    say(
      why == null
          ? 'Uploaded, but the vehicle would not take them.'
          : 'Uploaded to Cloudflare, but not attached - $why',
    );

    return null;
  }

  // Said plainly when some of them did not make it, rather than
  // letting the gallery quietly be shorter than expected.
  if (ids.length < picked.length) {
    say('Added ${ids.length} of ${picked.length} photos.');
  }

  return gallery;
}

/// Every photograph on a vehicle, and what the owner can do to them.
///
/// WHY THE COVER IS DRAWN BIG
///
/// It is the only one of them that appears anywhere else. The garage
/// list, the leaderboard, the profile tab and every share card read
/// cover_photo - so "which one is the cover" is the single question
/// this screen exists to answer, and a grid of equal squares answers it
/// with a badge nobody reads.
///
/// Changing the cover is a reorder, not a field: the server treats the
/// first photograph in the order as the cover, which is why there is no
/// separate call for it.
class PhotosScreen extends StatefulWidget {
  final String garageId;

  /// The gallery as the vehicle page has it: rows of { image, url },
  /// cover first.
  final List<Map<String, dynamic>> photos;

  /// Shown at the top right, so a screen reached from a notification
  /// still says which car it belongs to.
  final String vehicleName;

  const PhotosScreen({
    super.key,
    required this.garageId,
    required this.photos,
    this.vehicleName = '',
  });

  @override
  State<PhotosScreen> createState() => _PhotosScreenState();
}

class _PhotosScreenState extends State<PhotosScreen> {
  static const Color _gold = Color(ThemeProvider.PRIMARY_COLOR_CODE);
  static const Color _ink = Color(0xFF101010);
  static const Color _muted = Color(0xFF767676);
  static const Color _late = Color(0xFFC62828);

  late List<Map<String, dynamic>> _photos = List.of(widget.photos);

  bool _busy = false;

  String _url(Map<String, dynamic> row) => '${row['url'] ?? ''}'.trim();

  /// What the server knows a photograph by. The cover has no row of its
  /// own, so this is the only handle both ends agree on.
  String _stored(Map<String, dynamic> row) => '${row['image'] ?? ''}'.trim();

  void _toast(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  /// The gallery as the server has it.
  ///
  /// The screen is handed its list by the vehicle page and then edits
  /// it through answers from the server, so it can only be stale if
  /// something else changed the vehicle - which is exactly when
  /// somebody pulls.
  Future<void> _reload() async {
    final vehicle = await GarageAPI.getGarageById(widget.garageId);

    if (!mounted || vehicle == null) return;

    final fresh = (vehicle['gallery'] as List?)
        ?.map((row) => Map<String, dynamic>.from(row as Map))
        .toList();

    if (fresh != null) setState(() => _photos = fresh);
  }

  Future<void> _add() async {
    if (_busy) return;

    setState(() => _busy = true);

    final gallery = await pickAndAddVehiclePhotos(
      context,
      garageId: widget.garageId,
      alreadyHave: _photos.length,
    );

    if (!mounted) return;

    setState(() {
      _busy = false;
      if (gallery != null) _photos = gallery;
    });
  }

  /// Make this one the cover, by putting it first.
  Future<void> _makeCover(Map<String, dynamic> row) async {
    final image = _stored(row);

    if (image.isEmpty) {
      _toast('That photo cannot be made the cover.');
      return;
    }

    setState(() => _busy = true);

    final order = [
      image,
      for (final other in _photos)
        if (_stored(other) != image && _stored(other).isNotEmpty)
          _stored(other),
    ];

    final gallery = await GarageAPI.setGalleryOrder(
      garageId: widget.garageId,
      order: order,
    );

    if (!mounted) return;

    setState(() {
      _busy = false;
      if (gallery != null) _photos = gallery;
    });

    if (gallery == null) {
      _toast(GarageAPI.lastGalleryError ?? 'Could not change the cover.');
    }
  }

  Future<void> _remove(Map<String, dynamic> row) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Remove this photo?'),
        content: const Text('It will be deleted from this vehicle.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: FilledButton.styleFrom(backgroundColor: _late),
            child: const Text('Remove'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);

    final gallery = await GarageAPI.removeGalleryPhoto(
      garageId: widget.garageId,
      image: _stored(row),
    );

    if (!mounted) return;

    setState(() {
      _busy = false;
      if (gallery != null) _photos = gallery;
    });

    if (gallery == null) {
      _toast(GarageAPI.lastGalleryError ?? 'Could not remove it.');
    }
  }

  void _view(int index) {
    final urls = _photos.map(_url).where((u) => u.isNotEmpty).toList();

    if (urls.isEmpty) return;

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ImageViewerScreen(
          images: urls,
          initialIndex: index.clamp(0, urls.length - 1),
        ),
      ),
    );
  }

  /// View, make cover, delete.
  ///
  /// A sheet rather than three buttons under every thumbnail: the
  /// thumbnails are 100 points wide and two of the three are rare.
  void _options(int index) {
    final row = _photos[index];
    final isCover = index == 0;

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.fullscreen, color: _ink),
              title: const Text('View'),
              onTap: () {
                Navigator.pop(sheetContext);
                _view(index);
              },
            ),
            if (!isCover)
              ListTile(
                leading: const Icon(Icons.star_border_rounded, color: _ink),
                title: const Text('Make this the cover'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _makeCover(row);
                },
              ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: _late),
              title: const Text(
                'Delete',
                style: TextStyle(color: _late, fontWeight: FontWeight.w700),
              ),
              onTap: () {
                Navigator.pop(sheetContext);
                _remove(row);
              },
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cover = _photos.isEmpty ? null : _photos.first;
    final rest = _photos.length > 1 ? _photos.sublist(1) : const [];

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new, color: _ink, size: 20),
          // The gallery as it now stands, so the vehicle page behind
          // this updates without refetching.
          onPressed: () => Navigator.pop(context, _photos),
        ),
        centerTitle: true,
        title: const Text(
          'Photos',
          style: TextStyle(
            color: _ink,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      body: RefreshIndicator(
        color: _gold,
        onRefresh: _reload,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
          children: [
            Row(
              children: [
                Text(
                  _photos.length == 1 ? '1 photo' : '${_photos.length} photos',
                  style: const TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    color: _ink,
                  ),
                ),
                const Spacer(),
                Flexible(
                  child: Text(
                    widget.vehicleName,
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14.5, color: _muted),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),

            if (cover == null)
              _emptyCover()
            else
              GestureDetector(
                onTap: () => _options(0),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: Stack(
                    children: [
                      AspectRatio(
                        aspectRatio: 4 / 3,
                        child: CachedNetworkImage(
                          imageUrl: _url(cover),
                          fit: BoxFit.cover,
                          width: double.infinity,
                          errorWidget: (_, _, _) =>
                              Container(color: const Color(0xFFEDEDED)),
                        ),
                      ),
                      Positioned(
                        top: 12,
                        left: 12,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            color: _gold,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: const Text(
                            'Cover',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: _ink,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

            const SizedBox(height: 12),

            // The rest, three across, with the add tile after the last
            // of them.
            //
            // The width is measured rather than stated: three squares
            // and two ten-point gaps have to come to exactly the
            // width the cover above them has, or the column reads as
            // two different grids.
            LayoutBuilder(
              builder: (context, constraints) {
                const gap = 10.0;
                final side = (constraints.maxWidth - gap * 2) / 3;

                return Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children: [
                    for (var i = 0; i < rest.length; i++)
                      GestureDetector(
                        // i + 1: the cover is index 0 and is not in
                        // this list.
                        onTap: () => _options(i + 1),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: CachedNetworkImage(
                            imageUrl: _url(rest[i] as Map<String, dynamic>),
                            width: side,
                            height: side,
                            fit: BoxFit.cover,
                            errorWidget: (_, _, _) =>
                                Container(color: const Color(0xFFEDEDED)),
                          ),
                        ),
                      ),
                    _addTile(side),
                  ],
                );
              },
            ),

            const SizedBox(height: 16),
            const Text(
              'Tap a photo to view it, set it as your cover or delete it. '
              'Your cover photo is the first thing people see on your '
              "car's public profile.",
              style: TextStyle(fontSize: 14.5, height: 1.4, color: _muted),
            ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: SizedBox(
          height: 56,
          child: ElevatedButton.icon(
            onPressed: _busy ? null : _add,
            icon: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: _ink,
                    ),
                  )
                : const Icon(Icons.photo_camera_outlined, size: 21),
            label: Text(
              _busy ? 'Working' : 'Add photos',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: _gold,
              foregroundColor: _ink,
              disabledBackgroundColor: _gold,
              disabledForegroundColor: _ink,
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

  Widget _emptyCover() {
    return GestureDetector(
      onTap: _busy ? null : _add,
      child: AspectRatio(
        aspectRatio: 4 / 3,
        child: CustomPaint(
          painter: const DashedBorder(radius: 18),
          child: const Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.add_a_photo_outlined, size: 30, color: _gold),
                SizedBox(height: 10),
                DlHeading('No photos yet', fontSize: 20, color: _ink),
                SizedBox(height: 4),
                Text(
                  'The first one you add becomes the cover.',
                  style: TextStyle(fontSize: 14, color: _muted),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _addTile(double side) {
    return GestureDetector(
      onTap: _busy ? null : _add,
      child: Container(
        width: side,
        height: side,
        // A cream fill under the dashed outline. An outline with
        // nothing inside it reads as a gap in the grid rather than as
        // the one square that does something.
        decoration: BoxDecoration(
          color: const Color(0xFFFAF7F1),
          borderRadius: BorderRadius.circular(14),
        ),
        child: CustomPaint(
          painter: const DashedBorder(radius: 14),
          child: const Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircleAvatar(
                  radius: 17,
                  backgroundColor: _ink,
                  child: Icon(Icons.add, size: 20, color: _gold),
                ),
                SizedBox(height: 6),
                Text(
                  'Add',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: _ink,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
