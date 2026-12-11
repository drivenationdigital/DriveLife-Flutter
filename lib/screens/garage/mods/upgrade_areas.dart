import 'package:flutter/material.dart';

/// One part of a car an upgrade can belong to.
class UpgradeArea {
  final String label;
  final IconData icon;

  /// What to call it where there is half a phone to say it in.
  ///
  /// The Still stock tiles are two to a row, which leaves about 90
  /// points for the words - and "Drivetrain & transmission" cut to
  /// "Drivetrain & transm..." is worse than "Drivetrain", which is
  /// what anybody would say out loud anyway. Only the four that need
  /// it have one; everything else is its own full name, so there is no
  /// second vocabulary to keep in step.
  final String? _short;

  const UpgradeArea(this.label, this.icon, [this._short]);

  String get shortLabel => _short ?? label;
}

/// The areas a build sheet is divided into.
///
/// WHY SIXTEEN AND THEN OTHER
///
/// Sixteen is what it takes to describe a modified car without making
/// people choose the least wrong box. The nine this app started with
/// put a turbo manifold, a remap and an intercooler in one place
/// called Engine, and a roll cage, a dash cam and a tow bar all in
/// Other - so the build sheet of a track car and the build sheet of an
/// overlander read the same.
///
/// Other is outside the count on purpose. It is where the things that
/// are genuinely not a part of the car go, and letting it light a
/// segment of the stock bar would make that bar a count of upgrades
/// wearing a different hat.
///
/// WHY THE OLD LABELS ARE STILL HERE
///
/// mod_type is free text and this app has been storing a different list
/// into it for years: Exterior, Performance / ECU, Electronics,
/// Maintenance, Restoration, Sponsored Upgrade. Those rows exist on
/// real cars. [canonical] moves the ones that have an exact new home;
/// the rest keep the word their owner chose, show under it, and stay
/// selectable while that upgrade is being edited - see [pickerFor].
/// Nothing is rewritten by being looked at.
class UpgradeAreas {
  const UpgradeAreas._();

  /// The sixteen a build sheet is measured against, in the order they
  /// are offered: engine out, then how it is driven, then how it stops
  /// and turns, then how it looks, then what is inside it.
  ///
  /// The order is not alphabetical and should not be made so. It is the
  /// order somebody thinks about a car in, and it is what makes a long
  /// dropdown readable without a search box.
  static const List<UpgradeArea> counted = [
    UpgradeArea('Engine', Icons.settings_outlined),
    UpgradeArea('Tuning & ECU', Icons.bolt),
    UpgradeArea('Intake & cooling', Icons.ac_unit, 'Intake'),
    UpgradeArea('Exhaust', Icons.air),
    UpgradeArea('Drivetrain & transmission', Icons.auto_mode, 'Drivetrain'),
    UpgradeArea('Suspension', Icons.waves),
    UpgradeArea('Brakes', Icons.album_outlined),
    UpgradeArea('Wheels & tyres', Icons.tire_repair),
    UpgradeArea('Bodywork & aero', Icons.directions_car_outlined),
    UpgradeArea(
      'Paint, wrap & protection',
      Icons.format_paint_outlined,
      'Paint & wrap',
    ),
    UpgradeArea('Lighting', Icons.lightbulb_outline),
    UpgradeArea('Interior', Icons.event_seat_outlined),
    UpgradeArea('Audio & tech', Icons.volume_up_outlined),
    UpgradeArea('Safety & track', Icons.sports_score),
    UpgradeArea('Security', Icons.lock_outline),
    UpgradeArea('Off-road & utility', Icons.terrain_outlined, 'Off-road'),
  ];

  static const UpgradeArea other = UpgradeArea('Other', Icons.more_horiz);

  /// Everything offered when adding something new.
  static const List<UpgradeArea> all = [...counted, other];

  /// The icon for a stored mod_type, however it was spelled.
  static IconData iconFor(String type) {
    final area = find(type);
    return area?.icon ?? other.icon;
  }

  /// The area a stored mod_type belongs to, or null if it is a label
  /// this app no longer offers.
  static UpgradeArea? find(String type) {
    final wanted = canonical(type).toLowerCase();

    for (final area in all) {
      if (area.label.toLowerCase() == wanted) return area;
    }

    return null;
  }

  /// A stored mod_type, under the name this app now uses for it.
  ///
  /// ONLY WHERE THE NEW NAME MEANS THE SAME THING, which is the line
  /// this function must not cross. "Performance / ECU" and "Tuning &
  /// ECU" are the same area with a better word on it. "Electronics" is
  /// what this app called audio and tech before it had a word for ECU
  /// work. "Exterior" was the outside of the car, which is now called
  /// Bodywork & aero - the new list splits paint and wrap off as their
  /// own area, so an owner who filed a wrap under Exterior can move it,
  /// but nothing moves it for them.
  ///
  /// Maintenance, Restoration and Sponsored Upgrade have no equivalent
  /// and are returned untouched, because folding them into Other would
  /// quietly tell somebody their restoration was filed as
  /// miscellaneous.
  static String canonical(String type) {
    final trimmed = type.trim();

    switch (trimmed.toLowerCase()) {
      case 'wheels & tyres':
      case 'wheels and tyres':
        return 'Wheels & tyres';
      case 'electronics':
      case 'audio & tech':
      case 'audio and tech':
        return 'Audio & tech';
      case 'performance':
      case 'ecu':
      case 'performance / ecu':
      case 'performance/ecu':
      case 'tuning & ecu':
      case 'tuning and ecu':
        return 'Tuning & ECU';
      case 'exterior':
      case 'bodywork & aero':
      case 'bodywork and aero':
        return 'Bodywork & aero';
      case 'intake & cooling':
      case 'intake and cooling':
        return 'Intake & cooling';
      case 'drivetrain & transmission':
      case 'drivetrain and transmission':
      case 'transmission':
      case 'drivetrain':
        return 'Drivetrain & transmission';
      case 'safety & track':
      case 'safety and track':
        return 'Safety & track';
      case 'off-road & utility':
      case 'off road & utility':
      case 'off-road and utility':
        return 'Off-road & utility';
      case 'paint, wrap & protection':
      case 'paint, wrap and protection':
        return 'Paint, wrap & protection';
      default:
        return trimmed;
    }
  }

  /// Does this area count toward the stock bar?
  static bool isCounted(String type) {
    final wanted = canonical(type).toLowerCase();
    return counted.any((a) => a.label.toLowerCase() == wanted);
  }

  /// The areas to offer while editing an upgrade of [current] type.
  ///
  /// The seventeen, plus whatever this upgrade already is if that is
  /// not one of them. Without the extra entry, opening a Restoration to
  /// fix a typo in its title and pressing save would file it as Other -
  /// the edit screen would have changed something nobody touched.
  static List<UpgradeArea> pickerFor(String? current) {
    if (current == null) return all;

    final trimmed = canonical(current);

    if (trimmed.isEmpty || find(trimmed) != null) return all;

    return [...all, UpgradeArea(trimmed, Icons.history)];
  }
}
