import 'package:drivelife/utils/reminder_terms.dart';
import 'package:flutter_test/flutter_test.dart';

/// What a car's two statutory renewals are called.
///
/// ── WHAT THIS GUARDS ────────────────────────────────────────────────
///
/// One thing above all: that nothing matches a reminder to its slot by
/// comparing it to the word currently on screen. The same slot has
/// been stored as "MOT", "Inspection", "tax" and "Car Tax" depending
/// on when and where it was made, and the screen shows a different one
/// of those depending on where its owner is standing. A match on the
/// visible word puts a British MOT reminder in the Custom box the
/// moment its owner lands in Spain.
void main() {
  group('which words', () {
    test('Britain keeps the British ones', () {
      expect(ReminderTerms.forCountry('GB').inspection, 'MOT');
      expect(ReminderTerms.forCountry('GB').tax, 'Road tax');

      // Not ISO, but the shop screen stores it and so might a user.
      expect(ReminderTerms.forCountry('uk').inspection, 'MOT');
    });

    test('everywhere else gets words that are nobody local', () {
      expect(ReminderTerms.forCountry('DE').inspection, 'Inspection');
      expect(ReminderTerms.forCountry('DE').tax, 'Registration renewal');
      expect(ReminderTerms.forCountry('US').inspection, 'Inspection');
    });

    test('an unknown country counts as Britain', () {
      // The same call the add-vehicle form makes about the
      // registration lookup, for the same reason: an account with no
      // location fix has an empty country and most of them are
      // British, so showing a British owner "Inspection" is the worse
      // of the two mistakes.
      expect(ReminderTerms.forCountry(null).inspection, 'MOT');
      expect(ReminderTerms.forCountry('').inspection, 'MOT');
      expect(ReminderTerms.forCountry('   ').inspection, 'MOT');
    });

    test('Ireland is not folded in', () {
      // Unlike the registration lookup, which shares a database with
      // Britain. An Irish car has an NCT and motor tax, so the neutral
      // pair is closer than a British acronym that does not exist
      // there.
      expect(ReminderTerms.forCountry('IE').inspection, 'Inspection');
    });
  });

  group('which slot a stored word belongs to', () {
    test('every spelling of the inspection ever stored', () {
      for (final stored in const ['MOT', 'mot', ' MOT ', 'Inspection']) {
        expect(ReminderTerms.isInspection(stored), isTrue, reason: stored);
      }
    });

    test('every spelling of the tax ever stored', () {
      for (final stored in const [
        'Road tax',
        'road tax',
        'tax',
        'Car tax',
        'Vehicle tax',
        'Registration renewal',
      ]) {
        expect(ReminderTerms.isTax(stored), isTrue, reason: stored);
      }
    });

    test('and nothing else', () {
      for (final stored in const ['Service', 'Cambelt', 'Taxi', '']) {
        expect(ReminderTerms.isInspection(stored), isFalse, reason: stored);
        expect(ReminderTerms.isTax(stored), isFalse, reason: stored);
      }
    });
  });

  group('showing a stored word', () {
    test('translates the two, in both directions', () {
      // A reminder made in Britain, read abroad.
      expect(ReminderTerms.elsewhere.label('MOT'), 'Inspection');
      expect(ReminderTerms.elsewhere.label('Road tax'), 'Registration renewal');

      // And one made abroad, read in Britain. Both happen to the same
      // person: this is one app and people move.
      expect(ReminderTerms.britain.label('Inspection'), 'MOT');
      expect(ReminderTerms.britain.label('Registration renewal'), 'Road tax');
    });

    test('leaves everything else alone', () {
      // The list is full of words their owners typed. Translating
      // those would be inventing meaning.
      expect(ReminderTerms.elsewhere.label('Cambelt'), 'Cambelt');
      expect(ReminderTerms.elsewhere.label('Service'), 'Service');
      expect(ReminderTerms.britain.label('  Tyres '), 'Tyres');
    });
  });
}
