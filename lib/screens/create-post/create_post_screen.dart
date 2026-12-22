import 'package:drivelife/utils/image_decode.dart';
import 'package:drivelife/data/vehicle_suggestions.dart';
import 'dart:async';
import 'dart:io';
import 'package:drivelife/models/search_view_model.dart';
import 'package:drivelife/models/tagged_entity.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/providers/upload_post_provider.dart';
import 'package:drivelife/providers/user_provider.dart';
import 'package:drivelife/screens/search_user.dart';
import 'package:drivelife/screens/create-post/tag_entities_screen.dart';
import 'package:drivelife/services/media_compressor.dart';
import 'package:drivelife/services/upload_quality_prefs.dart';
import 'package:drivelife/screens/create-post/post_tagging_screen.dart';
import 'package:drivelife/config/feature_flags.dart';
import 'package:drivelife/services/media_location.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';
import 'package:fluttertagger/fluttertagger.dart';
import 'package:video_compress/video_compress.dart';
import 'package:google_places_flutter/google_places_flutter.dart';
import 'package:drivelife/providers/feature_tips_provider.dart';
import 'package:drivelife/screens/media_picker/media_picker_screen.dart';
import 'package:drivelife/widgets/feature_tip_target.dart';

class MediaItem {
  final File file;
  final bool isVideo;
  final num height;
  final num width;
  final Duration? duration;
  VideoPlayerController? videoController;

  /// The file as the picker handed it over, before compression.
  ///
  /// A picked photo goes into the grid straight away and is compressed
  /// afterwards, so this is what identifies it in between — the compressed
  /// copy has a different path, and the grid is free to be reordered or have
  /// items removed while the work is going on.
  final String sourcePath;

  /// True until compression has finished with it.
  final bool preparing;

  /// What the photo remembered: {lat, lng, taken_at}.
  ///
  /// Travels WITH the item rather than in a list beside it. An upload
  /// that fails is dropped rather than sent, so a parallel array would
  /// slip by one and put this photo's coordinates on the next one's row.
  final Map<String, dynamic>? meta;

  MediaItem({
    required this.file,
    required this.isVideo,
    this.height = 0,
    this.width = 0,
    this.duration,
    this.videoController,
    String? sourcePath,
    this.preparing = false,
    this.meta,
  }) : sourcePath = sourcePath ?? file.path;

  void dispose() {
    videoController?.dispose();
  }
}

class CreatePostScreen extends StatefulWidget {
  /// Open on the Spotted tab rather than Post.
  ///
  /// So "Add Vehicle Spot" in the Create menu lands somewhere that is
  /// already asking what you saw, instead of on a post form the user
  /// has to notice a toggle on.
  final bool startAsSpot;

  final String? associationId;
  final String? associationType;
  final String? associationLabel;

  /// Picture for the "POSTING TO" banner, when the caller has one.
  ///
  /// Without it a named destination falls back to the ⫽ glyph, which is
  /// the right placeholder for a club with no logo but reads as missing
  /// next to a vehicle that plainly has photographs.
  ///
  /// This is the only thing that populates the banner's picture — group
  /// posts never passed one and have always shown the glyph, so leaving
  /// it null is exactly the behaviour they had before.
  final String? associationImage;

  /// Open straight onto the photo picker, before the composer.
  ///
  /// On by default: the photo is the post, so choosing and checking it
  /// comes first and the caption is written about what you picked.
  ///
  /// Off for any caller that needs the composer immediately — and
  /// always off on the Spotted tab, which is a different kind of post.
  /// Turning it off is also the one-line way back to the old behaviour
  /// if this turns out to be wrong.
  final bool openPickerOnStart;

  const CreatePostScreen({
    this.startAsSpot = false,
    super.key,
    this.associationId,
    this.associationType,
    this.associationLabel,
    this.associationImage,
    this.openPickerOnStart = true,
  });

  @override
  State<CreatePostScreen> createState() => _CreatePostScreenState();
}

class _CreatePostScreenState extends State<CreatePostScreen> {
  /// Keeps feature tips off screen while the picker is covering this
  /// route. See the note where it is set, in initState.
  bool _tipsHeld = false;

  /// What the picker last handed back.
  ///
  /// Held so reopening it restores the same selection, order and crops.
  /// Without this the picker reopens blank, having kept only the count
  /// — which reads as having lost the photos.
  List<PickedMedia> _lastPick = const [];

  final TextEditingController _linkUrlController = TextEditingController();

  /// What was spotted, when the Spotted tab is showing.
  final TextEditingController _spotController = TextEditingController();

  /// Suggestions currently showing under the spot field.
  List<String> _spotSuggestions = const [];

  /// Whether this is a spot rather than an ordinary post.
  ///
  /// Only ever read through to `spottedVehicle` at submit time, so
  /// toggling back to Post cannot leave a vehicle name attached to an
  /// ordinary post — the server reads a non-null name as "this is a
  /// spot" and there is no second flag to disagree with.
  late bool _isSpot = widget.startAsSpot;
  final FlutterTaggerController _captionController = FlutterTaggerController();
  final ImagePicker _picker = ImagePicker();
  final PageController _pageController = PageController();
  Subscription? _compressSubscription;

  List<TaggedEntity> _taggedUsers = [];
  List<TaggedEntity> _taggedVehicles = [];
  List<TaggedEntity> _taggedEvents = [];

  /// Longest clip a post accepts. Must stay in step with the
  /// `maxDurationSeconds` sent to Cloudflare Stream by the
  /// create-stream-upload endpoint — Stream rejects the upload outright if the
  /// video runs past the value the direct-upload URL was minted with.
  static const Duration _maxVideoDuration = Duration(minutes: 2);

  bool _isUploading = false;
  double _uploadProgress = 0.0;
  String _uploadStatus = '';

  final List<MediaItem> _selectedMedia = [];
  int _currentPage = 0;
  final bool _isPosting = false;
  String? _linkType;
  Map<String, dynamic>? _associatedEntity;

  String? _activeHashtagQuery;
  bool _processingTag = false;

  /// Where each picked photo was taken, keyed on the path the picker
  /// handed over — [MediaItem.sourcePath], the one identifier that
  /// survives compression, so a photo still finds its reading after the
  /// file underneath it has been replaced by a compressed copy.
  ///
  /// A key whose reading has no location means that photo was checked
  /// and has none, AND says why. That is a different statement from an
  /// absent key, which means never checked.
  final Map<String, MediaLocationReading> _mediaLocations = {};

  /// When each picked photo was taken, keyed the same way.
  ///
  /// Separate from the reading because a photo can have a date and no
  /// location, or the reverse — and the date alone is still worth
  /// having: it is half of "what event was on here".
  final Map<String, DateTime> _takenAt = {};

  /// Whether the OS agreed to hand over location tags at all.
  ///
  /// Kept apart from the readings so a blanket refusal is not reported
  /// as "none of your photos have a location", which is the wrong
  /// conclusion to draw and the one that wasted a day last time.
  MediaLocationAccess _mediaLocationAccess = MediaLocationAccess.granted;

  // Tagged location
  String? _taggedLocationName;

  /// {question, options: [..]} when a poll has been attached, else null.
  ///
  /// Null is the whole of "this post has no poll": nothing is sent, nothing
  /// is written, and the post is exactly what it was before polls existed.
  Map<String, dynamic>? _poll;
  double? _taggedLat;
  double? _taggedLng;

  // Controller for the location sheet (lives across opens)
  final TextEditingController _locationController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _captionController.addListener(_autoFormatHashtags);

    print(
      'CreatePostScreen initialized with association: '
      'id=${widget.associationId}, '
      'type=${widget.associationType}, '
      'label=${widget.associationLabel}',
    );

    // Set the associated entity from constructor params
    if (widget.associationId != null && widget.associationType != null) {
      _associatedEntity = {
        'id': widget.associationId,
        'type': widget.associationType,
        'label': widget.associationLabel,
        'logo': widget.associationImage,
      };
    }

    // ── PHOTOS FIRST, THEN THE WORDS ─────────────────────────────────
    //
    // Opening straight onto the picker, so the shape of making a post
    // is: choose and check the photos, confirm, then write about them.
    // Landing on an empty composer and hunting for an add button gets
    // it backwards — the photo IS the post here.
    //
    // After the first frame, because the picker is pushed onto this
    // route and there is no Navigator to push onto during initState.
    //
    // Backing out of the picker with nothing chosen closes this screen
    // too, which is what "back" means when the picker is the first
    // thing you saw.
    if (widget.openPickerOnStart && !widget.startAsSpot) {
      // Tips are held back until the composer is actually on screen.
      // The picker covers this route, so a feature tip fired on first
      // build pops up over the photo grid pointing at a Poll button
      // nobody can see.
      _tipsHeld = true;

      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted) return;

        await _pickImagesWithPicker();

        if (!mounted) return;

        if (_selectedMedia.isEmpty && Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
          return;
        }

        // Released once the composer is the thing being looked at.
        // FeatureTipTarget re-reads autoShow on every build, so this
        // setState is what lets the tip schedule itself.
        setState(() => _tipsHeld = false);
      });
    }

    // Update this section 👇
    _compressSubscription = VideoCompress.compressProgress$.subscribe((
      progress,
    ) {
      if (mounted) {
        setState(() {
          _uploadProgress = progress / 100;
          _uploadStatus = 'Loading video: ${progress.toInt()}%';
        });
      }
    });
  }

  @override
  void dispose() {
    _captionController.removeListener(_autoFormatHashtags);
    _captionController.dispose();
    _linkUrlController.dispose();
    _spotController.dispose();
    _pageController.dispose();
    _locationController.dispose();

    // Add these lines 👇
    _compressSubscription?.unsubscribe();
    _compressSubscription = null;

    VideoCompress.cancelCompression();
    for (var media in _selectedMedia) {
      media.dispose();
    }
    super.dispose();
  }

  /// Entity types a post can be composed against.
  ///
  /// A track is a place in the same way a venue is — its own page, its own
  /// owners, its own feed — so it posts the same way. See
  /// _dl_place_posts() in php-api/endpoints/posts.php, which reads both
  /// through one query.
  static const Set<String> _entityTypes = {'club', 'venue', 'track'};

  /// True when this post is being created on behalf of an entity.
  /// Entity posts have looser requirements: media is optional, and
  /// per-media tagging (people/vehicles/events) is hidden.
  bool get _isEntityPost =>
      _associatedEntity != null &&
      _entityTypes.contains(_associatedEntity!['type']);

  /// True when the post is going somewhere with a name.
  ///
  /// Deliberately NOT [_isEntityPost]. That one means "posting AS a club",
  /// and it loosens the rules: media becomes optional and per-media
  /// tagging is hidden. A group post is made by a PERSON who happens to
  /// be posting into a group, so it keeps every normal requirement — it
  /// just has somewhere other than a profile to say it is going.
  ///
  /// Adding 'group' to _entityTypes would have fixed the label and
  /// quietly removed vehicle tagging from every group post.
  bool get _hasNamedDestination =>
      _associatedEntity != null &&
      ((_associatedEntity!['label'] as String?)?.trim().isNotEmpty ?? false);

  /// Banner naming the destination of the post. Entity posts show the
  /// club/venue logo and name; personal posts show the user's own avatar and
  /// "Your Profile", so the destination is always explicit.
  Widget _buildPostingToBanner() {
    final user = Provider.of<UserProvider>(context).user;

    final String label;
    final bool verified;
    final String? imageUrl;
    if (_hasNamedDestination) {
      label = _associatedEntity?['label'] ?? 'Group';
      verified = _associatedEntity?['verified'] == true;
      imageUrl = _associatedEntity?['logo'];
    } else {
      label = 'Your Profile';
      verified = user?.verified == true;
      imageUrl = user?.profileImage;
    }

    // Entity logos keep the rounded-square treatment; a person gets a circle,
    // matching how avatars read everywhere else in the app.
    final BorderRadius avatarRadius = _hasNamedDestination
        ? BorderRadius.circular(8)
        : BorderRadius.circular(16);

    final Widget avatarFallback = _hasNamedDestination
        ? const Text(
            '⫽',
            style: TextStyle(
              color: Color(0xFFC4A062),
              fontSize: 14,
              fontWeight: FontWeight.w900,
            ),
          )
        : Text(
            (user?.firstName.isNotEmpty ?? false)
                ? user!.firstName[0].toUpperCase()
                : '⫽',
            style: const TextStyle(
              color: Color(0xFFC4A062),
              fontSize: 14,
              fontWeight: FontWeight.w900,
            ),
          );

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0xFFFBF7EE),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFC4A062).withOpacity(0.15)),
        ),
        child: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: const Color(0xFF0B0B0B),
                borderRadius: avatarRadius,
              ),
              alignment: Alignment.center,
              clipBehavior: Clip.antiAlias,
              child: (imageUrl != null && imageUrl.isNotEmpty)
                  ? Image.network(
                      imageUrl,
                      fit: BoxFit.cover,
                      // Decoded for a 32pt box. Without this the SOURCE
                      // size is decoded and held, at four bytes a pixel.
                      cacheWidth: decodeWidthAt(context, 32),
                      width: 32,
                      height: 32,
                      errorBuilder: (_, __, ___) => avatarFallback,
                    )
                  : avatarFallback,
            ),
            const SizedBox(width: 10),

            // Label
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'POSTING TO',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFFC4A062),
                      letterSpacing: 0.5,
                      height: 1,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          label,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0B0B0B),
                            height: 1.2,
                          ),
                        ),
                      ),
                      // Verified badge if applicable
                      if (verified) ...[
                        const SizedBox(width: 4),
                        const Icon(
                          Icons.verified,
                          size: 14.5,
                          color: Color(0xFFC4A062),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _autoFormatHashtags() {
    if (_processingTag) return;

    final text = _captionController.text;
    final cursor = _captionController.selection.baseOffset;
    if (cursor <= 0) return;

    if (text[cursor - 1] != ' ') return;

    if (_activeHashtagQuery == null || _activeHashtagQuery!.isEmpty) return;

    final beforeCursor = text.substring(0, cursor - 1);
    if (!beforeCursor.endsWith('#$_activeHashtagQuery')) return;

    final hashtag = _activeHashtagQuery!;
    _activeHashtagQuery = null;

    _processingTag = true;
    _captionController.addTag(id: hashtag, name: hashtag);

    // Clear the suggestion overlay state so the list disappears
    captionSearchViewModel.hashtags.value = [];
    captionSearchViewModel.activeView.value = SearchResultView.none;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _processingTag = false;
    });
  }

  Future<File?> _compressVideo(File videoFile, UploadQuality quality) async {
    try {
      setState(() {
        _isUploading = true;
        _uploadProgress = 0.0;
        _uploadStatus = 'Loading video...';
      });

      final info = await VideoCompress.compressVideo(
        videoFile.path,
        // 1080p on high quality, 720p otherwise. frameRate is deliberately not
        // set: forcing 60 on a 30fps source spends bitrate on duplicated
        // frames instead of detail.
        quality: MediaCompressor.videoQualityFor(quality),
        deleteOrigin: false,
        includeAudio: true,
      );

      if (info != null && info.file != null) {
        return info.file!;
      }
      return null;
    } catch (e) {
      print('Error compressing video: $e');
      return null;
    } finally {
      if (mounted) {
        setState(() {
          _isUploading = false;
          _uploadProgress = 0.0;
          _uploadStatus = '';
        });
      }
    }
  }

  /// Ask which kind, then pick.
  ///
  /// Two separate flows rather than one mixed picker, because the
  /// platform pickers behave differently: images come back as a batch
  /// and compress in the background, a video is measured and possibly
  /// re-encoded one at a time. Choosing first is also how somebody
  /// picking ten photos avoids scrolling past every clip they own.
  ///
  /// Built on _addImages and _addVideo, which the mixed picker below
  /// also uses — the choice is the only thing that differs.
  /// Opens the picker. One grid, photos and videos together.
  ///
  /// ── THE "IMAGES OR VIDEOS?" SHEET IS GONE ────────────────────────
  ///
  /// It asked people to commit to a kind of media before they had seen
  /// any of it, and a post mixing a clip with photos meant going round
  /// twice. The picker lists both, badges the videos with their
  /// length, and returns whatever was chosen.
  Future<void> _pickMedia() async {
    if (_selectedMedia.length >= 10) {
      _showMessage('Maximum 10 items allowed');
      return;
    }

    try {
      await _pickImagesWithPicker();
    } catch (e) {
      if (mounted) {
        setState(() => _picking = false);
        _showMessage('Could not open the picker: $e', isError: true);
      }
    }
  }

  /// Opens the app's own picker and takes what comes back.
  ///
  /// ── WHY NOT image_picker ANY MORE ────────────────────────────────
  ///
  /// The system picker returns a list of files with no confirmation
  /// step, so a stray tap on a crowded grid was indistinguishable from
  /// a deliberate choice — which is how posts kept acquiring photos
  /// their authors had not meant to add. MediaPickerScreen shows every
  /// selection at size, in order, and lets it be removed before
  /// anything leaves the screen.
  ///
  /// Still picked at full fidelity: an untouched photo comes back as
  /// its own original file, so MediaCompressor still decides what to
  /// re-encode and nothing loses a generation on the way in.
  Future<void> _pickImagesWithPicker() async {
    // ── WHAT THE PICKER SHOULD ALREADY HAVE SELECTED ─────────────────
    //
    // Derived from what the composer is holding RIGHT NOW, not from
    // the last pick alone. Anything removed from the grid in between
    // drops out here on its own, so the picker cannot resurrect a
    // photo somebody just deleted.
    final held = _selectedMedia.map((m) => m.sourcePath).toList();
    final byPath = {for (final item in _lastPick) item.file.path: item};

    final initial = <PickedMedia>[
      for (final path in held)
        if (byPath[path] != null) byPath[path]!,
    ];

    // Held but not representable in the picker — nothing produces this
    // today, but it would still count against the ten.
    final opaque = held.length - initial.length;

    if (held.length >= 10 && initial.isEmpty) {
      _showMessage('Maximum 10 items allowed');
      return;
    }

    final picked = await MediaPickerScreen.open(
      context,
      // ── THE TOTAL, NOT WHAT IS LEFT ──────────────────────────────
      //
      // Passing the remainder is what made the picker say "you can
      // choose up to 9" on a ten-item post: with one already held it
      // was told its cap was 9, and reported that number as if it
      // were the limit. It now gets the real limit and the running
      // count, so it can enforce the first and say the second.
      maxSelection: 10,
      alreadySelected: opaque,
      confirmLabel: 'Next',
      title: 'New post',
      // One grid for both, rather than asking people to decide
      // between photos and videos before they have seen either.
      allowVideo: true,
      maxVideoDuration: _maxVideoDuration,
      initialSelection: initial,
    );

    if (picked == null || !mounted) return;

    _lastPick = picked;

    _recordLocations(picked);

    // ── REPLACE, NOT APPEND ──────────────────────────────────────────
    //
    // The picker was handed the current selection, so what comes back
    // IS the whole selection — appending it would duplicate every
    // photo already on the post.
    //
    // Reconciled by sourcePath, which survives compression, so an item
    // that was already prepared keeps its compressed file instead of
    // being put through it a second time. Only genuinely new items are
    // prepared.
    if (initial.isNotEmpty) {
      await _replaceSelection(picked, byPath);
      return;
    }

    // First pick on an empty composer: nothing to reconcile against.
    await _appendPicked(picked);
  }

  /// Files where the picker says each photo was taken.
  ///
  /// Read here because this is the last moment it is knowable: the
  /// asset is only in scope during the pick, and the compressor and
  /// Cloudflare both strip metadata further down. See PickedMedia.
  void _recordLocations(List<PickedMedia> picked) {
    _mediaLocationAccess = MediaLocationService.lastAccess;

    for (final item in picked) {
      _mediaLocations[item.file.path] =
          item.locationReading ??
          const MediaLocationReading(miss: MediaLocationMiss.notProbed);

      final taken = item.takenAt;
      if (taken != null) _takenAt[item.file.path] = taken;
    }

    // ── SECOND PASS: NAME THE PLACES ────────────────────────────────
    //
    // Deliberately not awaited above. The coordinates arrive with the
    // pick and the grid should not wait; reverse geocoding is a
    // per-photo round trip to the platform, so the labels fill in as
    // they land.
    //
    // Only the panel uses these names. The tagging itself goes off the
    // coordinates, which are already on their way to the server — so a
    // failed lookup here costs a line of text and nothing else.
    for (final item in picked) {
      final location = item.location;

      if (location == null || location.labelLoaded) continue;

      MediaLocationService.describe(location).then((label) {
        if (!mounted) return;

        // Re-read rather than captured: the tile may have been removed
        // while the lookup was out, and resurrecting its row would be
        // worse than losing a label.
        final held = _mediaLocations[item.file.path];
        final current = held?.location;

        if (held == null || current == null) return;

        setState(() {
          // Recorded even when the label is null, so a lookup that
          // legitimately finds nothing stops reading as still running.
          _mediaLocations[item.file.path] = held.withLocation(
            current.withLabel(label),
          );
        });
      });
    }
  }

  /// One photo's metadata for the server, or null when it has none.
  ///
  /// Most photos have none, which is normal rather than a failure — see
  /// MediaLocationMiss for the reasons.
  Map<String, dynamic>? _metaFor(MediaItem media) {
    final reading = _mediaLocations[media.sourcePath];
    final location = reading?.location;
    final taken = _takenAt[media.sourcePath];

    if (location == null && taken == null) return null;

    return {
      if (location != null) 'lat': location.latitude,
      if (location != null) 'lng': location.longitude,
      if (taken != null) 'taken_at': taken.toIso8601String(),
    };
  }

  /// Rebuilds the grid to match what the picker returned.
  Future<void> _replaceSelection(
    List<PickedMedia> picked,
    Map<String, PickedMedia> previouslyShown,
  ) async {
    final existing = {for (final m in _selectedMedia) m.sourcePath: m};

    // Anything the picker never knew about stays, and stays first.
    final kept = _selectedMedia
        .where((m) => !previouslyShown.containsKey(m.sourcePath))
        .toList();

    final rebuilt = <MediaItem>[...kept];
    final fresh = <String>[];

    for (final item in picked) {
      final reused = existing[item.file.path];

      if (reused != null) {
        rebuilt.add(reused);
        continue;
      }

      if (item.isVideo) {
        // Videos need measuring and possibly re-encoding, which
        // _addVideo already does properly. Added after the rebuild so
        // it lands on the real list.
        continue;
      }

      rebuilt.add(
        MediaItem(
          file: item.file,
          isVideo: false,
          preparing: true,
          sourcePath: item.file.path,
          height: 0,
          width: 0,
        ),
      );
      fresh.add(item.file.path);
    }

    if (!mounted) return;

    setState(() {
      _selectedMedia
        ..clear()
        ..addAll(rebuilt);
    });

    for (final item in picked) {
      if (!mounted) return;
      if (!item.isVideo) continue;
      if (existing.containsKey(item.file.path)) continue;

      await _addVideo(XFile(item.file.path));
    }

    if (fresh.isNotEmpty) await _prepareImages(fresh);
  }

  /// First pick: straight in, in the order they were chosen.
  ///
  /// ── ORDER IS THE CONTENT ─────────────────────────────────────────
  ///
  /// An earlier version took all the images and then all the videos,
  /// which quietly rewrote the running order and sent every clip to
  /// the end. It is what the carousel plays, so it has to survive.
  ///
  /// Consecutive images still go in one batch, because _addImages
  /// prepares a run together; a video just closes the current run.
  Future<void> _appendPicked(List<PickedMedia> picked) async {
    final run = <XFile>[];

    Future<void> flush() async {
      if (run.isEmpty) return;
      final batch = List<XFile>.from(run);
      run.clear();
      await _addImages(batch);
    }

    for (final item in picked) {
      if (!mounted) return;

      if (item.isVideo) {
        await flush();
        // One at a time: _addVideo measures, may re-encode and spins
        // up a controller to do it, and three at once is how a
        // mid-range phone runs out of memory.
        await _addVideo(XFile(item.file.path));
      } else {
        run.add(XFile(item.file.path));
      }
    }

    await flush();
  }

  /// Put picked images in the grid and start preparing them.
  ///
  /// Extracted so the mixed picker and the images-only path share it
  /// rather than keeping two copies of the ten-item rule.
  Future<void> _addImages(List<XFile> images) async {
    if (images.isEmpty) return;

    final remaining = 10 - _selectedMedia.length;
    if (remaining <= 0) {
      _showMessage('Maximum 10 items allowed');
      return;
    }

    final imagesToAdd = images.take(remaining).toList();

    // Into the grid immediately, as picked. Compression follows in the
    // background and each tile says it is still working — ten large
    // photos used to sit behind a blocking overlay that took its time
    // even appearing, with nothing to show the pick had registered.
    if (!mounted) return;
    setState(() {
      _selectedMedia.addAll([
        for (final image in imagesToAdd)
          MediaItem(file: File(image.path), isVideo: false, preparing: true),
      ]);
    });

    if (images.length > remaining) {
      _showMessage('Maximum 10 items allowed');
    }

    await _prepareImages(imagesToAdd.map((x) => x.path).toList());
  }

  /// Measure a picked video, compress it if it needs it, and add it.
  ///
  /// Lifted out of the old _pickMedia so the mixed picker can call
  /// it once per clip. One at a time on purpose: initialising a
  /// controller and possibly re-encoding is heavy, and doing three
  /// at once is how a mid-range phone runs out of memory.
  Future<void> _addVideo(XFile video) async {
    try {
      File file = File(video.path);

      // maxDuration above is a hint the picker may ignore — on Android it
      // trims rather than blocks, and some gallery apps skip it entirely —
      // so the real check happens here.
      final info = await VideoCompress.getMediaInfo(file.path);
      final seconds = info.duration == null
          ? null
          : (info.duration! / 1000).round();

      if (seconds != null && seconds > _maxVideoDuration.inSeconds) {
        _showMessage(
          'Please select a video shorter than '
          '${_maxVideoDuration.inMinutes} minutes ($seconds seconds)',
        );
        return;
      }

      // Only re-encode when the clip is actually above the tier's ceiling.
      // Cloudflare Stream transcodes its own renditions, so a local pass on
      // an already-modest video is a second generation for nothing.
      final quality = await UploadQualityPrefs.current();
      final needsCompression = MediaCompressor.shouldCompressVideo(
        quality: quality,
        width: info.width,
        height: info.height,
        bytes: info.filesize,
      );

      if (needsCompression) {
        final compressedFile = await _compressVideo(file, quality);
        if (compressedFile != null) {
          file = compressedFile;
        }
      }

      final controller = VideoPlayerController.file(file);
      await controller.initialize();

      final mediaItem = MediaItem(
        file: file,
        isVideo: true,
        height: controller.value.size.height,
        width: controller.value.size.width,
        duration: controller.value.duration,
        videoController: controller,
        // ── THE PICKER'S PATH, NOT THE COMPRESSED ONE ───────────────
        //
        // `file` above may have been replaced by a re-encoded copy, so
        // letting sourcePath default to it loses the only id the picker
        // and the grid share. A video then failed to reconcile: it
        // would not come back preselected on reopening, and re-picking
        // the same clip added it a second time.
        sourcePath: video.path,
      );

      if (mounted) {
        setState(() {
          _selectedMedia.add(mediaItem);
        });
      }
    } catch (e) {
      debugPrint('[CreatePost] could not add video: $e');
      if (mounted) {
        _showMessage('Could not add that video', isError: true);
      }
    }
  }

  /// Compresses freshly picked photos, replacing each tile as it finishes.
  ///
  /// Matched back by [MediaItem.sourcePath] rather than by index: the grid is
  /// live while this runs, so the photo at position 3 when it started may not
  /// be the photo at position 3 when it lands — or may have been removed.
  Future<void> _prepareImages(List<String> paths) async {
    final quality = await UploadQualityPrefs.current();

    for (final path in paths) {
      if (!mounted) return;

      // Removed while waiting. Nothing to compress, and nothing to put back.
      if (!_selectedMedia.any((m) => m.sourcePath == path)) continue;

      try {
        final result = await MediaCompressor.compressImage(
          File(path),
          quality: quality,
        );

        if (!mounted) return;

        final at = _selectedMedia.indexWhere((m) => m.sourcePath == path);
        if (at < 0) continue;

        setState(() {
          _selectedMedia[at] = MediaItem(
            file: result.file,
            isVideo: false,
            height: result.size?.height ?? 0,
            width: result.size?.width ?? 0,
            sourcePath: path,
          );
        });
      } catch (e) {
        if (!mounted) return;

        // The original uploads perfectly well; it is only larger. Dropping the
        // photo over a failed compression would lose the user's pick for a
        // reason that does not stop the post.
        final at = _selectedMedia.indexWhere((m) => m.sourcePath == path);
        if (at < 0) continue;

        setState(() {
          _selectedMedia[at] = MediaItem(
            file: File(path),
            isVideo: false,
            sourcePath: path,
          );
        });
      }
    }
  }

  /// True from opening the picker until it hands the files over.
  ///
  /// image_picker copies every chosen file before it returns, and no Dart runs
  /// while it does — so this has to be set BEFORE the call to be on screen
  /// when the picker dismisses. On Android the picker closes the moment you
  /// tap Done and the copying happens after, which is the stretch where
  /// nothing at all said the tap had registered.
  ///
  /// Inline in the media heading rather than the full-screen overlay this
  /// replaced: a modal thrown up before the picker even opens claims to be
  /// preparing photos nobody has chosen yet.
  bool _picking = false;

  /// True while any picked photo is still being compressed.
  bool get _preparing => _selectedMedia.any((m) => m.preparing);

  /// How many of the strip are ready to post.
  int get _preparedCount => _selectedMedia.where((m) => !m.preparing).length;

  void _removeMedia(int index) {
    final media = _selectedMedia[index];
    media.dispose();

    setState(() {
      _selectedMedia.removeAt(index);

      _taggedUsers.removeWhere((tag) => tag.index == index);
      _taggedVehicles.removeWhere((tag) => tag.index == index);
      _taggedEvents.removeWhere((tag) => tag.index == index);

      _taggedUsers = _updateTagIndices(_taggedUsers, index);
      _taggedVehicles = _updateTagIndices(_taggedVehicles, index);
      _taggedEvents = _updateTagIndices(_taggedEvents, index);

      if (_currentPage >= _selectedMedia.length && _currentPage > 0) {
        _currentPage = _selectedMedia.length - 1;
        _pageController.jumpToPage(_currentPage);
      }
    });
  }

  List<TaggedEntity> _updateTagIndices(
    List<TaggedEntity> tags,
    int removedIndex,
  ) {
    return tags.map((tag) {
      if (tag.index > removedIndex) {
        return TaggedEntity(
          index: tag.index - 1,
          id: tag.id,
          type: tag.type,
          label: tag.label,
          x: tag.x,
          y: tag.y,
          imageUrl: tag.imageUrl,
        );
      }
      return tag;
    }).toList();
  }

  void _showMessage(String message, {bool isError = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? Colors.red : null,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  /// Post or Spotted, as two halves of one control.
  ///
  /// A segmented pair rather than a checkbox because it changes what
  /// the whole screen is for — the title, the prompt and the first
  /// field all follow it. A tick box reads as an option on a post;
  /// this reads as a choice between two things to make.
  Widget _buildSpotToggle() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: const Color(0xFFF2F2F2),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Expanded(child: _spotTab(label: 'Post', spot: false)),
            Expanded(child: _spotTab(label: 'Spotted', spot: true)),
          ],
        ),
      ),
    );
  }

  Widget _spotTab({required String label, required bool spot}) {
    final selected = _isSpot == spot;

    return GestureDetector(
      onTap: () {
        if (_isSpot == spot) return;

        setState(() => _isSpot = spot);

        // Cleared on the way back to Post, not just ignored. Leaving
        // the text behind means a half-typed car name reappears if the
        // user flips to Spotted again later and does not notice it.
        if (!spot) {
          _spotController.clear();
          _spotSuggestions = const [];
        }
      },
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        height: 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            // The Spotted tab outlines itself in gold when chosen, so
            // the difference between the two modes is visible at a
            // glance rather than only in the title.
            color: selected && spot
                ? const Color(0xFFAE9159)
                : Colors.transparent,
            width: 1.6,
          ),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.06),
                    blurRadius: 6,
                    offset: const Offset(0, 1),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              spot ? Icons.photo_camera_outlined : Icons.chat_bubble_outline,
              size: 17,
              color: selected ? const Color(0xFF0B0B0B) : Colors.grey.shade500,
            ),
            const SizedBox(width: 7),
            Text(
              label,
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
                color: selected
                    ? const Color(0xFF0B0B0B)
                    : Colors.grey.shade500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// "What did you spot?"
  ///
  /// Dark, because it is the one field that makes this a spot rather
  /// than a post, and it should not look like another optional box.
  Widget _buildSpotField() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        decoration: BoxDecoration(
          color: const Color(0xFF0B0B0B),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'WHAT DID YOU SPOT?',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 1,
                color: Color(0xFFAE9159),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _spotController,
              textCapitalization: TextCapitalization.words,
              style: const TextStyle(fontSize: 15.5, color: Colors.white),
              // Rebuilds so Next enables the moment there is a name,
              // and re-runs the suggestions against what is now typed.
              onChanged: (value) =>
                  setState(() => _spotSuggestions = suggestVehicles(value)),
              decoration: InputDecoration(
                hintText: 'Make & model, e.g. Porsche Carrera GT',
                hintStyle: TextStyle(color: Colors.grey.shade600),
                prefixIcon: Icon(
                  Icons.search,
                  size: 20,
                  color: Colors.grey.shade600,
                ),
                filled: true,
                fillColor: const Color(0xFF1E1E21),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 14,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(11),
                  borderSide: BorderSide.none,
                ),
              ),
            ),

            // Suggestions, inside the dark panel so they read as part
            // of the same question rather than a dropdown floating
            // over the form.
            if (_spotSuggestions.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final name in _spotSuggestions)
                    GestureDetector(
                      onTap: () {
                        _spotController.text = name;
                        // Caret to the end, or the next keystroke lands
                        // in the middle of the name just inserted.
                        _spotController.selection = TextSelection.collapsed(
                          offset: name.length,
                        );

                        // Cleared on pick: leaving them up invites a
                        // second tap that replaces the first choice.
                        setState(() => _spotSuggestions = const []);
                        FocusScope.of(context).unfocus();
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF2A2A2E),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          name,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _createPost() async {
    if (_selectedMedia.isEmpty && !_isEntityPost) {
      _showMessage('Please select at least one image or video', isError: true);
      return;
    }

    // A spot without a car is just a post. The name is the ONLY thing
    // that makes it a spot — there is no separate flag on the server —
    // so an empty one would silently save as an ordinary post and the
    // 300 points would not arrive.
    if (_isSpot && _spotController.text.trim().isEmpty) {
      _showMessage('Tell us what you spotted', isError: true);
      return;
    }

    // For club posts with no media, require at least a caption
    if (_isEntityPost &&
        _selectedMedia.isEmpty &&
        _captionController.text.trim().isEmpty) {
      _showMessage('Please add a caption or media', isError: true);
      return;
    }

    if (_linkType != null && _linkUrlController.text.trim().isEmpty) {
      _showMessage('Please enter a link URL', isError: true);
      return;
    }

    final userProvider = Provider.of<UserProvider>(context, listen: false);
    final user = userProvider.user;

    if (user == null) {
      _showMessage('User not found', isError: true);
      return;
    }

    final userId = int.parse(user.id.toString());

    // Generate unique upload ID
    final uploadId = 'upload_${DateTime.now().millisecondsSinceEpoch}';

    final allTags = _captionController.tags;

    final mentionedUsers = <Map<String, dynamic>>[];
    final mentionedHashtags = <Map<String, dynamic>>[];

    for (final tag in allTags) {
      if (tag.triggerCharacter == '@') {
        mentionedUsers.add({
          'entity_id': tag.id,
          'entity_type': 'user',
          'text': tag.text,
        });
      } else if (tag.triggerCharacter == '#') {
        mentionedHashtags.add({
          'entity_id': tag.id,
          'entity_type': 'hashtag',
          'text': tag.text,
        });
      }
    }

    // Prepare upload data
    final uploadData = UploadPostData(
      id: uploadId,
      mediaFiles: _selectedMedia.map((m) => m.file).toList(),
      isVideoList: _selectedMedia.map((m) => m.isVideo).toList(),
      caption: _captionController.formattedText,
      // Only when the Spotted tab is the one showing. Switching back to
      // Post must not leave a vehicle name attached to an ordinary
      // post — the server would read that as a spot.
      spottedVehicle: _isSpot ? _spotController.text.trim() : null,
      location: _taggedLocationName != null
          ? {
              'name': _taggedLocationName!,
              if (_taggedLat != null) 'lat': _taggedLat,
              if (_taggedLng != null) 'lng': _taggedLng,
            }
          : null,
      poll: _poll,
      linkType: _linkType,
      linkUrl: _linkUrlController.text.trim().isNotEmpty
          ? _linkUrlController.text.trim()
          : null,
      taggedUsers: _taggedUsers,
      taggedVehicles: _taggedVehicles,
      taggedEvents: _taggedEvents,
      // Read off the photos at pick time, which is the only moment it is
      // readable — the crop, the compressor and the CDN all strip EXIF.
      // It goes to the server with the post because the review may happen
      // later, from a notification, in a process that no longer exists.
      mediaMeta: _selectedMedia.map(_metaFor).toList(),
      userId: userId,
      mentionedHashtags: mentionedHashtags,
      mentionedUsers: mentionedUsers,
      association: _associatedEntity != null
          ? {'id': _associatedEntity!['id'], 'type': _associatedEntity!['type']}
          : null,
    );

    // Start background upload
    if (mounted) {
      final userProvider = Provider.of<UserProvider>(context, listen: false);

      Provider.of<UploadPostProvider>(
        context,
        listen: false,
      ).startUpload(uploadData, userProvider);
    }

    // On to the upload step. pushReplacement, not push: going back from
    // there should return to the feed, not to a composer whose post is
    // already uploading.
    //
    // The upload runs in the provider either way, so leaving that screen
    // — or never reaching it — still publishes the post. What it costs is
    // the tag review, which is why it offers to tell them later.
    if (mounted) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => PostTaggingScreen(uploadId: uploadId),
        ),
      );
      return;
    }
  }

  void _openMediaPreview({required int initialIndex}) {
    Navigator.of(context).push(
      PageRouteBuilder(
        opaque: false,
        barrierColor: Colors.black,
        transitionDuration: const Duration(milliseconds: 220),
        reverseTransitionDuration: const Duration(milliseconds: 180),
        pageBuilder: (_, animation, __) {
          return FadeTransition(
            opacity: animation,
            child: _MediaPreviewScreen(
              media: _selectedMedia,
              initialIndex: initialIndex,
              onRemoveAt: (i) {
                _removeMedia(i);
              },
            ),
          );
        },
      ),
    );
  }

  Widget _buildMediaStrip(ThemeProvider theme) {
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Heading row — only shown when media exists
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'MEDIA',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF8A8A8A),
                    letterSpacing: 0.5,
                  ),
                ),
                if (_picking || _preparing)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Color(0xFFAE9159),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        // Before the picker hands anything over there is no
                        // count to give, so it says what it is doing instead.
                        _picking
                            ? 'Preparing photos…'
                            : 'Processing $_preparedCount'
                                  ' of ${_selectedMedia.length}',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFF8A8A8A),
                        ),
                      ),
                    ],
                  )
                else
                  Text.rich(
                    TextSpan(
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF8A8A8A),
                      ),
                      children: [
                        TextSpan(
                          text: '${_selectedMedia.length}',
                          style: const TextStyle(color: Color(0xFF0B0B0B)),
                        ),
                        const TextSpan(text: ' / 10'),
                      ],
                    ),
                  ),
              ],
            ),
          ),

          // Horizontal scroll of tiles
          SizedBox(
            height: 140,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                for (int i = 0; i < _selectedMedia.length; i++) ...[
                  GestureDetector(
                    onTap: () => _openMediaPreview(initialIndex: i),
                    child: _MediaTile(
                      item: _selectedMedia[i],
                      onRemove: () => _removeMedia(i),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],

                // "Add" tile — only show if under the cap
                if (_selectedMedia.length < 10)
                  _MediaAddTile(onTap: _pickMedia),
              ],
            ),
          ),

          if (FeatureFlags.mediaLocationDebug) _buildMediaLocationsDebug(),
        ],
      ),
    );
  }

  /// TEMPORARY, behind [FeatureFlags.mediaLocationDebug]. What each
  /// picked photo's GPS tag turned out to be.
  ///
  /// Shows the MISSES as prominently as the hits, because the misses
  /// are the finding: the question this is here to answer is what share
  /// of real photos carry a usable tag, and a panel that listed only
  /// the successes would make any camera roll look fully tagged.
  Widget _buildMediaLocationsDebug() {
    if (_selectedMedia.isEmpty) return const SizedBox.shrink();

    // Only the items that actually came through the picker can have a
    // reading. Anything else has not been checked, and saying so beats
    // implying it has no location.
    final rows =
        <
          ({
            int number,
            MediaLocationReading? reading,
            DateTime? takenAt,
            bool isVideo,
            Duration? duration,
          })
        >[];

    for (var i = 0; i < _selectedMedia.length; i++) {
      final media = _selectedMedia[i];
      final path = media.sourcePath;

      rows.add((
        number: i + 1,
        reading: _mediaLocations[path],
        takenAt: _takenAt[path],
        // Marked, because a video reaching this panel with no location
        // is a different finding from a photo doing the same. A photo
        // has EXIF left to try; a video has nothing after the gallery
        // record, so "no location" there is final rather than a step.
        isVideo: media.isVideo,
        duration: media.duration,
      ));
    }

    final checked = rows.where((r) => r.reading != null).length;
    final tagged = rows.where((r) => r.reading?.hasLocation ?? false).length;

    final blocked =
        _mediaLocationAccess != MediaLocationAccess.granted &&
        _mediaLocationAccess != MediaLocationAccess.unavailable;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFFF7F5F0),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFE3DED2)),
        ),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.science_outlined,
                  size: 14,
                  color: Color(0xFFAE9159),
                ),
                const SizedBox(width: 6),
                const Expanded(
                  child: Text(
                    'LOCATION TEST',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF8A7A52),
                      letterSpacing: 0.5,
                    ),
                  ),
                ),
                Text(
                  '$tagged of $checked tagged',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF8A8A8A),
                  ),
                ),
              ],
            ),

            if (blocked) ...[
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: const [
                  Icon(
                    Icons.warning_amber_rounded,
                    size: 14,
                    color: Color(0xFFB4541E),
                  ),
                  SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Location permission is not granted, so the system is '
                      'hiding every tag. Nothing below means these photos '
                      'are untagged.',
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.35,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFFB4541E),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _fixMediaLocationAccess,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 0,
                    ),
                    minimumSize: const Size(0, 30),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    backgroundColor: const Color(0xFFB4541E),
                    foregroundColor: Colors.white,
                  ),
                  child: Text(
                    _mediaLocationAccess ==
                            MediaLocationAccess.permanentlyDenied
                        ? 'Open settings'
                        : 'Allow location access',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
            ],

            const SizedBox(height: 4),

            for (final row in rows)
              _MediaLocationRow(
                number: row.number,
                reading: row.reading,
                takenAt: row.takenAt,
                isVideo: row.isVideo,
                duration: row.duration,
              ),
          ],
        ),
      ),
    );
  }

  /// TEMPORARY, behind [FeatureFlags.mediaLocationDebug]. Asks again
  /// for location access, or sends them to settings if it is too late
  /// to ask.
  Future<void> _fixMediaLocationAccess() async {
    if (_mediaLocationAccess == MediaLocationAccess.permanentlyDenied) {
      await MediaLocationService.openSettings();
      // No result to wait for: Android gives nothing back from the
      // settings screen, so the state is re-read on the next pick.
      return;
    }

    final access = await MediaLocationService.ensureAccess();
    if (!mounted) return;

    setState(() => _mediaLocationAccess = access);

    if (access == MediaLocationAccess.granted) {
      _showMessage('Granted. Re-pick the photos to read their locations.');
    }
  }

  Widget _buildPeopleTagsRow() {
    if (_taggedUsers.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Text(
              'WITH',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: Color(0xFF8A8A8A),
                letterSpacing: 0.5,
              ),
            ),
          ),
          SizedBox(
            height: 32,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                for (final user in _taggedUsers) ...[
                  _PeopleTagChip(
                    name: user.label,
                    avatarUrl: user.imageUrl,
                    onRemove: () => setState(() => _taggedUsers.remove(user)),
                  ),
                  const SizedBox(width: 8),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Attaches, edits or removes the post's poll.
  ///
  /// The sheet pops null when it was dismissed without deciding anything, an
  /// empty map to mean "take the poll off", and the poll itself otherwise —
  /// so backing out of an edit cannot silently delete what was there.
  Future<void> _openPollSheet() async {
    final result = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => _PollSheet(initial: _poll),
    );

    if (result == null || !mounted) return;

    setState(() => _poll = result.isEmpty ? null : result);
  }

  Widget _buildContextTagsRow() {
    final chips = <_TagChipData>[];

    // Location
    if (_taggedLocationName != null && _taggedLocationName!.isNotEmpty) {
      chips.add(
        _TagChipData(
          icon: Icons.location_on_outlined,
          label: _taggedLocationName!,
          onRemove: () => setState(() {
            _taggedLocationName = null;
            _taggedLat = null;
            _taggedLng = null;
            _locationController.clear();
          }),
        ),
      );
    }

    // Poll
    if (_poll != null) {
      final question = '${_poll!['question'] ?? ''}';

      chips.add(
        _TagChipData(
          icon: Icons.poll_outlined,
          label: question.isEmpty ? 'Poll' : question,
          onRemove: () => setState(() => _poll = null),
        ),
      );
    }

    // Tagged event(s)
    for (final event in _taggedEvents) {
      chips.add(
        _TagChipData(
          icon: Icons.calendar_today_outlined,
          label: event.label,
          onRemove: () => setState(() => _taggedEvents.remove(event)),
        ),
      );
    }

    // Tagged car(s)
    for (final car in _taggedVehicles) {
      chips.add(
        _TagChipData(
          icon: Icons.directions_car_outlined,
          label: car.label,
          onRemove: () => setState(() => _taggedVehicles.remove(car)),
        ),
      );
    }

    // Link
    if (_linkUrlController.text.trim().isNotEmpty) {
      chips.add(
        _TagChipData(
          icon: Icons.link,
          label: _linkType == 'video' ? 'Video link' : 'Website link',
          onRemove: () => setState(() {
            _linkUrlController.clear();
            _linkType = null;
          }),
        ),
      );
    }

    if (chips.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Text(
              'TAGS',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: Color(0xFF8A8A8A),
                letterSpacing: 0.5,
              ),
            ),
          ),
          SizedBox(
            height: 32,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                for (final chip in chips) ...[
                  _ContextTagChip(data: chip),
                  const SizedBox(width: 8),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomToolbar() {
    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: Color(0xFFF5F5F5), width: 1)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          // Equal COLUMNS, not equal gaps.
          //
          // spaceEvenly spreads the space between the buttons evenly,
          // which only looks even if the buttons are the same width —
          // and they are not: "Location" is half as wide again as
          // "Link". The result was four items that drifted left.
          //
          // An Expanded each gives every button the same slice of the
          // row and centres its label in it, so the icons line up on a
          // regular pitch whatever the words are.
          child: Row(
            children: [
              // Photo and Video have gone. The Add tile in the media
              // grid above does both now, so these were a second route
              // to the same picker — and two of them implied a choice
              // that does not exist, since a post can hold a mix.
              Expanded(
                child: _ToolButton(
                  icon: Icons.location_on_outlined,
                  label: 'Location',
                  onTap: _openLocationSheet,
                ),
              ),
              // if (!_isEntityPost) ...[
              Expanded(
                child: _ToolButton(
                  icon: Icons.calendar_today_outlined,
                  label: 'Event',
                  onTap: () => _handleTagEntity('events'),
                ),
              ),
              // Car and People moved to step 2, after posting: a plate can
              // only be read once the images are uploaded, so tagging them
              // here meant doing by hand what the scan now does. Event stays —
              // there is nothing to detect about an event.
              //
              // _handleTagEntity still serves 'events', and TagEntitiesScreen
              // is untouched, so restoring these is a matter of putting the
              // two buttons back.

              // ],
              Expanded(
                // Expanded OUTSIDE the tip target, so the highlight it
                // draws covers the whole slot rather than just the
                // button's own width.
                child: FeatureTipTarget(
                  tip: FeatureTips.poll,
                  // Held while the picker is up: a tip pointing at a
                  // button hidden behind the photo grid is just a
                  // popup with no referent.
                  autoShow: !_tipsHeld,
                  child: _ToolButton(
                    icon: Icons.poll_outlined,
                    label: 'Poll',
                    onTap: _openPollSheet,
                  ),
                ),
              ),
              Expanded(
                child: _ToolButton(
                  icon: Icons.link,
                  label: 'Link',
                  onTap: _openLinkSheet,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openLocationSheet() {
    // Pre-fill with existing tagged location, if any
    _locationController.text = _taggedLocationName ?? '';

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => _LocationPickerSheet(
        controller: _locationController,
        currentLat: _taggedLat,
        currentLng: _taggedLng,
        onSave: (name, lat, lng) {
          setState(() {
            _taggedLocationName = name;
            _taggedLat = lat;
            _taggedLng = lng;
          });
        },
        onClear: () {
          setState(() {
            _taggedLocationName = null;
            _taggedLat = null;
            _taggedLng = null;
          });
          _locationController.clear();
        },
      ),
    );
  }

  void _handleTagEntity(String entityType) async {
    if (_selectedMedia.isEmpty) {
      _showMessage('Please add media first', isError: true);
      return;
    }

    final tags = entityType == 'users'
        ? _taggedUsers
        : entityType == 'car'
        ? _taggedVehicles
        : _taggedEvents;

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => TagEntitiesScreen(
          media: _selectedMedia,
          entityType: entityType,
          existingTags: tags,
          onTagsUpdated: (updated) {
            setState(() {
              if (entityType == 'users') {
                _taggedUsers = updated;
              } else if (entityType == 'car') {
                _taggedVehicles = updated;
              } else {
                _taggedEvents = updated;
              }
            });
          },
        ),
      ),
    );
  }

  void _openLinkSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => _LinkSheet(
        initialType: _linkType ?? 'video',
        initialUrl: _linkUrlController.text,
        onSave: (type, url) {
          setState(() {
            _linkType = type;
            _linkUrlController.text = url;
          });
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    // ── BACK GOES TO THE PHOTOS, NOT OUT ─────────────────────────────
    //
    // The picker is step one and this is step two, so "back" means
    // "let me change the photos" — add, remove, re-order, re-crop. The
    // selection is handed straight back to it, so nothing is lost
    // going either way.
    //
    // Leaving the post entirely is Cancel, top left, which is already
    // there and unchanged. That split is deliberate: a swipe is easy
    // to do by accident and must not throw away a written caption,
    // whereas Cancel is deliberate.
    //
    // Only when the picker opened this screen in the first place. A
    // caller that jumped straight to the composer has no picker behind
    // it, and back must still mean back.
    final reopenPickerOnBack = widget.openPickerOnStart && !widget.startAsSpot;

    return PopScope(
      canPop: !reopenPickerOnBack,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || !reopenPickerOnBack || !mounted) return;
        await _pickImagesWithPicker();
      },
      child: _scaffold(theme),
    );
  }

  Widget _scaffold(ThemeProvider theme) {
    return Scaffold(
      backgroundColor: theme.backgroundColor,
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(56),
        child: SafeArea(
          bottom: false,
          child: Container(
            height: 56,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(
                bottom: BorderSide(color: Color(0xFFF5F5F5), width: 1),
              ),
            ),
            child: Row(
              children: [
                // Cancel — text button left
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    foregroundColor: const Color(0xFF0B0B0B),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text(
                    'Cancel',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                ),

                // Title — centered via Expanded + center alignment
                Expanded(
                  child: Center(
                    child: Text(
                      _isSpot ? 'New spot' : 'New post',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0B0B0B),
                      ),
                    ),
                  ),
                ),

                // Next — gold pill right
                GestureDetector(
                  // Held while photos are still compressing: going on would
                  // upload the originals, which is what the compression is
                  // there to avoid.
                  onTap: (_isPosting || _preparing) ? null : _createPost,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: (_isPosting || _preparing)
                          ? Colors.grey.shade300
                          : const Color(0xFFC4A062),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: (_isPosting || _preparing)
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        // "Next", not "Post": this opens the tagging step,
                        // and calling it Post implied the tagging that
                        // follows had already been skipped.
                        : const Text(
                            'Next',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      body: Stack(
        children: [
          SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildSpotToggle(),
                _buildPostingToBanner(),
                if (_isSpot) _buildSpotField(),

                // The caption box has no margin of its own, so without
                // this it sits directly under whatever precedes it —
                // and against the dark spot panel it read as part of
                // the same control rather than the next question.
                const SizedBox(height: 16),

                Padding(
                  padding: const EdgeInsets.all(0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ValueListenableBuilder<SearchResultView>(
                        valueListenable: captionSearchViewModel.activeView,
                        builder: (_, view, __) {
                          return FlutterTagger(
                            controller: _captionController,
                            searchRegex: RegExp(r'\w+'),
                            triggerCharactersRegex: RegExp(r'[@#]'),
                            onSearch: (query, triggerCharacter) {
                              if (triggerCharacter == "@") {
                                captionSearchViewModel.searchUser(query);
                              }
                              if (triggerCharacter == "#") {
                                _activeHashtagQuery = query; // track it
                                captionSearchViewModel.searchHashtag(query);
                              }
                            },
                            triggerCharacterAndStyles: {
                              '@': TextStyle(
                                color: theme.primaryColor,
                                fontWeight: FontWeight.w600,
                              ),
                              '#': TextStyle(
                                color: theme.primaryColor,
                                fontWeight: FontWeight.w600,
                              ),
                            },
                            overlayPosition: OverlayPosition.bottom,
                            triggerStrategy: TriggerStrategy.eager,
                            tagTextFormatter: (id, tag, triggerCharacter) =>
                                '$triggerCharacter$id#$tag#',
                            // overlayHeight: 200,
                            // overlayHeight: view == SearchResultView.hashtag
                            //     ? 52.0
                            //     : 200.0, // 👈
                            overlayHeight: 0,
                            // overlay: SearchResultOverlay(
                            //   tagController: _captionController,
                            //   animation: const AlwaysStoppedAnimation(
                            //     Offset.zero,
                            //   ),
                            // ),
                            overlay: const SizedBox.shrink(),
                            builder: (context, textFieldKey) {
                              return TapRegion(
                                onTapOutside: (event) {
                                  FocusScope.of(context).unfocus();
                                  captionSearchViewModel.activeView.value =
                                      SearchResultView.none;
                                },
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.center,
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 16,
                                        vertical: 4,
                                      ),
                                      child: Container(
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFF8F8F8),
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                        ),
                                        padding: const EdgeInsets.all(12),
                                        child: TextField(
                                          key: textFieldKey,
                                          controller: _captionController,
                                          maxLines: 8,
                                          minLines: 5,
                                          maxLength: 2000,
                                          keyboardType: TextInputType.multiline,
                                          textCapitalization:
                                              TextCapitalization.sentences,
                                          style: const TextStyle(
                                            fontSize: 17,
                                            color: Color(0xFF0B0B0B),
                                            height: 1.45,
                                          ),
                                          decoration: const InputDecoration(
                                            hintText: "What's on your mind?",
                                            hintStyle: TextStyle(
                                              color: Color(0xFFB5B5B5),
                                              fontSize: 17,
                                              fontWeight: FontWeight.w400,
                                            ),
                                            border: InputBorder.none,
                                            enabledBorder: InputBorder.none,
                                            focusedBorder: InputBorder.none,
                                            disabledBorder: InputBorder.none,
                                            contentPadding: EdgeInsets.zero,
                                            counterText: '',
                                            isCollapsed: true,
                                          ),
                                        ),
                                      ),
                                    ),

                                    // Overlay shares the same group → tapping it counts as "inside"
                                    ValueListenableBuilder<SearchResultView>(
                                      valueListenable:
                                          captionSearchViewModel.activeView,
                                      builder: (_, view, __) {
                                        if (view == SearchResultView.none) {
                                          return const SizedBox.shrink();
                                        }
                                        return SearchResultOverlay(
                                          tagController: _captionController,
                                          animation:
                                              const AlwaysStoppedAnimation(
                                                Offset.zero,
                                              ),
                                        );
                                      },
                                    ),
                                  ],
                                ),
                              );
                            },
                          );
                        },
                      ),
                    ],
                  ),
                ),

                _buildMediaStrip(theme),

                // Tags row — context tags (location, event, car, link)
                _buildContextTagsRow(),

                // With row — tagged people
                _buildPeopleTagsRow(),
              ],
            ),
          ),

          if (_isUploading)
            Container(
              color: Colors.black87,
              child: Center(
                child: Container(
                  margin: const EdgeInsets.all(32),
                  padding: const EdgeInsets.all(32),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 80,
                        height: 80,
                        child: CircularProgressIndicator(
                          value: _uploadProgress,
                          strokeWidth: 8,
                          backgroundColor: Colors.grey.shade200,
                          valueColor: const AlwaysStoppedAnimation<Color>(
                            Color(0xFFAE9159),
                          ),
                        ),
                      ),
                      const SizedBox(height: 24),
                      Text(
                        '${(_uploadProgress * 100).toInt()}%',
                        style: const TextStyle(
                          fontSize: 32,
                          fontWeight: FontWeight.bold,
                          color: Colors.black87,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        _uploadStatus,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 15,
                          color: Colors.grey.shade600,
                        ),
                      ),
                      const SizedBox(height: 24),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: LinearProgressIndicator(
                          value: _uploadProgress,
                          minHeight: 8,
                          backgroundColor: Colors.grey.shade200,
                          valueColor: const AlwaysStoppedAnimation<Color>(
                            Color(0xFFAE9159),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

          // Positioned(
          //   left: 0,
          //   right: 0,
          //   bottom: 0,
          //   child: _buildBottomToolbar(),
          // ),
        ],
      ),
      bottomNavigationBar: _buildBottomToolbar(),
    );
  }
}

class _MediaTile extends StatelessWidget {
  final MediaItem item;
  final VoidCallback onRemove;

  const _MediaTile({required this.item, required this.onRemove});

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        // Placed first so everything below draws over it; the veil comes after
        // the image itself further down.
        Container(
          width: 140,
          height: 140,
          decoration: BoxDecoration(
            color: const Color(0xFFEFEFEF),
            borderRadius: BorderRadius.circular(16),
          ),
          clipBehavior: Clip.antiAlias,
          child: item.isVideo
              ? _VideoThumbnail(item: item)
              : Image.file(
                  item.file,
                  fit: BoxFit.cover,
                  // Decode to roughly tile size. Without this a 4096px source
                  // is decoded in full for a thumbnail — ~67MB per image.
                  cacheWidth: 512,
                  // Reading and decoding a photo takes long enough to see, and
                  // a row of blank grey squares reads as a failed pick.
                  frameBuilder:
                      (context, child, frame, wasSynchronouslyLoaded) =>
                          (wasSynchronouslyLoaded || frame != null)
                          ? child
                          : const Center(
                              child: SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Color(0xFFAE9159),
                                ),
                              ),
                            ),
                  errorBuilder: (context, error, stack) => Icon(
                    Icons.broken_image_outlined,
                    color: Colors.grey.shade500,
                  ),
                ),
        ),

        // Dimmed while the photo is being compressed. It is already in the
        // grid and already removable — this only says the work is not finished,
        // rather than blocking the screen the way the old overlay did.
        if (item.preparing)
          Positioned.fill(
            child: IgnorePointer(
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(16),
                ),
                alignment: Alignment.center,
                child: const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.4,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),

        // Remove button
        Positioned(
          top: 6,
          right: 6,
          child: GestureDetector(
            onTap: onRemove,
            child: Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.7),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: const Icon(Icons.close, size: 12, color: Colors.white),
            ),
          ),
        ),

        // Video play indicator (bottom-left)
        // Video play indicator (bottom-left) — now with duration
        if (item.isVideo)
          Positioned(
            left: 8,
            bottom: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.65),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.play_arrow, size: 11, color: Colors.white),
                  if (item.duration != null) ...[
                    const SizedBox(width: 3),
                    Text(
                      _formatDuration(item.duration!),
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                        height: 1,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }

  String _formatDuration(Duration d) {
    final m = d.inMinutes;
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }
}

class _MediaAddTile extends StatelessWidget {
  final VoidCallback onTap;
  const _MediaAddTile({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 140,
        height: 140,
        decoration: BoxDecoration(
          color: const Color(0xFFFAFAFA),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFD6D6D6), width: 1.5),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.add, size: 26, color: Colors.grey.shade500),
            const SizedBox(height: 6),
            Text(
              'Add',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: Colors.grey.shade500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _VideoThumbnail extends StatelessWidget {
  final MediaItem item;
  const _VideoThumbnail({required this.item});

  @override
  Widget build(BuildContext context) {
    final controller = item.videoController;

    if (controller == null || !controller.value.isInitialized) {
      // Fallback while controller initializes
      return Container(
        color: Colors.grey.shade800,
        alignment: Alignment.center,
        child: const Icon(Icons.videocam, color: Colors.white54, size: 28),
      );
    }

    // FittedBox + SizedBox crops the video to fill the tile,
    // matching BoxFit.cover behaviour
    return ClipRect(
      child: FittedBox(
        fit: BoxFit.cover,
        clipBehavior: Clip.hardEdge,
        child: SizedBox(
          width: controller.value.size.width,
          height: controller.value.size.height,
          child: VideoPlayer(controller),
        ),
      ),
    );
  }
}

class _TagChipData {
  final IconData icon;
  final String label;
  final VoidCallback onRemove;

  _TagChipData({
    required this.icon,
    required this.label,
    required this.onRemove,
  });
}

class _ContextTagChip extends StatelessWidget {
  final _TagChipData data;
  const _ContextTagChip({required this.data});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
      decoration: BoxDecoration(
        color: const Color(0xFFC4A062).withOpacity(0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(data.icon, size: 12, color: const Color(0xFFA7864D)),
          const SizedBox(width: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 180),
            child: Text(
              data.label,
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
              style: const TextStyle(
                color: Color(0xFFA7864D),
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                height: 1,
              ),
            ),
          ),
          const SizedBox(width: 6),
          GestureDetector(
            onTap: data.onRemove,
            child: Container(
              width: 16,
              height: 16,
              decoration: BoxDecoration(
                color: const Color(0xFFA7864D).withOpacity(0.2),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: const Icon(
                Icons.close,
                size: 10,
                color: Color(0xFFA7864D),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PeopleTagChip extends StatelessWidget {
  final String name;
  final String? avatarUrl;
  final VoidCallback onRemove;

  const _PeopleTagChip({
    required this.name,
    required this.avatarUrl,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(3, 3, 8, 3),
      decoration: BoxDecoration(
        color: const Color(0xFFF4F4F4),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Avatar
          Container(
            width: 22,
            height: 22,
            decoration: const BoxDecoration(
              color: Color(0xFFE5E5E5),
              shape: BoxShape.circle,
            ),
            clipBehavior: Clip.antiAlias,
            child: avatarUrl != null && avatarUrl!.isNotEmpty
                ? Image.network(
                    avatarUrl!,
                    // Decoded for no wider than the screen; the source can be far wider.
                    cacheWidth: decodeWidthFor(context),
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) =>
                        const Icon(Icons.person, size: 14, color: Colors.white),
                  )
                : const Icon(Icons.person, size: 14, color: Colors.white),
          ),
          const SizedBox(width: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 140),
            child: Text(
              name,
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
              style: const TextStyle(
                color: Color(0xFF0B0B0B),
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                height: 1,
              ),
            ),
          ),
          const SizedBox(width: 6),
          GestureDetector(
            onTap: onRemove,
            child: Container(
              width: 16,
              height: 16,
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.08),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: const Icon(
                Icons.close,
                size: 10,
                color: Color(0xFF5A5A5A),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ToolButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _ToolButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        // The label was passed in and never drawn — every one of
        // these was an unlabelled glyph, and "what does the chart icon
        // do" is not a question a compose screen should ask.
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 23, color: const Color(0xFF0B0B0B)),
              const SizedBox(height: 4),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFF5A5A5A),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LinkSheet extends StatefulWidget {
  final String initialType;
  final String initialUrl;
  final void Function(String type, String url) onSave;

  const _LinkSheet({
    required this.initialType,
    required this.initialUrl,
    required this.onSave,
  });

  @override
  State<_LinkSheet> createState() => _LinkSheetState();
}

class _LinkSheetState extends State<_LinkSheet> {
  late String _type;
  late final TextEditingController _urlController;

  @override
  void initState() {
    super.initState();
    _type = widget.initialType;
    _urlController = TextEditingController(text: widget.initialUrl);
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 8),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.grey.shade300,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 14),

          // Header with title + close
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Add link',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0B0B0B),
                    ),
                  ),
                ),
                GestureDetector(
                  onTap: () => Navigator.pop(context),
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: const BoxDecoration(
                      color: Color(0xFFEFEFEF),
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: const Icon(
                      Icons.close,
                      size: 14,
                      color: Color(0xFF0B0B0B),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // Type segmented control
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'TYPE',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF8A8A8A),
                    letterSpacing: 0.5,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF4F4F4),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    children: [
                      _segButton(
                        label: 'Video link',
                        active: _type == 'video',
                        onTap: () => setState(() => _type = 'video'),
                      ),
                      _segButton(
                        label: 'Website',
                        active: _type == 'website',
                        onTap: () => setState(() => _type = 'website'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // URL input
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'URL',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF8A8A8A),
                    letterSpacing: 0.5,
                  ),
                ),
                const SizedBox(height: 6),
                TextField(
                  controller: _urlController,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  decoration: InputDecoration(
                    hintText: _type == 'video'
                        ? 'https://youtu.be/…'
                        : 'https://example.com',
                    hintStyle: const TextStyle(color: Color(0xFFB5B5B5)),
                    filled: true,
                    fillColor: const Color(0xFFF4F4F4),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(
                        color: Color(0xFFC4A062),
                        width: 1.5,
                      ),
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _type == 'video'
                      ? 'Paste a YouTube, Vimeo or other video link. We\'ll show a play preview in your post.'
                      : 'Paste any web URL. The link will appear as a tap target on your post.',
                  style: const TextStyle(
                    color: Color(0xFF8A8A8A),
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),

          // Actions
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    onTap: () => Navigator.pop(context),
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEFEFEF),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      alignment: Alignment.center,
                      child: const Text(
                        'Cancel',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0B0B0B),
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: GestureDetector(
                    onTap: () {
                      widget.onSave(_type, _urlController.text.trim());
                      Navigator.pop(context);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFC4A062),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      alignment: Alignment.center,
                      child: const Text(
                        'Add',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _segButton({
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: active ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
            boxShadow: active
                ? [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.08),
                      blurRadius: 3,
                      offset: const Offset(0, 1),
                    ),
                  ]
                : null,
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              color: active ? const Color(0xFF0B0B0B) : const Color(0xFF8A8A8A),
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}

class _MediaPreviewScreen extends StatefulWidget {
  final List<MediaItem> media;
  final int initialIndex;
  final void Function(int index) onRemoveAt;

  const _MediaPreviewScreen({
    required this.media,
    required this.initialIndex,
    required this.onRemoveAt,
  });

  @override
  State<_MediaPreviewScreen> createState() => _MediaPreviewScreenState();
}

class _MediaPreviewScreenState extends State<_MediaPreviewScreen> {
  late PageController _pageController;
  late int _currentIndex;
  double _dragOffset = 0;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _pageController = PageController(initialPage: widget.initialIndex);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _close() => Navigator.of(context).pop();

  void _confirmRemove() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove media?'),
        content: const Text('This will remove the item from your post.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              final removedIndex = _currentIndex;
              widget.onRemoveAt(removedIndex);

              // If that was the last item, close the preview entirely
              if (widget.media.length <= 1) {
                _close();
                return;
              }

              // Otherwise, slide to a neighbouring item
              setState(() {
                _currentIndex = removedIndex.clamp(0, widget.media.length - 2);
              });
            },
            child: const Text('Remove', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Compute fade for drag-to-dismiss
    final dragProgress = (_dragOffset.abs() / 200).clamp(0.0, 1.0);
    final backgroundOpacity = 1.0 - dragProgress;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        children: [
          // Black background that fades on drag
          Positioned.fill(
            child: Container(
              color: Colors.black.withOpacity(backgroundOpacity),
            ),
          ),

          // Drag-to-dismiss wrapper
          GestureDetector(
            onVerticalDragUpdate: (d) {
              setState(() => _dragOffset += d.delta.dy);
            },
            onVerticalDragEnd: (_) {
              if (_dragOffset.abs() > 120) {
                _close();
              } else {
                setState(() => _dragOffset = 0);
              }
            },
            child: Transform.translate(
              offset: Offset(0, _dragOffset),
              child: PageView.builder(
                controller: _pageController,
                itemCount: widget.media.length,
                onPageChanged: (i) => setState(() => _currentIndex = i),
                itemBuilder: (_, i) {
                  final item = widget.media[i];
                  return Center(
                    child: item.isVideo
                        ? _VideoPreview(item: item)
                        : InteractiveViewer(
                            minScale: 1,
                            maxScale: 4,
                            child: Image.file(
                              item.file,
                              fit: BoxFit.contain,
                              // Generous, but no screen resolves 4096px.
                              cacheWidth: 1600,
                            ),
                          ),
                  );
                },
              ),
            ),
          ),

          // Top bar — close + counter + remove
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                child: Row(
                  children: [
                    _CircleButton(icon: Icons.close, onTap: _close),
                    Expanded(
                      child: Center(
                        child: AnimatedOpacity(
                          duration: const Duration(milliseconds: 150),
                          opacity: backgroundOpacity,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withOpacity(0.5),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '${_currentIndex + 1} of ${widget.media.length}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    _CircleButton(
                      icon: Icons.delete_outline,
                      onTap: _confirmRemove,
                    ),
                  ],
                ),
              ),
            ),
          ),

          // Page indicator dots (bottom) — only for multi-item
          if (widget.media.length > 1)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: SafeArea(
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 150),
                  opacity: backgroundOpacity,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        for (int i = 0; i < widget.media.length; i++)
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            margin: const EdgeInsets.symmetric(horizontal: 3),
                            width: i == _currentIndex ? 8 : 6,
                            height: i == _currentIndex ? 8 : 6,
                            decoration: BoxDecoration(
                              color: i == _currentIndex
                                  ? Colors.white
                                  : Colors.white.withOpacity(0.5),
                              shape: BoxShape.circle,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _CircleButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;

  const _CircleButton({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: Colors.black.withOpacity(0.5),
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: Icon(icon, color: Colors.white, size: 22),
      ),
    );
  }
}

class _VideoPreview extends StatefulWidget {
  final MediaItem item;
  const _VideoPreview({required this.item});

  @override
  State<_VideoPreview> createState() => _VideoPreviewState();
}

class _VideoPreviewState extends State<_VideoPreview> {
  final bool _showControls = true;

  @override
  void initState() {
    super.initState();
    // Auto-play and loop
    widget.item.videoController?.play();
    widget.item.videoController?.setLooping(true);
  }

  @override
  void dispose() {
    // Pause when leaving preview; don't dispose — the MediaItem owns it
    widget.item.videoController?.pause();
    super.dispose();
  }

  void _togglePlayPause() {
    final controller = widget.item.videoController;
    if (controller == null) return;

    setState(() {
      if (controller.value.isPlaying) {
        controller.pause();
      } else {
        controller.play();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.item.videoController;

    if (controller == null || !controller.value.isInitialized) {
      return const Center(
        child: CircularProgressIndicator(color: Colors.white),
      );
    }

    return GestureDetector(
      onTap: _togglePlayPause,
      child: Stack(
        alignment: Alignment.center,
        children: [
          AspectRatio(
            aspectRatio: controller.value.aspectRatio,
            child: VideoPlayer(controller),
          ),
          // Play/pause overlay icon (fades in when paused)
          ValueListenableBuilder(
            valueListenable: controller,
            builder: (_, value, __) {
              if (value.isPlaying) return const SizedBox.shrink();
              return Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.5),
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: const Icon(
                  Icons.play_arrow,
                  color: Colors.white,
                  size: 36,
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _LocationPickerSheet extends StatefulWidget {
  final TextEditingController controller;
  final double? currentLat;
  final double? currentLng;
  final void Function(String name, double lat, double lng) onSave;
  final VoidCallback onClear;

  const _LocationPickerSheet({
    required this.controller,
    required this.currentLat,
    required this.currentLng,
    required this.onSave,
    required this.onClear,
  });

  @override
  State<_LocationPickerSheet> createState() => _LocationPickerSheetState();
}

class _LocationPickerSheetState extends State<_LocationPickerSheet> {
  String? _pendingName;
  double? _pendingLat;
  double? _pendingLng;

  @override
  void initState() {
    super.initState();
    // If there's an existing tag, seed the pending state with it
    if (widget.currentLat != null && widget.currentLng != null) {
      _pendingName = widget.controller.text;
      _pendingLat = widget.currentLat;
      _pendingLng = widget.currentLng;
    }
  }

  bool get _canSave =>
      _pendingName != null && _pendingLat != null && _pendingLng != null;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 8),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.grey.shade300,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 14),

          // Header
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Add location',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0B0B0B),
                    ),
                  ),
                ),
                if (widget.currentLat != null)
                  GestureDetector(
                    onTap: () {
                      widget.onClear();
                      Navigator.pop(context);
                    },
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      child: Text(
                        'Remove',
                        style: TextStyle(
                          color: Colors.red,
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                    ),
                  ),
                GestureDetector(
                  onTap: () => Navigator.pop(context),
                  child: Container(
                    width: 32,
                    height: 32,
                    margin: const EdgeInsets.only(left: 8),
                    decoration: const BoxDecoration(
                      color: Color(0xFFEFEFEF),
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: const Icon(
                      Icons.close,
                      size: 14,
                      color: Color(0xFF0B0B0B),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Google Places input
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: GooglePlaceAutoCompleteTextField(
              textEditingController: widget.controller,
              googleAPIKey: "AIzaSyDqDMSFVfl-tOgqaj4ZqA5I3HnobrIK6jg",
              inputDecoration: InputDecoration(
                hintText: 'Search for a place',
                hintStyle: TextStyle(color: Colors.grey.shade400),
                prefixIcon: Icon(
                  Icons.location_on_outlined,
                  color: Colors.grey.shade500,
                  size: 20,
                ),
                filled: true,
                fillColor: const Color(0xFFF4F4F4),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 14,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(
                    color: Color(0xFFC4A062),
                    width: 1.5,
                  ),
                ),
              ),
              debounceTime: 400,
              countries: const ["gb", "us"],
              isLatLngRequired: true,
              getPlaceDetailWithLatLng: (prediction) {
                setState(() {
                  _pendingName = prediction.description ?? '';
                  _pendingLat = double.tryParse(prediction.lat ?? '');
                  _pendingLng = double.tryParse(prediction.lng ?? '');
                });
              },
              itemClick: (prediction) {
                widget.controller.text = prediction.description ?? '';
                widget.controller.selection = TextSelection.fromPosition(
                  TextPosition(offset: prediction.description?.length ?? 0),
                );
                FocusScope.of(context).unfocus();
              },
              seperatedBuilder: const Divider(height: 1),
              containerHorizontalPadding: 0,
              itemBuilder: (context, index, prediction) {
                return Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.location_on_outlined,
                        color: Colors.grey.shade500,
                        size: 18,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          prediction.description ?? '',
                          style: const TextStyle(
                            fontSize: 14,
                            color: Color(0xFF0B0B0B),
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                );
              },
              isCrossBtnShown: false,
            ),
          ),

          const SizedBox(height: 16),

          // Save button
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: GestureDetector(
              onTap: _canSave
                  ? () {
                      widget.onSave(_pendingName!, _pendingLat!, _pendingLng!);
                      Navigator.pop(context);
                    }
                  : null,
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: BoxDecoration(
                  color: _canSave
                      ? const Color(0xFFC4A062)
                      : Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(12),
                ),
                alignment: Alignment.center,
                child: Text(
                  'Save location',
                  style: TextStyle(
                    color: _canSave ? Colors.white : Colors.grey.shade500,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Writing a poll: a question, two to four answers, and how long it runs.
///
/// Four answers is the ceiling because the poll is answered inside the
/// comments sheet, where a fifth bar starts pushing the comments themselves
/// off the screen — and because a vote cannot be changed, so a long list is a
/// lot to ask someone to get right first time.
class _PollSheet extends StatefulWidget {
  final Map<String, dynamic>? initial;

  const _PollSheet({this.initial});

  @override
  State<_PollSheet> createState() => _PollSheetState();
}

class _PollSheetState extends State<_PollSheet> {
  static const int _minOptions = 2;
  static const int _maxOptions = 4;
  static const Color _gold = Color(0xFFAE9159);

  /// How long the poll runs. A week unless told otherwise.
  static const List<({int days, String label})> _durations = [
    (days: 1, label: '1 day'),
    (days: 3, label: '3 days'),
    (days: 7, label: '1 week'),
    (days: 14, label: '2 weeks'),
    (days: 30, label: '1 month'),
  ];

  late final TextEditingController _question = TextEditingController(
    text: '${widget.initial?['question'] ?? ''}',
  );

  late final List<TextEditingController> _options = _initialOptions();

  late int _days =
      int.tryParse('${widget.initial?['duration_days'] ?? ''}') ?? 7;

  List<TextEditingController> _initialOptions() {
    final existing = (widget.initial?['options'] as List? ?? const [])
        .map((e) => TextEditingController(text: '$e'))
        .toList();

    while (existing.length < _minOptions) {
      existing.add(TextEditingController());
    }

    return existing;
  }

  @override
  void dispose() {
    _question.dispose();
    for (final option in _options) {
      option.dispose();
    }
    super.dispose();
  }

  /// A poll needs a question and two answers people can actually tell apart.
  bool get _isValid {
    if (_question.text.trim().isEmpty) return false;

    final filled = _options
        .map((c) => c.text.trim())
        .where((t) => t.isNotEmpty)
        .toList();

    return filled.length >= _minOptions;
  }

  void _save() {
    final options = _options
        .map((c) => c.text.trim())
        .where((t) => t.isNotEmpty)
        .take(_maxOptions)
        .toList();

    Navigator.pop(context, {
      'question': _question.text.trim(),
      'options': options,
      'duration_days': _days,
    });
  }

  // The app's field look: 12px corners, grey at rest, gold when focused.
  OutlineInputBorder _border(Color color, {double width = 1}) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: color, width: width),
      );

  InputDecoration _dec(String label, {String? hint}) => InputDecoration(
    labelText: label,
    hintText: hint,
    counterText: '',
    isDense: true,
    filled: true,
    fillColor: Colors.grey.shade50,
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
    labelStyle: TextStyle(color: Colors.grey.shade700, fontSize: 14),
    floatingLabelStyle: const TextStyle(
      color: _gold,
      fontWeight: FontWeight.w600,
    ),
    hintStyle: TextStyle(color: Colors.grey.shade400),
    border: _border(Colors.grey.shade300),
    enabledBorder: _border(Colors.grey.shade300),
    focusedBorder: _border(_gold, width: 1.6),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context, listen: false);

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Add a poll',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                ),
                if (widget.initial != null)
                  TextButton(
                    // An empty map, which the composer reads as "remove".
                    onPressed: () =>
                        Navigator.pop(context, <String, dynamic>{}),
                    child: const Text(
                      'Remove',
                      style: TextStyle(color: Colors.red),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'People answer it in the comments. Votes are final, so nobody '
              'can change their mind once they have picked.',
              style: TextStyle(fontSize: 13, color: Colors.grey.shade600),
            ),
            const SizedBox(height: 18),

            TextField(
              controller: _question,
              maxLength: 255,
              cursorColor: _gold,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (_) => setState(() {}),
              decoration: _dec('Question', hint: 'Which one would you daily?'),
            ),
            const SizedBox(height: 14),

            for (var i = 0; i < _options.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _options[i],
                        maxLength: 100,
                        cursorColor: _gold,
                        textCapitalization: TextCapitalization.sentences,
                        onChanged: (_) => setState(() {}),
                        decoration: _dec('Option ${i + 1}'),
                      ),
                    ),
                    if (_options.length > _minOptions)
                      IconButton(
                        icon: Icon(
                          Icons.close,
                          size: 20,
                          color: Colors.grey.shade600,
                        ),
                        tooltip: 'Remove option',
                        onPressed: () => setState(() {
                          _options.removeAt(i).dispose();
                        }),
                      ),
                  ],
                ),
              ),

            if (_options.length < _maxOptions)
              TextButton.icon(
                onPressed: () =>
                    setState(() => _options.add(TextEditingController())),
                icon: const Icon(Icons.add, size: 18, color: _gold),
                label: const Text(
                  'Add option',
                  style: TextStyle(color: _gold, fontWeight: FontWeight.w600),
                ),
                style: TextButton.styleFrom(padding: EdgeInsets.zero),
              ),

            const SizedBox(height: 14),
            Text(
              'Voting ends after',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: Colors.grey.shade800,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final duration in _durations)
                  ChoiceChip(
                    label: Text(duration.label),
                    selected: _days == duration.days,
                    onSelected: (_) => setState(() => _days = duration.days),
                    showCheckmark: false,
                    labelStyle: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: _days == duration.days
                          ? Colors.white
                          : Colors.black87,
                    ),
                    selectedColor: _gold,
                    backgroundColor: Colors.grey.shade100,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(999),
                      side: BorderSide(
                        color: _days == duration.days
                            ? _gold
                            : Colors.grey.shade300,
                      ),
                    ),
                  ),
              ],
            ),

            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: theme.primaryColor,
                  minimumSize: const Size.fromHeight(50),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: _isValid ? _save : null,
                child: const Text(
                  'Save poll',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MediaLocationRow extends StatelessWidget {
  final int number;
  final MediaLocationReading? reading;

  /// The camera's capture date, which goes up with the coordinates.
  ///
  /// Shown because it is half the answer: the event lookup matches on a
  /// day as well as a place, so a photo with coordinates and no date
  /// can produce a venue and never an event — and that looks like a
  /// broken event search rather than a missing timestamp.
  final DateTime? takenAt;

  /// Whether this item is a video, and how long it runs.
  ///
  /// Both only matter for reading the panel: a video that reports no
  /// location has exhausted everything we do, where a photo saying the
  /// same has only exhausted the gallery record.
  final bool isVideo;
  final Duration? duration;

  const _MediaLocationRow({
    required this.number,
    required this.reading,
    this.takenAt,
    this.isVideo = false,
    this.duration,
  });

  /// "Video · 0:14", or just "Photo".
  String get _kind {
    if (!isVideo) return 'Photo';

    final d = duration;
    if (d == null) return 'Video';

    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');

    return 'Video · ${d.inMinutes}:$seconds';
  }

  /// "14 Jun 2026, 15:04", or why there is nothing to show.
  String get _taken {
    final at = takenAt;

    if (at == null) return 'No capture date — events cannot be matched';

    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];

    final two = (int n) => n.toString().padLeft(2, '0');

    return 'Taken ${at.day} ${months[at.month - 1]} ${at.year}, '
        '${two(at.hour)}:${two(at.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final location = reading?.location;
    final has = location != null;

    // The headline is the answer; the second line is why. For a hit the
    // place name leads and the coordinates back it up; for a miss the
    // reason leads, since that is the entire finding.
    final String headline;
    final String detail;

    if (reading == null) {
      headline = 'Not checked';
      detail = 'Added without going through the picker';
    } else if (has) {
      headline = location.labelLoaded
          ? (location.label ?? 'No address for this point')
          : 'Finding place…';
      detail = '${location.coordinates}  ·  ${reading!.explanation}';
    } else {
      headline = 'No location';
      detail = reading!.explanation;
    }

    final pending = has && !location.labelLoaded;
    final taken = _taken;

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 18,
            height: 18,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: has ? const Color(0xFFAE9159) : const Color(0xFFD8D4CA),
              shape: BoxShape.circle,
            ),
            child: Text(
              '$number',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w800,
                color: has ? Colors.white : const Color(0xFF6E6E6E),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  headline,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    fontStyle: pending ? FontStyle.italic : FontStyle.normal,
                    color: has
                        ? const Color(0xFF0B0B0B)
                        : const Color(0xFF9A9A9A),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Text(
                    detail,
                    style: TextStyle(
                      fontSize: 10.5,
                      height: 1.3,
                      // Monospaced for a hit, so a column of
                      // coordinates lines up and can be read down
                      // rather than across.
                      fontFamily: has ? 'monospace' : null,
                      fontWeight: FontWeight.w500,
                      color: has
                          ? const Color(0xFF8A8A8A)
                          : const Color(0xFFA8A8A8),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Text(
                    '$_kind  ·  $taken',
                    style: TextStyle(
                      fontSize: 10.5,
                      height: 1.3,
                      fontWeight: FontWeight.w500,
                      color: takenAt != null
                          ? const Color(0xFF8A8A8A)
                          : const Color(0xFFC08A8A),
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
