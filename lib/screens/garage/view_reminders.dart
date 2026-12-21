import 'dart:math' as math;

import 'package:drivelife/api/garage_reminders_service.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/screens/garage/add_reminders.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:drivelife/utils/reminder_terms.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:permission_handler/permission_handler.dart';

/// Which of the four a tile is, independent of what it is called.
///
/// The two statutory ones are named differently inside and outside
/// Britain and have been stored under half a dozen spellings over the
/// years, so nothing here can match on the word. See [ReminderTerms].
enum _Slot { service, insurance, inspection, tax }

class _Essential {
  final _Slot slot;

  /// What it is called where this person is - and, for a new one, the
  /// word that gets stored and read back out in the push.
  final String label;

  final IconData icon;

  const _Essential(this.slot, this.label, this.icon);
}

/// Every reminder on one vehicle.
///
/// WHAT THIS SCREEN IS FOR
///
/// Not a list. The question somebody opens it with is "what is coming
/// up and have I dealt with it", and a column of equal-weight cards
/// sorted by date answers that only after you have read all of them.
/// So the soonest one is a card of its own at the top with the two
/// actions it needs, the four renewals every car has are a fixed grid
/// underneath whether or not they are filled in, and anything else
/// follows.
///
/// The empty slots are the point of that grid. A vehicle with no road
/// tax date shows an outlined Road tax tile saying "Not set" - the old
/// screen showed nothing at all, so the one thing it could usefully
/// have told you was the one thing it left out.
class RemindersScreen extends StatefulWidget {
  final String garageId;

  /// Skips the fetch and draws these instead.
  ///
  /// For tests only. This screen's tiles overflowed by four points in
  /// the first build, and nothing caught it because the screen cannot
  /// be drawn at all without a server answering - so the one thing
  /// worth testing, whether it fits, was the one thing out of reach.
  @visibleForTesting
  final ReminderFeed? initialFeed;

  /// Which set of words to use for the two statutory renewals.
  ///
  /// Normally worked out from where the owner is. Passed in by tests,
  /// which have no UserProvider above them - and the international
  /// words are half as long again as the British ones, so whether four
  /// tiles still fit is a question only a test can answer.
  @visibleForTesting
  final ReminderTerms? terms;

  const RemindersScreen({
    super.key,
    required this.garageId,
    this.initialFeed,
    this.terms,
  });

  @override
  State<RemindersScreen> createState() => _RemindersScreenState();
}

class _RemindersScreenState extends State<RemindersScreen> {
  // ── Palette ────────────────────────────────────────────────────────────────

  static const Color _gold = Color(ThemeProvider.PRIMARY_COLOR_CODE);
  static const Color _ink = Color(0xFF101010);
  static const Color _tile = Color(0xFFF2F2F2);
  static const Color _line = Color(0xFFE2E2E2);
  static const Color _muted = Color(0xFF767676);
  static const Color _warn = Color(0xFFC2521B);
  static const Color _late = Color(0xFFC62828);

  /// The window a progress bar measures against.
  ///
  /// Nothing records when a renewal period started, so a bar cannot
  /// show how much of it has gone. A year is the length of all four of
  /// these in practice, so the bar reads as "how close is this" - which
  /// is the only thing anybody takes from it anyway.
  static const int _window = 365;

  /// Under this many days out, a reminder is called due soon and
  /// changes colour. A month is roughly the notice needed to book an
  /// MOT or to shop an insurance renewal.
  static const int _soon = 30;

  /// What this screen calls the two statutory renewals. Fixed for the
  /// life of the screen: it is a property of where somebody is, and
  /// that does not change while they are reading one car's dates.
  late final ReminderTerms _terms = widget.terms ?? ReminderTerms.of(context);

  /// The four every car has, in the order an owner meets them.
  ///
  /// Service and insurance first because they are the two that exist
  /// everywhere and the two most people actually diarise; the
  /// inspection and the tax after, because they are the pair whose
  /// name changes with the country and the pair somebody is most
  /// likely to be looking up a date for rather than tracking.
  List<_Essential> get _essentials => [
    const _Essential(_Slot.service, 'Service', Icons.build_outlined),
    const _Essential(_Slot.insurance, 'Insurance', Icons.shield_outlined),
    _Essential(_Slot.inspection, _terms.inspection, Icons.fact_check_outlined),
    _Essential(_Slot.tax, _terms.tax, Icons.receipt_long_outlined),
  ];

  // ── State ──────────────────────────────────────────────────────────────────

  List<Map<String, dynamic>> _reminders = [];
  ReminderVehicle? _vehicle;
  bool _loading = true;
  bool _working = false;
  String? _error;

  PermissionStatus? _notificationStatus;

  @override
  void initState() {
    super.initState();

    final seeded = widget.initialFeed;

    if (seeded != null) {
      _reminders = seeded.reminders;
      _vehicle = seeded.vehicle;
      _loading = false;
    } else {
      _load();
    }

    _checkNotificationPermission();
  }

  // ── Data ───────────────────────────────────────────────────────────────────

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final feed = await ReminderApiService.fetchFeed(widget.garageId);

      if (!mounted) return;

      setState(() {
        _reminders = feed.reminders;
        _vehicle = feed.vehicle;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// Everything still outstanding, soonest first.
  ///
  /// A reminder marked done is kept by the server rather than deleted,
  /// so it is filtered here - which is what makes undoing one a matter
  /// of editing its date.
  List<Map<String, dynamic>> get _open {
    final rows = _reminders.where(ReminderApiService.isOutstanding).toList();

    rows.sort((a, b) {
      final x = _dateOf(a);
      final y = _dateOf(b);

      if (x == null) return 1;
      if (y == null) return -1;

      return x.compareTo(y);
    });

    return rows;
  }

  Map<String, dynamic>? get _nextUp {
    final rows = _open;
    return rows.isEmpty ? null : rows.first;
  }

  /// The outstanding reminder for one essential slot, if there is one.
  ///
  /// Matched loosely because reminder_type is free text and always has
  /// been: "Insurance Renewal" came from the old dropdown, "insurance"
  /// from somebody typing it, "MOT" or "Inspection" depending on where
  /// the owner was standing when they added it.
  Map<String, dynamic>? _forEssential(_Slot slot) {
    for (final r in _open) {
      final stored = (r['reminder_type'] ?? '').toString().trim();
      final lower = stored.toLowerCase();

      switch (slot) {
        case _Slot.service:
          if (lower == 'service') return r;
        case _Slot.insurance:
          if (lower.startsWith('insurance')) return r;
        case _Slot.inspection:
          if (ReminderTerms.isInspection(stored)) return r;
        case _Slot.tax:
          if (ReminderTerms.isTax(stored)) return r;
      }
    }

    return null;
  }

  /// Reminders that are not one of the four. Listed in full underneath.
  List<Map<String, dynamic>> get _rest {
    final claimed = <String>{};

    for (final e in _essentials) {
      final match = _forEssential(e.slot);
      if (match != null) claimed.add(match['id'].toString());
    }

    return _open.where((r) => !claimed.contains(r['id'].toString())).toList();
  }

  // ── Dates ──────────────────────────────────────────────────────────────────

  DateTime? _dateOf(Map<String, dynamic> r) =>
      DateTime.tryParse((r['reminder_date'] ?? '').toString());

  /// Whole days from today to the due date. Negative is overdue.
  ///
  /// Both ends are flattened to midnight first. Subtracting two
  /// DateTimes and taking inDays truncates, so a reminder due tomorrow
  /// afternoon, measured from this morning, comes out as 0 - "due
  /// today" for something that is not.
  int _daysUntil(DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    return DateTime(date.year, date.month, date.day).difference(today).inDays;
  }

  String _countLabel(int days) => '${days.abs()}';

  String _countUnit(int days) {
    final n = days.abs();

    if (days < 0) return n == 1 ? 'day late' : 'days late';
    if (days == 0) return 'today';

    return n == 1 ? 'day' : 'days';
  }

  String _longDate(DateTime date) => DateFormat('EEE d MMM yyyy').format(date);

  String _shortDate(DateTime date) => DateFormat('d MMM yyyy').format(date);

  Color _colourFor(int days) {
    if (days < 0) return _late;
    if (days <= _soon) return _warn;
    return _ink;
  }

  /// How full the bar is: 0 at a year out, 1 on the day.
  double _progressFor(int days) =>
      (1 - (days / _window)).clamp(0.0, 1.0).toDouble();

  // ── Notification permission ────────────────────────────────────────────────

  Future<void> _checkNotificationPermission() async {
    try {
      final status = await Permission.notification.status;
      if (!mounted) return;
      setState(() => _notificationStatus = status);
    } catch (_) {
      // No channel to ask on - a test, or a platform that does not
      // gate notifications. The banner stays hidden, which is the
      // right outcome either way: it is a prompt, not a feature.
    }
  }

  Future<void> _requestNotificationPermission() async {
    final status = await Permission.notification.request();
    if (!mounted) return;
    setState(() => _notificationStatus = status);

    if (status.isPermanentlyDenied) await openAppSettings();
  }

  // ── Actions ────────────────────────────────────────────────────────────────

  void _toast(String msg) {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 3),
      ),
    );
  }

  Future<void> _openAdd({String? type}) async {
    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            AddReminderScreen(garageId: widget.garageId, initialType: type),
      ),
    );

    if (result != null) _load();
  }

  Future<void> _openEdit(Map<String, dynamic> reminder) async {
    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            AddReminderScreen(garageId: widget.garageId, reminder: reminder),
      ),
    );

    if (result != null) _load();
  }

  Future<void> _markDone(Map<String, dynamic> reminder) async {
    if (_working) return;

    setState(() => _working = true);

    try {
      final repeated = await ReminderApiService.markDone(
        reminder['id'].toString(),
      );

      if (!mounted) return;

      if (repeated == null) {
        _toast('Marking one done is not available on this account yet');
        return;
      }

      await _load();

      if (!mounted) return;

      if (!repeated) {
        _toast('Marked done');
        return;
      }

      // Say the new date out loud. A repeating reminder does not
      // disappear when it is ticked, it moves - and without being told,
      // that looks like the tap did nothing.
      final moved = _reminders.firstWhere(
        (r) => r['id'].toString() == reminder['id'].toString(),
        orElse: () => <String, dynamic>{},
      );

      final next = moved.isEmpty ? null : _dateOf(moved);

      _toast(
        next == null
            ? 'Marked done. The next one is set.'
            : 'Marked done. Next one ${_shortDate(next)}.',
      );
    } catch (e) {
      if (!mounted) return;
      _toast('Could not update the reminder');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  // ── Pieces ─────────────────────────────────────────────────────────────────

  Widget _notificationBanner() {
    if (_notificationStatus == null ||
        _notificationStatus == PermissionStatus.granted) {
      return const SizedBox.shrink();
    }

    final permanent = _notificationStatus == PermissionStatus.permanentlyDenied;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: GestureDetector(
        onTap: _requestNotificationPermission,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: const Color(0xFFFFF6E6),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.notifications_off_outlined,
                size: 20,
                color: _warn,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  permanent
                      ? 'Notifications are off. Tap to open settings.'
                      : 'Turn on notifications and we will tell you before '
                            'each of these is due.',
                  style: const TextStyle(
                    fontSize: 13.5,
                    height: 1.35,
                    color: Color(0xFF8A4B14),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Text(
                permanent ? 'Settings' : 'Turn on',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: _warn,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _heroCard(Map<String, dynamic> reminder) {
    final date = _dateOf(reminder);
    final days = date == null ? 0 : _daysUntil(date);
    // Through the local word: a reminder stored as "MOT" years ago
    // still reads as the inspection to somebody now living abroad.
    final type = _terms.label(
      (reminder['reminder_type'] ?? 'Reminder').toString(),
    );

    final vehicle = _vehicle;

    final subtitle = vehicle == null || vehicle.isEmpty
        ? null
        : [vehicle.name, vehicle.registration]
              .where((p) => p.isNotEmpty)
              .join('  ·  ');

    return Container(
      margin: const EdgeInsets.fromLTRB(20, 4, 20, 16),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _ink,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(
                width: 86,
                height: 86,
                child: CustomPaint(
                  painter: _RingPainter(
                    progress: date == null ? 0 : _progressFor(days),
                    colour: days < 0 ? _late : _gold,
                  ),
                  child: Center(
                    // scaleDown, because "days late" at a 1.6 text
                    // scale wraps to two lines inside an 86pt circle
                    // and pushes the hero card open.
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            // "Today" on its own. The number and the
                            // unit are two lines everywhere else, but
                            // on the day itself that read "0 / today".
                            days == 0 ? 'Today' : _countLabel(days),
                            style: TextStyle(
                              fontSize: days == 0 ? 19 : 26,
                              height: 1.05,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                          if (days != 0)
                            Text(
                              _countUnit(days),
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 11,
                                color: Color(0xFFBFBFBF),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const DlHeading(
                      'Next up',
                      fontSize: 13,
                      color: _gold,
                      letterSpacing: 1.1,
                    ),
                    const SizedBox(height: 2),
                    DlHeading(
                      '$type due',
                      fontSize: 27,
                      color: Colors.white,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    if (date != null)
                      Text(
                        _longDate(date),
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          color: Color(0xFF9E9E9E),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: SizedBox(
                  height: 48,
                  child: ElevatedButton(
                    onPressed: _working ? null : () => _markDone(reminder),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _gold,
                      disabledBackgroundColor: _gold.withValues(alpha: 0.5),
                      foregroundColor: _ink,
                      elevation: 0,
                      // Tighter than the default 16, and the label
                      // shrinks inside what is left. A tick plus "Mark
                      // as done" is wider than three fifths of a 360pt
                      // card, and wider still at a larger text size.
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_working)
                            const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: _ink,
                              ),
                            )
                          else
                            const Icon(Icons.check, size: 19),
                          const SizedBox(width: 8),
                          const Text(
                            'Mark as done',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: SizedBox(
                  height: 48,
                  child: OutlinedButton(
                    onPressed: () => _openEdit(reminder),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Color(0xFF444444)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'Edit',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _essentialRow(_Essential left, _Essential right) {
    return IntrinsicHeight(
      child: Row(
        // stretch, so the shorter tile matches the taller one rather
        // than floating in the middle of the gap.
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: _essentialTile(left)),
          const SizedBox(width: 12),
          Expanded(child: _essentialTile(right)),
        ],
      ),
    );
  }

  Widget _essentialTile(_Essential slot) {
    final reminder = _forEssential(slot.slot);

    if (reminder == null) return _emptyEssential(slot);

    final date = _dateOf(reminder);
    final days = date == null ? 0 : _daysUntil(date);
    final colour = _colourFor(days);

    return GestureDetector(
      onTap: () => _openEdit(reminder),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: _tile,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: _ink,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(slot.icon, size: 18, color: _gold),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    slot.label,
                    // Two lines, because the words are not all as
                    // short as "MOT". Half a 390pt phone leaves about
                    // 115 points for this, and "Registration renewal"
                    // on one line is "Registration ren..." - the one
                    // thing on the tile that has to be readable.
                    // The pair is an IntrinsicHeight row, so a second
                    // line makes both tiles taller rather than
                    // overflowing one.
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: _ink,
                    ),
                  ),
                ),
              ],
            ),
            if (days <= _soon) ...[
              const SizedBox(height: 7),
              // On its own line rather than beside the title. Beside it,
              // a pill leaves about 36 points for the word, and
              // "Insurance" becomes "Insur...".
              Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: colour.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    days < 0 ? 'Overdue' : 'Due soon',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: colour,
                    ),
                  ),
                ),
              ),
            ],
            // A stated gap AND a Spacer. The Spacer alone collapses to
            // nothing on whichever of the pair is the taller, so the
            // tile with a Due soon pill on it would have its figure
            // touching the pill.
            const SizedBox(height: 14),
            const Spacer(),
            Text(
              days == 0 ? 'Today' : '${_countLabel(days)} ${_countUnit(days)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 21,
                fontWeight: FontWeight.w800,
                color: days < 0 ? _late : _ink,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              date == null ? '' : _shortDate(date),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5, color: _muted),
            ),
            const SizedBox(height: 10),
            // Wrapped in a SizedBox and not left to minHeight: a
            // progress indicator reports no intrinsic height, and
            // IntrinsicHeight would measure this tile as if the bar
            // were not in it.
            SizedBox(
              height: 5,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: date == null ? 0 : _progressFor(days),
                  minHeight: 5,
                  backgroundColor: const Color(0xFFDCDCDC),
                  valueColor: AlwaysStoppedAnimation<Color>(colour),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _emptyEssential(_Essential slot) {
    return GestureDetector(
      onTap: () => _openAdd(type: slot.label),
      // Opaque because this tile is an outline and nothing else: with
      // no painted background, every tap that misses a word would go
      // straight through to the list behind it.
      behavior: HitTestBehavior.opaque,
      child: CustomPaint(
        painter: const _DashedBorderPainter(),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: const Color(0xFFEDEDED),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(slot.icon, size: 18, color: _muted),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      slot.label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: _muted,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              const Spacer(),
              const Text(
                'Not set',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: _ink,
                ),
              ),
              // "Never miss a renewal" sat here on all four empty
              // tiles. Four copies of a line that says nothing the
              // word above it has not already said.
              const SizedBox(height: 10),
              // scaleDown on a row of two fixed things, because half a
              // narrow phone minus the padding is 126 points and this
              // row is close enough to that to go over in a language
              // with a longer word for it.
              const Align(
                alignment: Alignment.centerLeft,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.add, size: 16, color: _gold),
                      SizedBox(width: 5),
                      Text(
                        'Add date',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: _gold,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _otherRow(Map<String, dynamic> reminder) {
    final date = _dateOf(reminder);
    final days = date == null ? 0 : _daysUntil(date);
    final colour = _colourFor(days);
    final notes = (reminder['notes'] ?? '').toString();

    return GestureDetector(
      onTap: () => _openEdit(reminder),
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _line),
        ),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: _tile,
                borderRadius: BorderRadius.circular(11),
              ),
              child: const Icon(
                Icons.notifications_none_rounded,
                size: 19,
                color: _ink,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    (reminder['reminder_type'] ?? '').toString(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: _ink,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    date == null ? '' : _shortDate(date),
                    style: const TextStyle(fontSize: 13, color: _muted),
                  ),
                  if (notes.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      notes,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12.5, color: _muted),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              days == 0 ? 'Today' : '${_countLabel(days)} ${_countUnit(days)}',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: colour,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        surfaceTintColor: Theme.of(context).scaffoldBackgroundColor,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new, color: _ink, size: 20),
          onPressed: () => Navigator.pop(context),
        ),
        centerTitle: true,
        title: const Text(
          'Reminders',
          style: TextStyle(
            color: _ink,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: _gold))
          : _error != null
          ? _errorView()
          : RefreshIndicator(color: _gold, onRefresh: _load, child: _list()),
      bottomNavigationBar: _loading || _error != null
          ? null
          : SafeArea(
              minimum: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: SizedBox(
                height: 56,
                child: ElevatedButton.icon(
                  onPressed: () => _openAdd(),
                  icon: const Icon(Icons.add, size: 21),
                  label: const Text(
                    'Add reminder',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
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

  Widget _list() {
    final next = _nextUp;
    final rest = _rest;

    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        _notificationBanner(),

        if (next != null) _heroCard(next) else _nothingDue(),

        const Padding(
          padding: EdgeInsets.fromLTRB(20, 8, 20, 12),
          child: DlHeading('The essentials', fontSize: 21, color: _ink),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          // Rows of two, not a GridView.
          //
          // Every way of sizing a grid cell states the height up front:
          // childAspectRatio derives it from the screen's width, and
          // mainAxisExtent is a number somebody typed. Both are a guess
          // about type that has to be re-guessed for every font size
          // the system can be set to, and being four points short of
          // the truth is an overflow stripe, not a tight fit.
          //
          // IntrinsicHeight asks the tiles instead. The pair ends up as
          // tall as the taller of the two and no taller, at any text
          // size, on any phone, with nothing to keep in step.
          child: Column(
            children: [
              _essentialRow(_essentials[0], _essentials[1]),
              const SizedBox(height: 12),
              _essentialRow(_essentials[2], _essentials[3]),
            ],
          ),
        ),

        if (rest.isNotEmpty) ...[
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 26, 20, 12),
            child: DlHeading('Everything else', fontSize: 21, color: _ink),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(children: rest.map(_otherRow).toList()),
          ),
        ],
      ],
    );
  }

  Widget _nothingDue() {
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 4, 20, 16),
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
      decoration: BoxDecoration(
        color: _tile,
        borderRadius: BorderRadius.circular(20),
      ),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DlHeading('Nothing due', fontSize: 24, color: _ink),
          SizedBox(height: 6),
          Text(
            'Add a date below and we will tell you before it comes round.',
            style: TextStyle(fontSize: 14.5, height: 1.4, color: _muted),
          ),
        ],
      ),
    );
  }

  Widget _errorView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 44, color: _late),
            const SizedBox(height: 14),
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 14.5, color: _muted),
            ),
            const SizedBox(height: 18),
            ElevatedButton(
              onPressed: _load,
              style: ElevatedButton.styleFrom(
                backgroundColor: _gold,
                foregroundColor: _ink,
                elevation: 0,
              ),
              child: const Text('Try again'),
            ),
          ],
        ),
      ),
    );
  }
}

/// The countdown ring on the hero card.
///
/// A hand-drawn arc rather than a CircularProgressIndicator, because
/// that widget cannot draw the track in one colour and the sweep in
/// another at the stroke width and cap this needs.
class _RingPainter extends CustomPainter {
  final double progress;
  final Color colour;

  const _RingPainter({required this.progress, required this.colour});

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 6.0;

    final centre = (Offset.zero & size).center;
    final radius = (math.min(size.width, size.height) - stroke) / 2;

    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = const Color(0xFF2E2E2E);

    canvas.drawCircle(centre, radius, track);

    if (progress <= 0) return;

    final sweep = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..color = colour;

    canvas.drawArc(
      Rect.fromCircle(center: centre, radius: radius),
      -math.pi / 2,
      2 * math.pi * progress.clamp(0.0, 1.0),
      false,
      sweep,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.progress != progress || old.colour != colour;
}

/// A dashed outline, for the slots that have no date yet.
///
/// Dashed and not solid so an empty slot reads as a gap to fill rather
/// than as a card that failed to load.
class _DashedBorderPainter extends CustomPainter {
  const _DashedBorderPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = const Color(0xFFCFCFCF);

    final outline = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          Offset.zero & size,
          const Radius.circular(16),
        ),
      );

    const dash = 5.0;
    const gap = 4.0;

    for (final metric in outline.computeMetrics()) {
      var distance = 0.0;

      while (distance < metric.length) {
        final end = math.min(distance + dash, metric.length);
        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance = end + gap;
      }
    }
  }

  @override
  bool shouldRepaint(_DashedBorderPainter oldDelegate) => false;
}
