import 'package:drivelife/api/guess_api.dart';
import 'package:flutter_test/flutter_test.dart';

/// The clock as a person would say it.
///
/// These have to agree with dl_guess_clock() in
/// tools/dataadmin-app/dl-guess-admin.php, which writes the same hours
/// onto the admin page. Two formatters, one set of expectations.
void main() {
  String at(int hour, [int minute = 0]) =>
      GuessGame.clockLabel(DateTime(2026, 11, 30, hour, minute));

  group('how a time reads', () {
    test('the hours the game actually runs', () {
      expect(at(8), '8am');
      expect(at(20), '8pm');
    });

    test('the hours it used to run, so a scheduled game still reads '
        'correctly', () {
      // Games saved before the change keep their old times. The label
      // follows the row, so those still say 7.
      expect(at(7), '7am');
      expect(at(19), '7pm');
    });

    test('no minutes on the hour', () {
      // "8:00pm" is how a machine says it. Nobody writing the
      // sentence by hand would.
      expect(at(20), isNot(contains(':')));
    });

    test('minutes when there are any', () {
      expect(at(19, 30), '7:30pm');
      expect(at(8, 5), '8:05am', reason: 'padded, not 8:5am');
    });

    test('midnight and midday, which 12-hour clocks get wrong', () {
      // hour % 12 is 0 for both, so a naive conversion prints "0am".
      expect(at(0), '12am');
      expect(at(12), '12pm');
    });

    test('an unknown time is empty, never a guess', () {
      // The whole point: a sentence with no hour is vague, and a
      // sentence with the wrong hour is wrong.
      expect(GuessGame.clockLabel(null), '');
    });
  });

  group('what the server sends', () {
    GuessGame parse(Map<String, dynamic> extra) =>
        GuessGame.fromMap({'id': 1, 'date': '2026-11-30', ...extra});

    test('the wall clock strings the API actually returns', () {
      final game = parse({
        'opens_at': '2026-11-30 08:00:00',
        'closes_at': '2026-11-30 20:00:00',
      });

      expect(game.opensLabel, '8am');
      expect(game.closesLabel, '8pm');
    });

    test('a server too old to send them says nothing', () {
      // Every label is written to survive this, so the app is vague
      // rather than wrong against a backend that has not been
      // deployed yet.
      final game = parse({});

      expect(game.opensAt, isNull);
      expect(game.opensLabel, '');
      expect(game.closesLabel, '');
    });

    test('rubbish is treated as unknown, not as a crash', () {
      final game = parse({'opens_at': 'not a time', 'closes_at': ''});

      expect(game.opensLabel, '');
      expect(game.closesLabel, '');
    });
  });

  group('the three states of a game', () {
    GuessGame game({required bool open, required bool closed}) => GuessGame(
      id: 1,
      date: '2026-11-30',
      image: '',
      options: const ['A', 'B', 'C', 'D'],
      isOpen: open,
      isClosed: closed,
      points: 50,
      opensAt: DateTime(2026, 11, 30, 8),
      closesAt: DateTime(2026, 11, 30, 20),
    );

    // Between midnight and the opening hour the puzzle exists and is
    // served, but cannot be played. The screen used to read "not
    // closed" as "playable" and left four dead options on show.
    test('before the opening hour it is not yet open', () {
      expect(game(open: false, closed: false).notYetOpen, isTrue);
    });

    test('while it is running it is not', () {
      expect(game(open: true, closed: false).notYetOpen, isFalse);
    });

    // The important half: after close both reads are "cannot play",
    // and treating that as "not yet open" would offer to come back at
    // 8am on a game that finished at 8pm.
    test('after close it is not, however dead the options are', () {
      expect(game(open: false, closed: true).notYetOpen, isFalse);
    });
  });
}
