import 'package:audioplayers/audioplayers.dart';
import 'package:drivelife/api/trivia_api.dart';
import 'package:drivelife/services/trivia_sounds.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the app may know, and when.
///
/// The ten seconds is the whole game, and it only works because the
/// question is not in the app until the clock starts. These are about
/// the states that follow from that - and about telling "never played"
/// apart from "played and ran out", which look the same on screen and
/// must not be the same in the data.
void main() {
  TriviaGame game(Map<String, dynamic> extra) => TriviaGame.fromMap({
    'id': 12,
    'number': 12,
    'date': '2026-12-02',
    'is_open': true,
    'is_closed': false,
    'seconds': 10,
    'points': 50,
    'play_count': 3,
    'revealed': false,
    'answered': false,
    'opens_at': '2026-12-02 08:00:00',
    'closes_at': '2026-12-02 20:00:00',
    ...extra,
  });

  group('what the server has told us', () {
    test('an unrevealed question carries no question and no options', () {
      // Not a parse failure. The server withholds them until the clock
      // starts, so the screen has to be able to tell "nothing to show"
      // from "still loading" - and this is what it reads.
      final today = game({});

      expect(today.revealed, isFalse);
      expect(today.question, isEmpty);
      expect(today.options, isEmpty);
    });

    test('a revealed one carries both', () {
      final today = game({
        'revealed': true,
        'category': 'Supercars',
        'question': 'Which was the first production road car to top 200mph?',
        'options': ['Porsche 959', 'Ferrari F40', 'Jaguar XJ220', 'Countach'],
        'remaining_ms': 7400,
      });

      expect(today.options.length, 4);
      expect(today.remainingMs, 7400);
      expect(today.category, 'Supercars');
    });
  });

  group('the three states of a day', () {
    test('before 8am it is not yet open', () {
      expect(game({'is_open': false}).notYetOpen, isTrue);
    });

    test('while it runs it is not', () {
      expect(game({}).notYetOpen, isFalse);
    });

    // The important half: after close both reads are "cannot play",
    // and treating that as "not yet open" would offer to come back at
    // 8am on a question that finished at 8pm.
    test('after close it is not', () {
      final closed = game({'is_open': false, 'is_closed': true});

      expect(closed.notYetOpen, isFalse);
    });
  });

  group('ran out of time is not the same as never played', () {
    test('revealed and unanswered is ran out', () {
      final out = game({'revealed': true, 'answered': false});

      expect(out.ranOut, isTrue);
    });

    test('never revealed is not', () {
      // Both draw as "Missed" in the history list. They are different
      // facts and the data keeps them apart: one person saw the
      // question, the other never opened the app.
      expect(game({}).ranOut, isFalse);
    });

    test('answered is not', () {
      final done = game({'revealed': true, 'answered': true, 'my_choice': 2});

      expect(done.ranOut, isFalse);
      expect(done.myChoice, 2);
    });
  });

  group('the numbers as a person would say them', () {
    test('the time taken reads to one decimal', () {
      final done = game({'my_elapsed_ms': 1340});

      expect(done.elapsedLabel, '1.3s');
    });

    test('no time taken says nothing rather than zero', () {
      // "0.0s" on a question somebody never answered would read as an
      // impossibly fast correct answer.
      expect(game({}).elapsedLabel, isEmpty);
    });

    test('the clock reads as a person would say it', () {
      final today = game({});

      expect(today.opensLabel, '8am');
      expect(today.closesLabel, '8pm');
    });

    test('a server too old to send the window says nothing', () {
      final old = game({'opens_at': '', 'closes_at': ''});

      expect(old.opensLabel, isEmpty);
      expect(old.closesLabel, isEmpty);
    });
  });

  group('defaults a stale server cannot break', () {
    test('a missing timer falls back to ten seconds', () {
      final bare = TriviaGame.fromMap({'id': 1, 'date': '2026-12-02'});

      expect(bare.seconds, 10);
      expect(bare.points, 50);
      expect(bare.revealed, isFalse);
      expect(bare.myCorrect, isNull);
    });
  });

  group('the audio session is a legal one', () {
    // AudioContext asserts on illegal category/option pairs, and the
    // first version of this paired `ambient` with `mixWithOthers`.
    // That throws the instant the screen opens, and nothing short of
    // running the app would have caught it - which is why the value
    // now lives somewhere a test can build.
    test('building it does not throw', () {
      expect(() => TriviaSounds.audioContext, returnsNormally);
    });

    test('iOS obeys the silent switch', () {
      // `ambient` is the whole reason somebody can silence a game
      // they are playing in a meeting. Anything else here - playback
      // especially - ignores the switch and keeps beeping.
      expect(
        TriviaSounds.audioContext.iOS.category,
        AVAudioSessionCategory.ambient,
      );
    });

    test('Android does not take audio focus', () {
      // Taking focus pauses whatever the person was listening to. A
      // 55ms tick is not worth stopping somebody's podcast for.
      expect(
        TriviaSounds.audioContext.android.audioFocus,
        AndroidAudioFocus.none,
      );
    });
  });
}
