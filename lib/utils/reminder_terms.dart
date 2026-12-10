import 'package:drivelife/providers/user_provider.dart';
import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

/// What a car's two statutory renewals are called, where somebody is.
///
/// ── WHY THIS EXISTS ─────────────────────────────────────────────────
///
/// "MOT" and "Road tax" are British words for two things nearly every
/// country has under a different name. A German car has a TÜV, a
/// Spanish one an ITV, an Irish one an NCT; what they share is an
/// annual inspection and an annual payment to keep the car on the
/// road. Printing the British words to everybody makes the app read
/// as a British app being used abroad, which is exactly what it is
/// trying not to be.
///
/// So Britain keeps MOT and Road tax, and everywhere else gets
/// Inspection and Registration renewal - words that are nobody's
/// local term and therefore wrong for nobody in particular.
///
/// ── THE STORED WORD AND THE SHOWN WORD ──────────────────────────────
///
/// reminder_type is free text on the server and the push repeats it
/// back word for word, so a reminder made abroad stores "Inspection"
/// and the notification says Inspection. That means the same slot can
/// hold either spelling - plus "tax" and "Insurance Renewal" from the
/// dropdown this app had years ago - so nothing matches on equality.
/// [isInspection] and [isTax] are what decide which slot a stored row
/// belongs in, and [label] is what shows it under the local word.
///
/// Nothing is ever rewritten in the database by being looked at. A car
/// taxed in Britain and driven to Spain has not changed what the
/// reminder is for.
class ReminderTerms {
  /// True where the British words are the right ones.
  final bool uk;

  const ReminderTerms._(this.uk);

  static const ReminderTerms britain = ReminderTerms._(true);
  static const ReminderTerms elsewhere = ReminderTerms._(false);

  /// Which set of words a country code gets.
  ///
  /// An unknown country counts as Britain, for the same reason the
  /// registration lookup on the add-vehicle form does: an account with
  /// no location fix yet has an empty country, most of those accounts
  /// are British, and showing a British owner "Inspection" is the
  /// worse of the two mistakes.
  ///
  /// Ireland is deliberately NOT folded in here, unlike the
  /// registration lookup on the add-vehicle form. That shares a
  /// database with Britain; this shares a word with nobody - an Irish
  /// car has an NCT and motor tax, so the neutral pair is closer than
  /// a British acronym that does not exist there. In practice the
  /// server files IE in the GB region anyway, so this only bites if it
  /// ever stops.
  factory ReminderTerms.forCountry(String? country) {
    final code = (country ?? '').trim().toUpperCase();

    if (code.isEmpty || code == 'GB' || code == 'UK') return britain;

    return elsewhere;
  }

  /// The words for whoever is holding the phone.
  ///
  /// Falls back to the British set when there is no UserProvider above
  /// this context at all, which is the case in a widget test. A screen
  /// that cannot be drawn without a provider is a screen that cannot
  /// be drawn in a test, and that is how a four-point overflow reached
  /// a real phone on this feature once already.
  factory ReminderTerms.of(BuildContext context) {
    try {
      final user = Provider.of<UserProvider>(context, listen: false).user;

      return ReminderTerms.forCountry(user?.lastLocation?.country);
    } on ProviderNotFoundException {
      return britain;
    }
  }

  /// The annual roadworthiness test.
  String get inspection => uk ? 'MOT' : 'Inspection';

  /// The annual payment that keeps the car on the road.
  String get tax => uk ? 'Road tax' : 'Registration renewal';

  /// Every spelling of the inspection slot this app has stored.
  static const Set<String> _inspectionWords = {
    'mot',
    'mot test',
    'inspection',
  };

  /// The same for the tax slot. "tax" and "car tax" are what the old
  /// free-text field collected before there was a tile for it.
  static const Set<String> _taxWords = {
    'road tax',
    'registration renewal',
    'registration',
    'tax',
    'car tax',
    'vehicle tax',
  };

  static bool isInspection(String stored) =>
      _inspectionWords.contains(stored.trim().toLowerCase());

  static bool isTax(String stored) =>
      _taxWords.contains(stored.trim().toLowerCase());

  /// A stored reminder_type, under the word used where this person is.
  ///
  /// Anything that is not one of the two comes back untouched: the
  /// list is full of words their owners typed, and translating those
  /// would be inventing meaning.
  String label(String stored) {
    if (isInspection(stored)) return inspection;
    if (isTax(stored)) return tax;

    return stored.trim();
  }
}
