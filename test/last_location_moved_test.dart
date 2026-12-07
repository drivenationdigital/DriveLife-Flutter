import 'package:drivelife/models/user_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// When a screen ranked by distance has to start over.
///
/// ── WHAT THIS GUARDS ────────────────────────────────────────────────
///
/// A new member's first homepage was national rather than local. The
/// profile of an account that has never reported in comes back with no
/// last_location, so the Your Week panel had nothing to sort its events
/// by and showed whatever the country had next. The real position lands
/// a second or two later, once the permission has been asked for and a
/// fix taken - and nothing noticed, so the unsorted list stayed until a
/// pull to refresh.
///
/// [LastLocation.moved] is what notices. It has to say yes to the
/// moment the position first arrives, and no to a rebuild that moved
/// nobody - a panel that reloads on every rebuild is its own bug.
void main() {
  LastLocation at(
    double lat,
    double lng, {
    String country = 'GB',
    String updatedAt = '2026-12-07T10:00:00Z',
  }) => LastLocation(
    latitude: lat,
    longitude: lng,
    updatedAt: updatedAt,
    country: country,
  );

  test('a position arriving where there was none has moved', () {
    // The case the bug was. Before this instant there is nothing to
    // rank by, so whatever is on screen was not ranked.
    expect(LastLocation.moved(null, at(53.80, -1.54)), isTrue);
  });

  test('a position going away has moved', () {
    expect(LastLocation.moved(at(53.80, -1.54), null), isTrue);
  });

  test('never having had one is not a move', () {
    // Otherwise a panel reloads on every rebuild until the permission
    // is answered, which on a decline is forever.
    expect(LastLocation.moved(null, null), isFalse);
  });

  test('the same spot reported again has not moved', () {
    // updatedAt differs, which is exactly why this is not an equality
    // check: the app rewrites it every time it reports in.
    expect(
      LastLocation.moved(
        at(53.80, -1.54, updatedAt: '2026-12-07T10:00:00Z'),
        at(53.80, -1.54, updatedAt: '2026-12-07T10:05:00Z'),
      ),
      isFalse,
    );
  });

  test('a walk down the road has not moved', () {
    // Half a mile. The nearest few events are the same few, and
    // refetching them would be a page that flickers while somebody
    // reads it.
    expect(LastLocation.moved(at(53.800, -1.540), at(53.807, -1.545)), isFalse);
  });

  test('a different town has moved', () {
    // Leeds to Manchester. Different nearest events, so the panel has
    // to ask again.
    expect(LastLocation.moved(at(53.80, -1.54), at(53.48, -2.24)), isTrue);
  });

  test('a different country has moved, however close', () {
    // The country picks which site is queried at all, so it counts
    // even when the coordinates barely differ - somebody a mile over
    // a border is reading the wrong country's events otherwise.
    expect(
      LastLocation.moved(
        at(54.05, -6.99, country: 'GB'),
        at(54.04, -6.99, country: 'IE'),
      ),
      isTrue,
    );
  });
}
