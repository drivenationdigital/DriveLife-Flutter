import 'package:drivelife/api/garage_reminders_service.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/providers/user_provider.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:drivelife/utils/reminder_terms.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// One of the eight things a reminder can be for.
///
/// The label is also what gets stored, because reminder_type is free
/// text on the server and the notification repeats it back to the owner
/// word for word. So "Road tax" in this list is "Road tax" in the push -
/// and "Inspection", for somebody outside Britain, is Inspection in the
/// push rather than a British acronym they do not use. See
/// [ReminderTerms].
class _ReminderKind {
  final String label;
  final IconData icon;

  const _ReminderKind(this.label, this.icon);
}

/// Add or edit one reminder.
///
/// WHY THE TYPES ARE TILES AND NOT A DROPDOWN
///
/// This screen used a dropdown of five options, and the five did not
/// include road tax, tyres or breakdown cover - the owner had to pick
/// "Other" and type the word. A grid shows every option at once, costs
/// one tap instead of three, and makes the gap deliberate: whatever is
/// not in the eight is Custom, rather than missing.
class AddReminderScreen extends StatefulWidget {
  final String garageId;
  final Map<String, dynamic>? reminder; // For edit mode

  /// Which tile to start on.
  ///
  /// Set when the owner taps an empty slot in The Essentials, so that
  /// "add a road tax date" opens with road tax already chosen rather
  /// than asking the question they just answered.
  final String? initialType;

  /// Which set of words to use for the two statutory renewals. Tests
  /// only; see RemindersScreen.terms.
  @visibleForTesting
  final ReminderTerms? terms;

  const AddReminderScreen({
    super.key,
    required this.garageId,
    this.reminder,
    this.initialType,
    this.terms,
  });

  @override
  State<AddReminderScreen> createState() => _AddReminderScreenState();
}

class _AddReminderScreenState extends State<AddReminderScreen> {
  // ── Palette ────────────────────────────────────────────────────────────────

  static const Color _gold = Color(ThemeProvider.PRIMARY_COLOR_CODE);
  static const Color _ink = Color(0xFF101010);
  static const Color _tile = Color(0xFFF2F2F2);
  static const Color _line = Color(0xFFE2E2E2);
  static const Color _muted = Color(0xFF767676);

  // ── Options ────────────────────────────────────────────────────────────────

  static const String _customLabel = 'Custom';

  /// What the two statutory renewals are called where this person is.
  late final ReminderTerms _terms = widget.terms ?? ReminderTerms.of(context);

  /// Neutral icons on purpose.
  ///
  /// Road tax carried a pound sign in the design. Putting a currency on
  /// it would make the screen read as a UK screen to somebody taxing a
  /// car in euros - and the label itself no longer says MOT to them
  /// either.
  ///
  /// The first four are in the same order as The Essentials grid on
  /// the screen before this one. Two screens one tap apart listing the
  /// same four things in different orders is the kind of thing that
  /// makes an app feel assembled rather than designed.
  List<_ReminderKind> get _kinds => [
    const _ReminderKind('Service', Icons.build_outlined),
    const _ReminderKind('Insurance', Icons.shield_outlined),
    _ReminderKind(_terms.inspection, Icons.fact_check_outlined),
    _ReminderKind(_terms.tax, Icons.receipt_long_outlined),
    const _ReminderKind('Tyres', Icons.tire_repair),
    const _ReminderKind('Warranty', Icons.workspace_premium_outlined),
    const _ReminderKind('Breakdown', Icons.warning_amber_rounded),
    const _ReminderKind(_customLabel, Icons.add),
  ];

  /// The tile a stored reminder_type belongs on, or null for none.
  ///
  /// Not equality. The same slot has been stored as "MOT", "Inspection"
  /// and plain "tax" depending on when and where it was made, and a
  /// reminder that comes back as Custom with its own word in a text box
  /// looks like the app forgot what you picked.
  String? _kindFor(String stored) {
    final trimmed = stored.trim();

    if (trimmed.isEmpty) return null;

    if (ReminderTerms.isInspection(trimmed)) return _terms.inspection;
    if (ReminderTerms.isTax(trimmed)) return _terms.tax;
    if (trimmed.toLowerCase().startsWith('insurance')) return 'Insurance';

    for (final kind in _kinds) {
      if (kind.label.toLowerCase() == trimmed.toLowerCase()) return kind.label;
    }

    return null;
  }

  /// Whole days before the date. 0 is the day itself.
  ///
  /// These four numbers are the contract with the server: garage.php
  /// drops anything that is not one of them, and notify-jobs.php turns
  /// each one into a night it wakes up. A fifth option means adding it
  /// in all three places.
  static const Map<int, String> _leadLabels = {
    30: '1 month before',
    14: '2 weeks before',
    7: '1 week before',
    0: 'On the day',
  };

  /// What a brand new reminder starts with.
  ///
  /// A fortnight is long enough to book an MOT and short enough to
  /// still matter when it lands; the day itself is the backstop. A
  /// reminder made before the app offered this choice has no stored
  /// answer, and the server keeps sending those at 7, 2 and 1 days.
  static const Set<int> _defaultLeads = {14, 0};

  // ── State ──────────────────────────────────────────────────────────────────

  final _customCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();

  String? _kind;
  DateTime? _date;
  final Set<int> _leads = {..._defaultLeads};
  bool _repeat = true;
  bool _saving = false;

  bool get _isEdit => widget.reminder != null;
  bool get _isCustom => _kind == _customLabel;

  @override
  void initState() {
    super.initState();
    _loadReminder();
    _notesCtrl.addListener(_onNotesChanged);
  }

  @override
  void dispose() {
    _notesCtrl.removeListener(_onNotesChanged);
    _customCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  /// Only the counter depends on the notes, so only the counter is
  /// worth a rebuild. Without this the whole form rebuilds per keypress.
  void _onNotesChanged() => setState(() {});

  // ── Loading an existing reminder ───────────────────────────────────────────

  void _loadReminder() {
    if (!_isEdit) {
      final wanted = widget.initialType;

      // Through the same matcher as a stored one: an empty slot on the
      // screen before hands over the word IT is showing, and a caller
      // elsewhere may still hand over "MOT".
      if (wanted != null) _kind = _kindFor(wanted);

      return;
    }

    final r = widget.reminder!;
    final stored = (r['reminder_type'] ?? '').toString().trim();

    // Reminders made by the old dropdown stored "Insurance Renewal" and
    // "Other", and one made in Britain and opened abroad says "MOT".
    final matched = _kindFor(stored);

    if (matched != null) {
      _kind = matched;
    } else if (stored.isNotEmpty) {
      _kind = _customLabel;
      _customCtrl.text = stored;
    }

    _notesCtrl.text = (r['notes'] ?? '').toString();
    _date = DateTime.tryParse((r['reminder_date'] ?? '').toString());

    // lead_days absent means an older server or an older reminder, and
    // in both cases the honest thing to show is the schedule it is
    // actually on: 7 and 2 and 1 days. 7 is the only one of those this
    // screen can draw, so that is what it ticks.
    final raw = r['lead_days'];

    if (raw != null) {
      _leads
        ..clear()
        ..addAll(
          raw
              .toString()
              .split(',')
              .map((p) => int.tryParse(p.trim()))
              .whereType<int>()
              .where(_leadLabels.containsKey),
        );
    } else {
      _leads
        ..clear()
        ..add(7);
    }

    final repeat = r['repeat_yearly'];
    _repeat = repeat != null && repeat.toString() != '0';
  }

  // ── Dates ──────────────────────────────────────────────────────────────────

  /// Months, counted the way a person counts them.
  ///
  /// DateTime(2026, 2, 31) silently becomes 3 March, so "in 1 month"
  /// from 31 January would land in March. Clamping to the last day of
  /// the target month gives 28 February, which is what anybody saying
  /// "a month from the 31st" means.
  DateTime _addMonths(DateTime from, int months) {
    final month = from.month + months;
    final year = from.year + (month - 1) ~/ 12;
    final normalised = (month - 1) % 12 + 1;
    final lastDay = DateTime(year, normalised + 1, 0).day;

    return DateTime(year, normalised, from.day.clamp(1, lastDay));
  }

  bool _isQuickDate(int months) {
    if (_date == null) return false;

    final target = _addMonths(_today(), months);

    return _date!.year == target.year &&
        _date!.month == target.month &&
        _date!.day == target.day;
  }

  DateTime _today() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  Future<void> _pickDate() async {
    final today = _today();

    final picked = await showDatePicker(
      context: context,
      initialDate: _date != null && _date!.isAfter(today) ? _date! : today,
      firstDate: today,
      lastDate: DateTime(today.year + 20),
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

    if (picked != null) setState(() => _date = picked);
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

    if (_kind == null) {
      _toast('Pick what the reminder is for');
      return;
    }

    if (_isCustom && _customCtrl.text.trim().isEmpty) {
      _toast('Give the reminder a name');
      return;
    }

    if (_date == null) {
      _toast('Pick when it is due');
      return;
    }

    final user = Provider.of<UserProvider>(context, listen: false).user;

    if (user == null) {
      _toast('User not logged in');
      return;
    }

    // Soonest last, matching how the server stores it, so a round trip
    // through save-and-reopen does not reorder what the owner chose.
    final leads = _leads.toList()..sort((a, b) => b.compareTo(a));

    final payload = <String, dynamic>{
      'garage_id': widget.garageId,
      'reminder_type': _isCustom ? _customCtrl.text.trim() : _kind,
      'reminder_date': _date!.toIso8601String(),
      'notes': _notesCtrl.text.trim(),
      // Sent even when empty. "" is the owner saying they want this
      // reminder on the list but not in their notifications, which is
      // a different answer from never having chosen.
      'lead_days': leads.join(','),
      'repeat_yearly': _repeat ? 1 : 0,
    };

    setState(() => _saving = true);

    try {
      if (_isEdit) {
        await ReminderApiService.updateReminder(
          payload,
          widget.reminder!['id'].toString(),
          user.id.toString(),
        );
      } else {
        await ReminderApiService.addReminder(payload, user.id.toString());
      }

      if (!mounted) return;

      _toast(_isEdit ? 'Reminder updated' : 'Reminder saved');
      Navigator.pop(context, _isEdit ? 'updated' : 'added');
    } catch (e) {
      if (!mounted) return;
      _toast(_isEdit ? 'Could not update the reminder' : 'Could not save it');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete reminder'),
        content: const Text(
          'This removes the reminder and its notifications. '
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

    if (confirmed != true) return;
    if (!mounted) return;

    final user = Provider.of<UserProvider>(context, listen: false).user;

    if (user == null) {
      _toast('User not logged in');
      return;
    }

    setState(() => _saving = true);

    try {
      await ReminderApiService.deleteReminder(
        widget.reminder!['id'].toString(),
        user.id.toString(),
      );

      if (!mounted) return;

      _toast('Reminder deleted');
      Navigator.pop(context, 'deleted');
    } catch (e) {
      if (!mounted) return;
      _toast('Could not delete the reminder');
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

  Widget _kindTile(_ReminderKind kind) {
    final selected = _kind == kind.label;

    return Semantics(
      button: true,
      selected: selected,
      label: kind.label,
      child: GestureDetector(
        onTap: () => setState(() {
          _kind = kind.label;
          if (!_isCustom) _customCtrl.clear();
        }),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          decoration: BoxDecoration(
            color: selected ? _ink : _tile,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                kind.icon,
                size: 24,
                color: selected ? _gold : _ink,
              ),
              const SizedBox(height: 10),
              // Flexible, so the FittedBox below has a height to fit
              // INTO. A Column hands its children unbounded main-axis
              // room, and a FittedBox with unbounded room never scales
              // anything down - it just reports its natural size and
              // the cell overflows by a fraction of a point at a large
              // text size.
              Flexible(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  child: FittedBox(
                  // scaleDown and not ellipsis. "Breakdown" is 9
                  // characters in a 69pt cell on a small phone, and
                  // "Breakdow..." tells you less than the same word a
                  // point smaller.
                    fit: BoxFit.scaleDown,
                    child: Text(
                      // Broken at the space rather than left to the
                      // layout, because a FittedBox hands its child
                      // unbounded width - so a two-word label never
                      // wraps, it just shrinks. "Registration renewal"
                      // on one line in a 70pt cell comes out about six
                      // points tall; on two it is nearly full size.
                      kind.label.replaceAll(' ', '\n'),
                      maxLines: 2,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: selected ? Colors.white : _ink,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _quickDate(String label, int months) {
    final selected = _isQuickDate(months);

    return GestureDetector(
      onTap: () => setState(() => _date = _addMonths(_today(), months)),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        decoration: BoxDecoration(
          color: selected ? _ink : Colors.white,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: selected ? _ink : _line, width: 1.4),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : _ink,
          ),
        ),
      ),
    );
  }

  Widget _leadChip(int days) {
    final selected = _leads.contains(days);

    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        onTap: () => setState(() {
          if (!_leads.remove(days)) _leads.add(days);
        }),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: selected ? _ink : Colors.white,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: selected ? _ink : _line, width: 1.4),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                selected ? Icons.check : Icons.add,
                size: 17,
                color: selected ? _gold : _muted,
              ),
              const SizedBox(width: 7),
              Text(
                _leadLabels[days]!,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: selected ? Colors.white : _ink,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _dateField() {
    final has = _date != null;

    final text = has
        ? '${_date!.day.toString().padLeft(2, '0')}/'
              '${_date!.month.toString().padLeft(2, '0')}/'
              '${_date!.year}'
        : 'dd/mm/yyyy';

    return GestureDetector(
      onTap: _pickDate,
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
                text,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  color: has ? _ink : _muted,
                ),
              ),
            ),
            const Icon(Icons.calendar_today_outlined, size: 20, color: _ink),
          ],
        ),
      ),
    );
  }

  Widget _repeatCard() {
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
                  'Repeat every year',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: _ink,
                  ),
                ),
                SizedBox(height: 3),
                Text(
                  'The next one is set when you mark this done',
                  style: TextStyle(fontSize: 13.5, color: _muted, height: 1.3),
                ),
              ],
            ),
          ),
          Switch(
            value: _repeat,
            activeThumbColor: Colors.white,
            activeTrackColor: _ink,
            onChanged: (v) => setState(() => _repeat = v),
          ),
        ],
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
        title: Text(
          _isEdit ? 'Edit reminder' : 'Add reminder',
          style: const TextStyle(
            color: _ink,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 28),
        children: [
          // ── What is it for ──────────────────────────────────────────
          _section("What's it for?"),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            // A stated height, not a ratio: four across a 320pt phone
            // is a 69pt cell, and a square one of those is shorter than
            // the icon and label that go in it.
            child: GridView(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 4,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                mainAxisExtent: 78,
              ),
              children: _kinds.map(_kindTile).toList(),
            ),
          ),

          // The name box only exists when Custom is the answer, and it
          // animates so the grid below does not jump.
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            child: _isCustom
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                    child: TextField(
                      controller: _customCtrl,
                      textCapitalization: TextCapitalization.sentences,
                      maxLength: 40,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                      decoration: InputDecoration(
                        counterText: '',
                        hintText: 'What is it? e.g. Cambelt, Ferry booking',
                        hintStyle: const TextStyle(color: _muted, fontSize: 15),
                        filled: true,
                        fillColor: _tile,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 16,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),

          // ── When is it due ──────────────────────────────────────────
          _section('When is it due?'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                _quickDate('In 1 month', 1),
                _quickDate('In 6 months', 6),
                _quickDate('In 1 year', 12),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Text(
              'Or pick a date',
              style: TextStyle(fontSize: 14, color: _muted),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: _dateField(),
          ),

          // ── Remind me ───────────────────────────────────────────────
          _section('Remind me'),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
            child: Text(
              _leads.isEmpty
                  // Said plainly, because an empty set here is a real
                  // choice and not a mistake - but it is also the one
                  // state where this screen quietly does nothing.
                  ? 'No notifications. The reminder still shows here.'
                  : 'Pick as many as you like.',
              style: const TextStyle(fontSize: 14, color: _muted),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Wrap(
              spacing: 10,
              runSpacing: 10,
              children: _leadLabels.keys.map(_leadChip).toList(),
            ),
          ),

          // ── Repeat ──────────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
            child: _repeatCard(),
          ),

          // ── Notes ───────────────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 8),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Notes',
                    style: TextStyle(fontSize: 14, color: _muted),
                  ),
                ),
                Text(
                  '${_notesCtrl.text.characters.length}/500',
                  style: const TextStyle(fontSize: 13, color: _muted),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: TextField(
              controller: _notesCtrl,
              maxLines: 4,
              maxLength: 500,
              textCapitalization: TextCapitalization.sentences,
              style: const TextStyle(fontSize: 15.5),
              decoration: InputDecoration(
                counterText: '',
                hintText: 'Garage, policy number, anything useful',
                hintStyle: const TextStyle(color: _muted, fontSize: 15),
                filled: true,
                fillColor: _tile,
                contentPadding: const EdgeInsets.all(18),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),

          if (_isEdit)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 22, 20, 0),
              child: TextButton.icon(
                onPressed: _saving ? null : _delete,
                icon: const Icon(Icons.delete_outline, size: 19),
                label: const Text(
                  'Delete reminder',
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

      // Sticky, because the form is taller than a phone and the button
      // was previously a word in the app bar that people did not find.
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
                : Text(
                    _isEdit ? 'Save changes' : 'Save reminder',
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
