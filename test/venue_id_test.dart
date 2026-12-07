import 'package:drivelife/models/venue_model.dart';
import 'package:flutter_test/flutter_test.dart';

/// Which key a venue's id arrives under.
///
/// ── WHAT THIS GUARDS ────────────────────────────────────────────────
///
/// A venue row reaches the Places page from two endpoints that disagree
/// on one letter. `get-trending-venues` fills the Discover tab and
/// writes `ID`; `discover-search`, which the search field on the same
/// page calls, writes `id`. The model read `ID` only, so a venue found
/// by searching for its own name carried an empty id, and its row
/// pushed the detail screen with nothing to fetch.
///
/// The server now sends both, but the model is what makes the installed
/// app work against the server that is live today, which is why the
/// test is here rather than only in the PHP harness.
void main() {
  Map<String, dynamic> row(Map<String, dynamic> extra) => {
    'title': 'Beacon Park',
    'cover_image': 'https://example.test/cover.jpg',
    'logo': 'https://example.test/logo.jpg',
    'venue_location': '14 Swan Rd, Lichfield',
    'distance': 78.08,
    'site': 'GB',
    ...extra,
  };

  test('reads the id get-trending-venues sends', () {
    expect(Venue.fromJson(row({'ID': '149608'})).id, '149608');
  });

  test('reads the id discover-search sends', () {
    // The one that was failing. Live sends it as a string here.
    expect(Venue.fromJson(row({'id': '149608'})).id, '149608');
  });

  test('reads an id that arrived as a number', () {
    // /search casts to int before encoding, so the same row can come
    // through as JSON number rather than string.
    expect(Venue.fromJson(row({'id': 149608})).id, '149608');
  });

  test('prefers ID when a row carries both', () {
    // discover-search now sends both, from the same column. If they
    // ever disagree, the older spelling is the one every other caller
    // has been using.
    expect(Venue.fromJson(row({'ID': '1', 'id': '2'})).id, '1');
  });

  test('a row with no id at all is empty, not a crash', () {
    expect(Venue.fromJson(row({})).id, '');
  });

  test('a zero id reads as no id', () {
    // Nought is not a post. Carrying it through would navigate to a
    // detail screen that asks the server for a post that cannot exist,
    // which looks to somebody using the app like a venue that broke
    // rather than a row that should never have been tappable.
    expect(Venue.fromJson(row({'ID': 0})).id, '');
    expect(Venue.fromJson(row({'id': '0'})).id, '');
  });
}
