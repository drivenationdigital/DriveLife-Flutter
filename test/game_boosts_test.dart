import 'package:drivelife/api/guess_api.dart';
import 'package:drivelife/api/trivia_api.dart';
import 'package:drivelife/models/game_boosts.dart';
import 'package:flutter_test/flutter_test.dart';

/// What a game is allowed to sell, as the app reads it off the wire.
///
/// ── WHAT THESE GUARD ────────────────────────────────────────────────
///
/// Every number here is the server's. The app does not know how many
/// hints are left this week - the allowance counts rows in
/// ce_game_boosts since Monday, and the same account on a second phone
/// has already spent it. So the one thing that can go wrong on this
/// side is reading the payload wrongly, and reading it wrongly means
/// either offering something the server will refuse or greying out
/// something that was paid for.
///
/// The struck options get the most attention because they are the only
/// field where a parse slip is worse than a blank screen: a stray
/// value defaulting to 0 would cross out option one, which might be
/// the answer somebody just paid 25 points to keep.
void main() {
  group('An allowance', () {
    test('reads the four numbers the server sends', () {
      final a = BoostAllowance.fromMap({
        'cost': 25,
        'per_week': 1,
        'used_this_week': 0,
        'left_this_week': 1,
      })!;

      expect(a.cost, 25);
      expect(a.perWeek, 1);
      expect(a.usedThisWeek, 0);
      expect(a.leftThisWeek, 1);
      expect(a.available, isTrue);
      expect(a.label, '1 left this week');
    });

    test('survives MySQL handing integers back as strings', () {
      // Not hypothetical. A column read straight out of MySQL through
      // PHP arrives as a JSON string, and `as num` on one throws.
      final a = BoostAllowance.fromMap({
        'cost': '25',
        'per_week': '1',
        'used_this_week': '1',
        'left_this_week': '0',
      })!;

      expect(a.cost, 25);
      expect(a.available, isFalse);
      expect(a.label, 'Used this week');
    });

    test('is unavailable when the week is spent', () {
      final a = BoostAllowance.fromMap({
        'cost': 25,
        'per_week': 1,
        'used_this_week': 1,
        'left_this_week': 0,
      })!;

      expect(a.available, isFalse);
    });

    test('is unavailable when the price is zero', () {
      // A free boost is a misconfigured one, and charging nothing for
      // something limited to once a week is not a feature anybody
      // asked for. Treated as off rather than as a giveaway.
      final a = BoostAllowance.fromMap({
        'cost': 0,
        'per_week': 1,
        'used_this_week': 0,
        'left_this_week': 1,
      })!;

      expect(a.available, isFalse);
    });

    test('is null, not empty, when the server sends nothing', () {
      // The difference carries meaning: null is "this server has no
      // boosts", which draws no button at all. An empty allowance
      // would draw a greyed one that never becomes available.
      expect(BoostAllowance.fromMap(null), isNull);
      expect(BoostAllowance.fromMap('nonsense'), isNull);
    });

    test('nothing is available on the none constant', () {
      expect(BoostAllowance.none.available, isFalse);
    });
  });

  group('A game that offers boosts', () {
    test('reads the hint, the time and the seconds already bought', () {
      final b = GameBoosts.fromMap({
        'hint': {
          'cost': 25,
          'per_week': 1,
          'used_this_week': 0,
          'left_this_week': 1,
        },
        'time': {
          'cost': 25,
          'per_week': 1,
          'used_this_week': 0,
          'left_this_week': 1,
        },
        'bonus_seconds': 20,
        'struck_options': null,
      });

      expect(b.hint?.cost, 25);
      expect(b.time?.cost, 25);
      expect(b.bonusSeconds, 20);
      expect(b.struckOptions, isEmpty);
      expect(b.canHint, isTrue);
      expect(b.canBuyTime, isTrue);
      expect(b.hintUsed, isFalse);
    });

    test('offers no time on a game that does not sell it', () {
      // Guess the Car has no clock, so its payload carries no 'time'.
      final b = GameBoosts.fromMap({
        'hint': {
          'cost': 25,
          'per_week': 1,
          'used_this_week': 0,
          'left_this_week': 1,
        },
        'struck_options': null,
      });

      expect(b.canHint, isTrue);
      expect(b.time, isNull);
      expect(b.canBuyTime, isFalse);
    });

    test('will not sell a second hint once one is on', () {
      final b = GameBoosts.fromMap({
        'hint': {
          'cost': 25,
          'per_week': 1,
          'used_this_week': 1,
          'left_this_week': 0,
        },
        'struck_options': [1, 3],
      });

      expect(b.hintUsed, isTrue);
      expect(b.canHint, isFalse);
      expect(b.struck(1), isTrue);
      expect(b.struck(3), isTrue);
      expect(b.struck(0), isFalse);
      expect(b.struck(2), isFalse);
    });

    test('will not sell a second hint even with allowance left over', () {
      // A weekly allowance of two and a pair already struck. The
      // second hint would strike a DIFFERENT pair, and the two read
      // together name the answer - which is why the server stores
      // the pair and hands the same one back. The button must not
      // invite that round trip.
      final b = GameBoosts.fromMap({
        'hint': {
          'cost': 25,
          'per_week': 2,
          'used_this_week': 1,
          'left_this_week': 1,
        },
        'struck_options': [0, 2],
      });

      expect(b.hint!.available, isTrue);
      expect(b.hintUsed, isTrue);
      expect(b.canHint, isFalse);
    });

    test('nothing at all against a server without the module', () {
      // The whole 'boosts' key is absent there. Everything must read
      // as off, because a button that cannot work is worse than none.
      final b = GameBoosts.fromMap(null);

      expect(b.hint, isNull);
      expect(b.time, isNull);
      expect(b.canHint, isFalse);
      expect(b.canBuyTime, isFalse);
      expect(b.bonusSeconds, 0);
      expect(b.struckOptions, isEmpty);
      expect(GameBoosts.none.canHint, isFalse);
    });
  });

  group('The struck pair', () {
    test('reads numbers typed as strings', () {
      final b = GameBoosts.fromMap({
        'struck_options': ['1', '2'],
      });

      expect(b.struckOptions, [1, 2]);
    });

    test('drops a value it cannot read rather than defaulting to 0', () {
      // THE POINT OF THIS WHOLE GROUP. Falling back to 0 would cross
      // out the first option, which may be the answer the player just
      // paid 25 points to keep in play. Losing the strike is a
      // cosmetic failure; adding a wrong one costs them the game.
      final b = GameBoosts.fromMap({
        'struck_options': ['junk', null, 2],
      });

      expect(b.struckOptions, [2]);
      expect(b.struck(0), isFalse);
    });

    test('dedupes, so a repeat does not read as two strikes', () {
      final b = GameBoosts.fromMap({
        'struck_options': [3, 3, 1],
      });

      expect(b.struckOptions, [3, 1]);
    });

    test('is empty when the value is not a list', () {
      expect(GameBoosts.fromMap({'struck_options': 2}).struckOptions, isEmpty);
      expect(
        GameBoosts.fromMap({'struck_options': '1,2'}).struckOptions,
        isEmpty,
      );
    });
  });

  group('A purchase', () {
    test('reads a success', () {
      final p = BoostPurchase.fromMap({
        'success': true,
        'charged': true,
        'points': 125,
      });

      expect(p.ok, isTrue);
      expect(p.charged, isTrue);
      expect(p.points, 125);
      expect(p.outOfPoints, isFalse);
    });

    test('reads a refusal and keeps the wording', () {
      final p = BoostPurchase.fromMap({
        'success': false,
        'code': 'not_enough_points',
        'message': "You don't have enough points for that.",
      });

      expect(p.ok, isFalse);
      expect(p.outOfPoints, isTrue);
      expect(p.usedThisWeek, isFalse);
      expect(p.message, "You don't have enough points for that.");
    });

    test('separates each refusal from the others', () {
      expect(
        BoostPurchase.fromMap({'code': 'weekly_limit'}).usedThisWeek,
        isTrue,
      );
      expect(
        BoostPurchase.fromMap({'code': 'not_installed'}).unavailable,
        isTrue,
      );
      expect(
        BoostPurchase.fromMap({'code': 'not_installed'}).outOfPoints,
        isFalse,
      );
    });

    test('a retry that charged nothing says so', () {
      // The server reports charged false for a row that already
      // existed - the same request arriving twice. Telling somebody
      // they were billed again would be a lie, and refreshing the
      // balance for it is a round trip for a number that has not
      // moved.
      final p = BoostPurchase.fromMap({
        'success': true,
        'charged': false,
        'struck_options': [1, 2],
      });

      expect(p.ok, isTrue);
      expect(p.charged, isFalse);
      expect(p.points, isNull);
    });

    test('a request that never landed carries no server wording', () {
      // Deliberately message-less: a dropped connection is the
      // caller's to word, and inventing "you have no points" for it
      // would be wrong about the one thing that matters.
      expect(BoostPurchase.offline.ok, isFalse);
      expect(BoostPurchase.offline.message, isNull);
      expect(BoostPurchase.fromMap(null).message, isNull);
    });
  });

  group('Guess the Car', () {
    test('carries the boosts off the game payload', () {
      final game = GuessGame.fromMap({
        'id': 12,
        'date': '2026-12-04',
        'options': ['A', 'B', 'C', 'D'],
        'is_open': true,
        'is_closed': false,
        'boosts': {
          'hint': {
            'cost': 25,
            'per_week': 1,
            'used_this_week': 0,
            'left_this_week': 1,
          },
          'struck_options': [1, 3],
        },
      });

      expect(game.boosts.canHint, isFalse, reason: 'one is already on');
      expect(game.boosts.struck(3), isTrue);
    });

    test('offers nothing against a server without the module', () {
      final game = GuessGame.fromMap({
        'id': 12,
        'date': '2026-12-04',
        'options': ['A', 'B', 'C', 'D'],
        'is_open': true,
        'is_closed': false,
      });

      expect(game.boosts.canHint, isFalse);
      expect(game.boosts.struckOptions, isEmpty);
    });
  });

  group('A streak repair', () {
    test('reads the day on offer and what it costs', () {
      final streak = GuessStreak.fromMap({
        'current': 0,
        'best': 6,
        'repair': {
          'date': '2026-12-03',
          'allowance': {
            'cost': 50,
            'per_week': 1,
            'used_this_week': 0,
            'left_this_week': 1,
          },
        },
      });

      expect(streak.repairDate, '2026-12-03');
      expect(streak.repair?.cost, 50);
      expect(streak.canRepair, isTrue);
    });

    test('is not offered when there is no day to buy back', () {
      // The ordinary case, and the one the button must get right: an
      // unbroken streak has nothing to repair, and so does one broken
      // too long ago for the server to sell.
      final streak = GuessStreak.fromMap({
        'current': 4,
        'best': 6,
        'repair': {
          'date': null,
          'allowance': {
            'cost': 50,
            'per_week': 1,
            'used_this_week': 0,
            'left_this_week': 1,
          },
        },
      });

      expect(streak.repairDate, isNull);
      expect(streak.canRepair, isFalse);
    });

    test('is not offered when the week is already spent', () {
      // Both halves have to hold. The server refuses on either, and an
      // offer that gets refused is worse than no offer.
      final streak = GuessStreak.fromMap({
        'current': 0,
        'best': 6,
        'repair': {
          'date': '2026-12-03',
          'allowance': {
            'cost': 50,
            'per_week': 1,
            'used_this_week': 1,
            'left_this_week': 0,
          },
        },
      });

      expect(streak.repairDate, '2026-12-03');
      expect(streak.canRepair, isFalse);
    });

    test('is not offered against a server without the module', () {
      final streak = GuessStreak.fromMap({'current': 0, 'best': 6});

      expect(streak.repair, isNull);
      expect(streak.canRepair, isFalse);
      expect(GuessStreak.none.canRepair, isFalse);
    });
  });

  group('Trivia', () {
    test('carries the boosts and the seconds already bought', () {
      final game = TriviaGame.fromMap({
        'id': 7,
        'date': '2026-12-04',
        'seconds': 10,
        'is_open': true,
        'is_closed': false,
        'revealed': true,
        'answered': false,
        'remaining_ms': 24000,
        'boosts': {
          'hint': {
            'cost': 25,
            'per_week': 1,
            'used_this_week': 0,
            'left_this_week': 1,
          },
          'time': {
            'cost': 25,
            'per_week': 1,
            'used_this_week': 1,
            'left_this_week': 0,
          },
          'bonus_seconds': 20,
        },
      });

      expect(game.boosts.canHint, isTrue);
      expect(game.boosts.canBuyTime, isFalse);
      expect(game.boosts.bonusSeconds, 20);
    });

    test('bought seconds are what makes remaining_ms exceed the base', () {
      // The screen caps the countdown at the question's allowance so
      // an old server cannot hand it a longer clock than the answer
      // check will honour. That cap has to include the bought
      // seconds, or the twenty just paid for are thrown away locally
      // while the server still honours them.
      final game = TriviaGame.fromMap({
        'id': 7,
        'seconds': 10,
        'revealed': true,
        'answered': false,
        'remaining_ms': 24000,
        'boosts': {'bonus_seconds': 20},
      });

      final allowed = (game.seconds + game.boosts.bonusSeconds) * 1000;

      expect(game.remainingMs, 24000);
      expect(allowed, 30000);
      expect(game.remainingMs! <= allowed, isTrue);

      // Without the bonus in the sum the clock would be cut to ten.
      expect(game.seconds * 1000, lessThan(game.remainingMs!));
    });

    test('offers nothing against a server without the module', () {
      final game = TriviaGame.fromMap({
        'id': 7,
        'seconds': 10,
        'revealed': true,
        'answered': false,
      });

      expect(game.boosts.canHint, isFalse);
      expect(game.boosts.canBuyTime, isFalse);
      expect(game.boosts.bonusSeconds, 0);
    });
  });

  group('Whether there is time to buy more time', () {
    // ── THE BUG THIS GROUP IS THE FIX FOR ──────────────────────────
    //
    // The +20s button was offered right up to the buzzer. Tapping it
    // with a second left spent that second on a round trip, which the
    // server then refused for arriving after the deadline - so the
    // question was lost AND no time was bought. Reported as "I tried
    // to get 20s but I ran out of time before it finished".

    test('offered with most of a ten second question left', () {
      expect(
        BoostTiming.canLand(const Duration(seconds: 8), BoostTiming.assumed),
        isTrue,
      );
    });

    test('withdrawn once the clock is inside a round trip', () {
      // 1.2s assumed trip plus 0.4s margin: a second left is not
      // enough for the request to land.
      expect(
        BoostTiming.canLand(const Duration(seconds: 1), BoostTiming.assumed),
        isFalse,
      );
    });

    test('withdrawn sooner on a slow connection than a fast one', () {
      const left = Duration(seconds: 2);

      expect(
        BoostTiming.canLand(left, const Duration(milliseconds: 500)),
        isTrue,
      );
      expect(
        BoostTiming.canLand(left, const Duration(milliseconds: 1800)),
        isFalse,
      );
    });

    test('never offered at zero', () {
      expect(BoostTiming.canLand(Duration.zero, BoostTiming.floor), isFalse);
    });

    test('a measured trip replaces the assumption', () {
      expect(
        BoostTiming.settle(const Duration(milliseconds: 900)),
        const Duration(milliseconds: 900),
      );
    });

    test('an implausibly quick reply does not set the estimate', () {
      // A 20ms answer is usually a refusal that never reached the
      // database. Believed, it would offer the button right up to the
      // buzzer again - on the strength of a failure.
      expect(
        BoostTiming.settle(const Duration(milliseconds: 20)),
        BoostTiming.floor,
      );
    });

    test('one stalled request does not withdraw it for the session', () {
      expect(
        BoostTiming.settle(const Duration(seconds: 30)),
        BoostTiming.ceiling,
      );
    });

    test('the starting assumption is pessimistic, not optimistic', () {
      // Guessing fast on the first purchase of a session offers a
      // button that cannot land, which is the whole failure. Guessing
      // slow only withdraws it slightly early, and the next question
      // has a real measurement to work from.
      expect(BoostTiming.assumed, greaterThan(BoostTiming.floor));
    });
  });
}
