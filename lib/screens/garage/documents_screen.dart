import 'dart:typed_data';

import 'package:drivelife/api/garage_documents_api.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/screens/garage/document_viewer_screen.dart';
import 'package:drivelife/screens/garage/mods/add_mods_screen.dart'
    show DashedBorder;
import 'package:drivelife/services/document_lock.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:drivelife/utils/navigation_helper.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:intl/intl.dart';

/// A vehicle's paperwork, in one place and only for its owner.
///
/// WHAT THIS SCREEN IS FOR
///
/// The V5C, the insurance certificate, the last MOT, the invoice from
/// the garage. They live in an email thread, a glovebox and a photo
/// roll, and the moment anybody wants one - selling the car, an
/// insurance claim, a dispute over a bill - is the moment none of
/// those are to hand.
///
/// So it is a list, not a feed: newest first, filtered by kind, with
/// the expiry date on the ones that have one said out loud. The "worth
/// adding" row at the bottom is the only persuasion on the screen, and
/// it names the kinds this vehicle has none of rather than nagging
/// about the ones it has.
///
/// LOCKED
///
/// The list does not open until the phone says who is holding it:
/// Face ID, a fingerprint, or the passcode. It locks itself again when
/// the app is backgrounded, so a phone handed over with DriveLife
/// open does not hand over the paperwork with it. See
/// [DocumentLock] for the phone-has-no-lock-at-all case.
///
/// PRIVATE, AND WHAT THAT MEANS
///
/// The list is owner-only: every endpoint behind it checks ownership
/// and the public vehicle payload has none of this. The FILE is an
/// object in a private Cloudflare R2 bucket with no public URL at all,
/// so [VehicleDocument.url] is a link signed when the list was read
/// and good for about an hour - which is why opening a document from a
/// screen left open overnight can fail, and pulling the list down
/// fixes it. The full note is at the top of sql/garage-documents.sql.
class DocumentsScreen extends StatefulWidget {
  final String garageId;

  /// What to call the car in the line under the lock. Empty is fine:
  /// the sentence shortens rather than saying "your ".
  final String vehicleName;

  /// Skips the fetch and draws this instead. For tests, which have no
  /// server to answer them.
  @visibleForTesting
  final DocumentFeed? initialFeed;

  const DocumentsScreen({
    super.key,
    required this.garageId,
    this.vehicleName = '',
    this.initialFeed,
  });

  @override
  State<DocumentsScreen> createState() => _DocumentsScreenState();

  /// The line under a document's title, for tests. The two halves of
  /// it - a size in whichever of three units fits, and a date - are
  /// what goes quietly wrong.
  @visibleForTesting
  static String debugSubtitle(VehicleDocument doc) =>
      _DocumentsScreenState._subtitle(doc);
}

class _DocumentsScreenState extends State<DocumentsScreen>
    with WidgetsBindingObserver {
  static const Color _gold = Color(ThemeProvider.PRIMARY_COLOR_CODE);
  static const Color _ink = Color(0xFF101010);
  static const Color _tile = Color(0xFFF2F2F2);
  static const Color _line = Color(0xFFE6E6E6);
  static const Color _muted = Color(0xFF767676);
  static const Color _late = Color(0xFFC62828);

  /// The kinds a car usually has paperwork for, offered when this one
  /// has none of them. Not every category: Insurance, MOT and Service
  /// are what people add first without being asked.
  static const List<(String, String)> _suggestions = [
    ('warranty', 'Warranty'),
    ('finance', 'Finance agreement'),
    ('breakdown', 'Breakdown cover'),
    ('receipt', 'Upgrade receipts'),
  ];

  List<VehicleDocument> _docs = const [];
  bool _loading = true;
  bool _available = true;
  String? _error;

  /// Which chip is on, or null for All.
  String? _filter;

  /// True while a file is on its way up or a row is being changed.
  bool _busy = false;

  /// Whether the phone has said who is holding it, this visit.
  bool _unlocked = false;

  /// True while the phone's own prompt is up. Lifecycle changes are
  /// ignored while it is, because on some Androids the prompt pauses
  /// the activity -- and re-locking then would cancel the unlock that
  /// is in progress.
  bool _unlocking = false;

  /// True while the Files sheet is up.
  ///
  /// iOS hands the whole app over to the document picker, so the app
  /// is backgrounded by the very act of choosing a file -- and
  /// re-locking for that put a lock screen in front of somebody who
  /// had not gone anywhere, in the middle of adding a document.
  bool _picking = false;

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);

    final seeded = widget.initialFeed;

    if (seeded != null) {
      _docs = seeded.documents;
      _available = seeded.available;
      _loading = false;
    } else {
      _load();
    }

    // After the first frame: the prompt needs a mounted route to sit
    // on, and showing it from initState races the one being built.
    WidgetsBinding.instance.addPostFrameCallback((_) => _unlock());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Backgrounded is locked again.
  ///
  /// Only paused and hidden. `inactive` fires for a notification
  /// shade, a call banner and iOS's own Face ID sheet, none of which
  /// means the phone left its owner's hand.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_unlocking || _picking) return;

    final gone =
        state == AppLifecycleState.paused || state == AppLifecycleState.hidden;

    if (gone && _unlocked && mounted) {
      setState(() => _unlocked = false);
    }
  }

  Future<void> _unlock() async {
    if (_unlocked || _unlocking || !mounted) return;

    setState(() => _unlocking = true);

    final ok = await DocumentLock.unlock(context);

    if (!mounted) return;

    setState(() {
      _unlocking = false;
      _unlocked = ok;
    });
  }

  Future<void> _load() async {
    try {
      final feed = await GarageDocumentsApi.fetch(widget.garageId);
      if (!mounted) return;

      setState(() {
        _docs = feed.documents;
        _available = feed.available;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  void _toast(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  // ── What is on screen ──────────────────────────────────────────────

  /// How many of each kind there are, for the chips.
  Map<String, int> get _counts {
    final counts = <String, int>{};

    for (final doc in _docs) {
      counts[doc.category] = (counts[doc.category] ?? 0) + 1;
    }

    return counts;
  }

  List<VehicleDocument> get _visible => _filter == null
      ? _docs
      : _docs.where((d) => d.category == _filter).toList();

  /// The kinds worth suggesting: the ones this vehicle has none of.
  List<(String, String)> get _missing =>
      _suggestions.where((s) => !_docs.any((d) => d.category == s.$1)).toList();

  // ── Doing things to them ───────────────────────────────────────────

  /// Hand the document to whatever opens PDFs on this phone.
  ///
  /// externalApplication rather than an in-app view: the app has no PDF
  /// renderer, and a WebView pointed at a PDF is a blank page on
  /// Android.
  /// Inside the app, deliberately.
  ///
  /// Handing the URL to the phone's PDF viewer used to be this, and it
  /// put the document in another app's storage, outside the lock and
  /// outside the hour the link lasts.
  void _open(VehicleDocument doc) {
    NavigationHelper.navigateTo(context, DocumentViewerScreen(document: doc));
  }

  /// Pick a file, name it, and send it up.
  ///
  /// [category] pre-selects the kind, for the "worth adding" chips -
  /// the whole point of tapping Warranty is not having to say so again.
  Future<void> _add({String? category}) async {
    if (_busy) return;

    if (!_available) {
      _toast('Saving documents is not switched on yet.');
      return;
    }

    _picking = true;

    FilePickerResult? picked;

    try {
      picked = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pdf', 'jpg', 'jpeg', 'png', 'heic'],
        // The bytes, not a path: on Android a content:// URI from the
        // Downloads provider has no readable file path at all.
        withData: true,
      );
    } catch (e) {
      debugPrint('[Documents] picker failed: $e');
    } finally {
      _picking = false;
    }

    if (!mounted) return;

    final file = picked?.files.firstOrNull;

    // Backed out. Not a failure and not worth a word.
    if (file == null) return;

    final raw = file.bytes;

    // Picked, but nothing came back with it. On iOS that is almost
    // always a file that lives in iCloud and has never been
    // downloaded to the phone: the picker hands over a name and no
    // bytes. Silence here was being read as "adding a document does
    // not work".
    if (raw == null || raw.isEmpty) {
      _toast(
        'Could not read that file. If it is in iCloud, open it once in '
        'Files to download it, then try again.',
      );
      return;
    }

    var bytes = raw;

    // Flutter cannot decode HEIC, and every photo an iPhone takes is
    // one. Uploaded as-is it would save perfectly and then be a file
    // its owner cannot open in the app -- so the phone, which CAN
    // decode it, converts it on the way out.
    if (file.extension?.toLowerCase() == 'heic') {
      try {
        final jpeg = await FlutterImageCompress.compressWithList(
          bytes,
          quality: 92,
          format: CompressFormat.jpeg,
        );

        if (jpeg.isNotEmpty) bytes = Uint8List.fromList(jpeg);
      } catch (e) {
        // Keep the original. The server still accepts HEIC, and a
        // document that is awkward to view beats one that is refused.
        debugPrint('[Documents] HEIC convert failed: $e');
      }

      // The conversion is a round trip through the platform, and the
      // sheet below wants a context: without this, backing out of the
      // screen while a photograph converts throws "this widget has
      // been unmounted" instead of simply stopping.
      if (!mounted) return;
    }

    // The same ceiling the endpoint enforces, checked here so an 11MB
    // scan is refused before it is base64'd and sent.
    if (bytes.length > 8 * 1024 * 1024) {
      _toast('That file is over 8MB.');
      return;
    }

    final details = await _askDetails(
      title: _titleFrom(file.name),
      category: category ?? 'other',
    );

    if (details == null || !mounted) return;

    setState(() => _busy = true);

    final saved = await GarageDocumentsApi.add(
      garageId: widget.garageId,
      bytes: bytes,
      title: details.title,
      category: details.category,
      validUntil: details.validUntil,
    );

    if (!mounted) return;

    setState(() {
      _busy = false;
      if (saved != null) _docs = saved;
    });

    if (saved == null) {
      _toast(GarageDocumentsApi.lastError ?? 'Could not save that document.');
    }
  }

  /// The file's name without its extension, as a first title.
  ///
  /// "scan_0012" is a poor title, but it is the one thing on screen
  /// that tells somebody which file they just picked - and it is in a
  /// text field they are already looking at.
  static String _titleFrom(String fileName) {
    final dot = fileName.lastIndexOf('.');
    final stem = dot > 0 ? fileName.substring(0, dot) : fileName;

    return stem.trim().isEmpty ? 'Document' : stem.trim();
  }

  Future<void> _edit(VehicleDocument doc) async {
    final details = await _askDetails(
      title: doc.title,
      category: doc.category,
      validUntil: doc.validUntil,
    );

    if (details == null || !mounted) return;

    setState(() => _busy = true);

    final saved = await GarageDocumentsApi.update(
      id: doc.id,
      title: details.title,
      category: details.category,
      validUntil: details.validUntil,
    );

    if (!mounted) return;

    setState(() {
      _busy = false;
      if (saved != null) _docs = saved;
    });

    if (saved == null) {
      _toast(GarageDocumentsApi.lastError ?? 'Could not save that change.');
    }
  }

  Future<void> _delete(VehicleDocument doc) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete this document?'),
        content: Text('${doc.title} will be removed from this vehicle.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: FilledButton.styleFrom(backgroundColor: _late),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);

    final saved = await GarageDocumentsApi.remove(doc.id);

    if (!mounted) return;

    setState(() {
      _busy = false;
      if (saved != null) _docs = saved;
    });

    if (saved == null) {
      _toast(GarageDocumentsApi.lastError ?? 'Could not delete it.');
    }
  }

  /// Title, kind and expiry, for a new document or an existing one.
  Future<({String title, String category, DateTime? validUntil})?> _askDetails({
    required String title,
    required String category,
    DateTime? validUntil,
  }) {
    return showModalBottomSheet<
      ({String title, String category, DateTime? validUntil})
    >(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => _DetailsSheet(
        title: title,
        category: category,
        validUntil: validUntil,
      ),
    );
  }

  // ── Drawing ────────────────────────────────────────────────────────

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
          // The count, so the vehicle page's Documents tile is right
          // the moment this closes rather than after its next fetch.
          onPressed: () => Navigator.pop(context, _docs.length),
        ),
        centerTitle: true,
        title: const Text(
          'Documents',
          style: TextStyle(
            color: _ink,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      body: !_unlocked
          ? _lockedView()
          : _loading
          ? const Center(child: CircularProgressIndicator(color: _gold))
          : _error != null
          ? _errorView()
          : RefreshIndicator(color: _gold, onRefresh: _load, child: _list()),
      bottomNavigationBar: !_unlocked || _loading || _error != null
          ? null
          : SafeArea(
              minimum: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: SizedBox(
                height: 56,
                child: ElevatedButton.icon(
                  onPressed: _busy ? null : () => _add(),
                  icon: _busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: _ink,
                          ),
                        )
                      : const Icon(Icons.add, size: 21),
                  label: Text(
                    _busy ? 'Saving' : 'Add document',
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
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

  Widget _errorView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Could not load your documents.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: _ink,
              ),
            ),
            const SizedBox(height: 14),
            TextButton(
              onPressed: () {
                setState(() {
                  _loading = true;
                  _error = null;
                });
                _load();
              },
              child: const Text('Try again'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _list() {
    final visible = _visible;
    final missing = _missing;

    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        _privacyNote(),

        if (_docs.isNotEmpty) _chips(),

        if (visible.isEmpty)
          _empty()
        else
          for (var i = 0; i < visible.length; i++)
            _row(visible[i], first: i == 0),

        if (missing.isNotEmpty) ...[
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 26, 20, 12),
            child: DlHeading('Worth adding', fontSize: 21, color: _ink),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final (slug, label) in missing)
                  _SuggestionChip(
                    label: label,
                    onTap: _busy ? null : () => _add(category: slug),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _privacyNote() {
    final car = widget.vehicleName.trim();

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        decoration: BoxDecoration(
          color: _tile,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.lock_outline, size: 19, color: _gold),
            const SizedBox(width: 12),
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    const TextSpan(
                      text: 'Private to you. ',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                    TextSpan(
                      // Named where there is a name. "Paperwork for
                      // your , kept in one place" is what the obvious
                      // interpolation prints for a car with no make.
                      text: car.isEmpty
                          ? 'Paperwork for this vehicle, kept in one place.'
                          : 'Paperwork for your $car, kept in one place.',
                    ),
                  ],
                ),
                style: const TextStyle(
                  fontSize: 14,
                  height: 1.35,
                  color: _ink,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// What there is to see before the phone has been asked.
  ///
  /// A panel and not a forced pop: cancelling Face ID by accident is
  /// one tap, and being thrown off the screen for it is a worse
  /// answer than a button that asks again.
  Widget _lockedView() {
    return Center(
      key: const ValueKey('documents-locked'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 62,
              height: 62,
              decoration: BoxDecoration(
                color: _ink,
                borderRadius: BorderRadius.circular(18),
              ),
              child: const Icon(Icons.lock_outline, color: _gold, size: 27),
            ),
            const SizedBox(height: 18),
            const DlHeading('Locked', fontSize: 24, color: _ink),
            const SizedBox(height: 10),
            const Text(
              'Your paperwork is behind this phone\'s lock. Unlock to '
              'see it.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14.5,
                height: 1.4,
                color: _muted,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 22),
            SizedBox(
              height: 52,
              width: 200,
              child: ElevatedButton(
                onPressed: _unlocking ? null : _unlock,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _gold,
                  foregroundColor: Colors.black,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: _unlocking
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          color: Colors.black,
                        ),
                      )
                    : const Text(
                        'Unlock',
                        style: TextStyle(
                          fontSize: 15.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// All, then one per kind this vehicle actually has.
  ///
  /// Only the kinds present: a row of eight chips, five of which
  /// filter to nothing, is a worse way of saying the list is short.
  Widget _chips() {
    final counts = _counts;

    final kinds = DocumentCategories.all
        .where((slug) => counts.containsKey(slug))
        .toList();

    // Anything stored under a kind this version has never heard of,
    // kept at the end so it can still be filtered to.
    for (final slug in counts.keys) {
      if (!kinds.contains(slug)) kinds.add(slug);
    }

    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        children: [
          _Chip(
            label: 'All',
            count: _docs.length,
            on: _filter == null,
            onTap: () => setState(() => _filter = null),
          ),
          for (final slug in kinds) ...[
            const SizedBox(width: 8),
            _Chip(
              label: DocumentCategories.label(slug),
              count: counts[slug] ?? 0,
              on: _filter == slug,
              onTap: () => setState(() => _filter = slug),
            ),
          ],
        ],
      ),
    );
  }

  Widget _empty() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
      child: Container(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
        decoration: BoxDecoration(
          color: _tile,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DlHeading(
              _filter == null ? 'Nothing saved yet' : 'None of those yet',
              fontSize: 24,
              color: _ink,
            ),
            const SizedBox(height: 6),
            Text(
              !_available
                  ? 'Documents are coming to this vehicle shortly.'
                  : _filter == null
                  ? 'Add your V5C, insurance certificate or last MOT and '
                        'they are here whenever you need them.'
                  : 'Nothing is filed under that yet.',
              style: const TextStyle(
                fontSize: 14.5,
                height: 1.4,
                color: _muted,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(VehicleDocument doc, {required bool first}) {
    final expiry = doc.validUntil;

    return InkWell(
      onTap: () => _open(doc),
      child: Container(
        padding: const EdgeInsets.fromLTRB(20, 14, 10, 14),
        decoration: BoxDecoration(
          border: first ? null : const Border(top: BorderSide(color: _line)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 50,
              height: 50,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: _ink,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                // The type, or a generic word for a file whose type
                // the server did not record.
                doc.fileType.isEmpty ? 'FILE' : doc.fileType,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: _gold,
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    doc.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16.5,
                      fontWeight: FontWeight.w800,
                      color: _ink,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    _subtitle(doc),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13.5, color: _muted),
                  ),
                  if (expiry != null) ...[
                    const SizedBox(height: 3),
                    Text(
                      // Said differently once it has passed, because
                      // "Valid until" a date in the past is the one
                      // thing this line must not quietly become.
                      doc.expired
                          ? 'Expired ${DateFormat('d MMM yyyy').format(expiry)}'
                          : 'Valid until '
                                '${DateFormat('d MMM yyyy').format(expiry)}',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: doc.expired ? _late : _gold,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            PopupMenuButton<String>(
              icon: const Icon(Icons.more_horiz, color: _muted),
              onSelected: (choice) {
                if (choice == 'open') _open(doc);
                if (choice == 'edit') _edit(doc);
                if (choice == 'delete') _delete(doc);
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'open', child: Text('Open')),
                PopupMenuItem(value: 'edit', child: Text('Edit details')),
                PopupMenuItem(value: 'delete', child: Text('Delete')),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// "412 KB · Added 14 Feb 2026", with either half left out when the
  /// server did not send it.
  static String _subtitle(VehicleDocument doc) {
    final parts = <String>[
      if (doc.sizeLabel.isNotEmpty) doc.sizeLabel,
      if (doc.createdAt != null)
        'Added ${DateFormat('d MMM yyyy').format(doc.createdAt!)}',
    ];

    return parts.join(' · ');
  }
}

class _Chip extends StatelessWidget {
  final String label;
  final int count;
  final bool on;
  final VoidCallback onTap;

  const _Chip({
    required this.label,
    required this.count,
    required this.on,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: on ? _DocumentsScreenState._ink : Colors.white,
          border: Border.all(
            color: on
                ? _DocumentsScreenState._ink
                : _DocumentsScreenState._line,
          ),
          borderRadius: BorderRadius.circular(22),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
                color: on ? Colors.white : _DocumentsScreenState._ink,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              '$count',
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
                color: on
                    ? _DocumentsScreenState._gold
                    : _DocumentsScreenState._muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SuggestionChip extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;

  const _SuggestionChip({required this.label, this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: CustomPaint(
        painter: const DashedBorder(radius: 22),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.add,
                size: 17,
                color: _DocumentsScreenState._gold,
              ),
              const SizedBox(width: 7),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: _DocumentsScreenState._ink,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Name it, file it, and say when it runs out.
class _DetailsSheet extends StatefulWidget {
  final String title;
  final String category;
  final DateTime? validUntil;

  const _DetailsSheet({
    required this.title,
    required this.category,
    this.validUntil,
  });

  @override
  State<_DetailsSheet> createState() => _DetailsSheetState();
}

class _DetailsSheetState extends State<_DetailsSheet> {
  late final TextEditingController _title = TextEditingController(
    text: widget.title,
  );

  late String _category = DocumentCategories.all.contains(widget.category)
      ? widget.category
      : 'other';

  late DateTime? _validUntil = widget.validUntil;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();

    final picked = await showDatePicker(
      context: context,
      initialDate: _validUntil ?? DateTime(now.year + 1, now.month, now.day),
      // Backwards as well as forwards: somebody filing an old
      // certificate is recording that it has expired, which is a
      // perfectly good thing to want to keep.
      firstDate: DateTime(now.year - 20),
      lastDate: DateTime(now.year + 20),
    );

    if (picked != null) setState(() => _validUntil = picked);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      // Above the keyboard, which otherwise covers the field this
      // sheet exists for.
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const DlHeading(
                'Document details',
                fontSize: 23,
                color: _DocumentsScreenState._ink,
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _title,
                textCapitalization: TextCapitalization.sentences,
                // Required, and the only required thing here.
                //
                // It used to fall back to "Document", which is what a
                // list of six of them looked like a month later. The
                // file's own name is already in the box, so this is
                // somebody clearing it rather than somebody who has
                // nothing to type.
                decoration: const InputDecoration(
                  labelText: 'Title *',
                  hintText: 'MOT certificate',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 18),
              const Text(
                'What is it?',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: _DocumentsScreenState._ink,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final slug in DocumentCategories.all)
                    ChoiceChip(
                      label: Text(DocumentCategories.label(slug)),
                      selected: _category == slug,
                      onSelected: (_) => setState(() => _category = slug),
                    ),
                ],
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _validUntil == null
                          ? 'No expiry date'
                          : 'Valid until '
                                '${DateFormat('d MMM yyyy').format(_validUntil!)}',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: _DocumentsScreenState._ink,
                      ),
                    ),
                  ),
                  if (_validUntil != null)
                    TextButton(
                      onPressed: () => setState(() => _validUntil = null),
                      child: const Text('Clear'),
                    ),
                  TextButton(
                    onPressed: _pickDate,
                    child: Text(_validUntil == null ? 'Set date' : 'Change'),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              SizedBox(
                height: 54,
                width: double.infinity,
                // Rebuilt as the field is typed in, so Save can be
                // inert until there is a name. A ValueListenableBuilder
                // rather than a setState on every keystroke: the chips
                // and the date row below have no reason to rebuild
                // because somebody pressed a key.
                child: ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _title,
                  builder: (context, value, _) {
                    final title = value.text.trim();

                    return ElevatedButton(
                      // Inert rather than hidden, and never a sheet
                      // that closes having saved nothing: a disabled
                      // button under an empty required field says
                      // which one it is waiting for.
                      onPressed: title.isEmpty
                          ? null
                          : () => Navigator.pop(context, (
                              title: title,
                              category: _category,
                              validUntil: _validUntil,
                            )),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _DocumentsScreenState._gold,
                        foregroundColor: _DocumentsScreenState._ink,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: const Text(
                        'Save',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
