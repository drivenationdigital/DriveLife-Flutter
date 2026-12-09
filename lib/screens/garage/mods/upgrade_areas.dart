import 'package:flutter/material.dart';

/// One part of a car an upgrade can belong to.
class UpgradeArea {
  final String label;
  final IconData icon;

  const UpgradeArea(this.label, this.icon);
}

/// The areas a build sheet is divided into.
///
/// WHY THERE ARE NINE AND THEN OTHER
///
/// The build sheet counts "5 of 9 areas modified", and that number only
/// means something if the nine are a fixed set that covers a car. Other
/// is the tenth chip and is deliberately outside the count: it is where
/// a tow bar or a dash cam goes, and letting it light a segment would
/// make the bar a count of upgrades wearing a different hat.
///
/// WHY THE OLD LABELS ARE STILL HERE
///
/// mod_type is free text and this app has been storing a different
/// list into it for years: Electronics, Maintenance, Restoration,
/// Sponsored Upgrade. Those rows exist on real cars. [canonical] moves
/// the two that have an exact new home; the rest keep the word their
/// owner chose, show under it, and stay selectable while that upgrade
/// is being edited - see [pickerFor]. Nothing is rewritten by being
/// looked at.
class UpgradeAreas {
  const UpgradeAreas._();

  /// The nine a build sheet is measured against.
  static const List<UpgradeArea> counted = [
    UpgradeArea('Engine', Icons.settings_outlined),
    UpgradeArea('Exhaust', Icons.air),
    UpgradeArea('Suspension', Icons.waves),
    UpgradeArea('Brakes', Icons.album_outlined),
    UpgradeArea('Wheels & tyres', Icons.tire_repair),
    UpgradeArea('Exterior', Icons.directions_car_outlined),
    UpgradeArea('Interior', Icons.event_seat_outlined),
    UpgradeArea('Performance / ECU', Icons.bolt),
    UpgradeArea('Audio & tech', Icons.volume_up_outlined),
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
  /// Only where the new name means the same thing. "Wheels & Tyres"
  /// differs by one capital and "Electronics" is what this app called
  /// audio and tech before it had a word for ECU work. Maintenance,
  /// Restoration and Sponsored Upgrade have no equivalent and are
  /// returned untouched, because folding them into Other would quietly
  /// tell somebody their restoration was filed as miscellaneous.
  static String canonical(String type) {
    final trimmed = type.trim();

    switch (trimmed.toLowerCase()) {
      case 'wheels & tyres':
      case 'wheels and tyres':
        return 'Wheels & tyres';
      case 'electronics':
        return 'Audio & tech';
      case 'performance':
      case 'ecu':
      case 'performance / ecu':
      case 'performance/ecu':
        return 'Performance / ECU';
      default:
        return trimmed;
    }
  }

  /// Does this area count toward "x of 9 modified"?
  static bool isCounted(String type) {
    final wanted = canonical(type).toLowerCase();
    return counted.any((a) => a.label.toLowerCase() == wanted);
  }

  /// The chips to offer while editing an upgrade of [current] type.
  ///
  /// The ten, plus whatever this upgrade already is if that is not one
  /// of them. Without the extra chip, opening a Restoration to fix a
  /// typo in its title and pressing save would file it as Other - the
  /// edit screen would have changed something nobody touched.
  static List<UpgradeArea> pickerFor(String? current) {
    if (current == null) return all;

    final trimmed = canonical(current);

    if (trimmed.isEmpty || find(trimmed) != null) return all;

    return [...all, UpgradeArea(trimmed, Icons.history)];
  }
}
