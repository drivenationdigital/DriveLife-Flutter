import 'package:drivelife/api/search_api.dart';
import 'package:flutter_test/flutter_test.dart';

/// That the search client reads what the server actually sends.
///
/// The server is PHP talking to MySQL, and wpdb returns every aggregate
/// as a string - so an id arrives as "11" about as often as 11, and a
/// client that assumes one shape breaks on the other. These tests feed
/// it both.
void main() {
  group('a hit', () {
    test('reads a well-formed row', () {
      final hit = SearchHit.fromMap({
        'id': 11,
        'title': 'Nissan GT-R',
        'subtitle': '@kesh',
        'image': 'https://example.com/a.jpg',
      });

      expect(hit.id, 11);
      expect(hit.title, 'Nissan GT-R');
      expect(hit.subtitle, '@kesh');
      expect(hit.image, 'https://example.com/a.jpg');
    });

    test('takes an id that arrived as a string', () {
      // wpdb hands back strings and json_encode passes them through as
      // strings. A plain num cast throws on that, which would take the
      // whole results list down over one row - so both shapes parse.
      expect(SearchHit.fromMap({'id': '11'}).id, 11);
      expect(SearchHit.fromMap({'id': ' 11 '}).id, 11);
      expect(SearchHit.fromMap({'id': 11.0}).id, 11);
      expect(SearchHit.fromMap({'id': 'not a number'}).id, 0);
      expect(SearchHit.fromMap({'id': null}).id, 0);
    });

    test('a missing image is null, not an empty string', () {
      // Image.network('') throws. Null is what the thumbnail checks.
      expect(SearchHit.fromMap({'id': 1, 'image': null}).image, isNull);
      expect(SearchHit.fromMap({'id': 1, 'image': ''}).image, isNull);
      expect(SearchHit.fromMap({'id': 1, 'image': '   '}).image, isNull);
      expect(SearchHit.fromMap({'id': 1}).image, isNull);
    });

    test('a photo carries the gallery it is in', () {
      // Two ids, because a photo is addressed by its gallery and
      // itself. One number is not enough to open it.
      final hit = SearchHit.fromMap({
        'id': 904,
        'parent_id': 31,
        'title': 'Porsche 911 GT3',
      });

      expect(hit.id, 904);
      expect(hit.parentId, 31);
    });

    test('a parent id that arrived as a string', () {
      expect(SearchHit.fromMap({'id': 1, 'parent_id': '31'}).parentId, 31);
    });

    test('no parent id is null, not zero', () {
      // Zero would open gallery zero. Null makes the tap do nothing,
      // which is the honest outcome.
      expect(SearchHit.fromMap({'id': 1}).parentId, isNull);
      expect(SearchHit.fromMap({'id': 1, 'parent_id': null}).parentId, isNull);
    });

    test('survives a row with nothing in it', () {
      final hit = SearchHit.fromMap({});

      expect(hit.id, 0);
      expect(hit.title, '');
      expect(hit.subtitle, '');
      expect(hit.image, isNull);
    });
  });

  group('a group', () {
    test('reads its kind, label and items', () {
      final group = SearchGroup.fromMap({
        'kind': 'vehicles',
        'label': 'Vehicles',
        'items': [
          {'id': 1, 'title': 'One'},
          {'id': 2, 'title': 'Two'},
        ],
      });

      expect(group.kind, 'vehicles');
      expect(group.label, 'Vehicles');
      expect(group.items.length, 2);
      expect(group.items[1].title, 'Two');
    });

    test('drops anything in items that is not a row', () {
      final group = SearchGroup.fromMap({
        'kind': 'roads',
        'items': [
          {'id': 1, 'title': 'Snake Pass'},
          'not a row',
          null,
          42,
        ],
      });

      expect(group.items.length, 1);
      expect(group.items.first.title, 'Snake Pass');
    });

    test('a group with no items at all', () {
      expect(SearchGroup.fromMap({'kind': 'users'}).items, isEmpty);
    });
  });

  group('the intent', () {
    test('reads what the server understood', () {
      final intent = SearchIntent.fromMap({
        'kinds': ['events', 'venues'],
        'terms': 'supercar',
        'timeframe': 'this_weekend',
        'source': 'ai',
      });

      expect(intent.kinds, ['events', 'venues']);
      expect(intent.terms, 'supercar');
      expect(intent.timeframe, 'this_weekend');
      expect(intent.source, 'ai');
    });

    test('knows an interpreted question from a literal one', () {
      // The results header is shown only when the question was really
      // read. Claiming it was interpreted when the AI was down would
      // be a lie told in the UI.
      // 'words' is the common case: the server recognised "events"
      // or "golf" and narrowed the search without asking the model.
      // Counting it as unrouted would print "we looked everywhere"
      // under a search that looked in exactly one place.
      for (final routed in ['ai', 'cache', 'rules', 'words']) {
        expect(
          SearchIntent.fromMap({'source': routed}).wasRouted,
          isTrue,
          reason: '$routed should count as routed',
        );
      }

      for (final literal in ['fallback', 'throttled', '']) {
        expect(
          SearchIntent.fromMap({'source': literal}).wasRouted,
          isFalse,
          reason: '$literal should not count as routed',
        );
      }
    });
  });

  group('the new explain fields', () {
    test('keywords and joiner are read', () {
      final intent = SearchIntent.fromMap({
        'keywords': ['gt3', 'porsche'],
        'joiner': 'OR',
      });

      expect(intent.keywords, ['gt3', 'porsche']);
      expect(intent.joiner, 'OR');
    });

    test('a missing joiner defaults to AND', () {
      // AND is what the server does unless it says otherwise. Guessing
      // OR would tell somebody their words were optional when they
      // were all required.
      expect(SearchIntent.fromMap({}).joiner, 'AND');
    });

    test('blank and non-string keywords are dropped', () {
      final intent = SearchIntent.fromMap({
        'keywords': ['gt3', '', '   ', null, 42],
      });

      // 42 survives as "42", which is right: a number is a searchable
      // term. Only the empty ones go.
      expect(intent.keywords, ['gt3', '42']);
    });

    test('dates are parsed, and absent dates stay null', () {
      final dated = SearchIntent.fromMap({
        'from': '2026-12-05',
        'to': '2026-12-06',
      });

      expect(dated.hasDates, isTrue);
      expect(dated.from, DateTime(2026, 12, 5));
      expect(dated.to, DateTime(2026, 12, 6));

      final undated = SearchIntent.fromMap({'from': null, 'to': null});

      expect(undated.hasDates, isFalse);
      expect(undated.from, isNull);
    });

    test('an unparseable date is null, not a crash', () {
      final intent = SearchIntent.fromMap({'from': 'soon', 'to': 'later'});

      expect(intent.hasDates, isFalse);
    });

    test('one date without the other is not a range', () {
      // hasDates gates the date line on the results screen, and half a
      // range would format as a null dereference.
      final intent = SearchIntent.fromMap({'from': '2026-12-05'});

      expect(intent.hasDates, isFalse);
    });

    test('a group reports whether it was widened', () {
      expect(
        SearchGroup.fromMap({'kind': 'events', 'relaxed': true}).relaxed,
        isTrue,
      );

      // Absent means not widened. Defaulting the other way would put a
      // caveat on every group the server never flagged.
      expect(SearchGroup.fromMap({'kind': 'events'}).relaxed, isFalse);
      expect(
        SearchGroup.fromMap({'kind': 'events', 'relaxed': 'yes'}).relaxed,
        isFalse,
      );
    });
  });

  group('where it looked', () {
    // ── WHAT THIS REPLACED ──────────────────────────────────────────
    //
    // A "Near me" chip above the search box that set a field nothing
    // read. The question reached the server identical whether it was
    // on or off, so the chip promised a scope the search never
    // applied. Where to look is part of the question now, which means
    // the app has to be able to SAY where that was.
    test('reads the place and the radius', () {
      final intent = SearchIntent.fromMap({
        'place': 'York',
        'radius': 25,
      });

      expect(intent.place, 'York');
      expect(intent.radius, 25);
      expect(intent.isLocated, isTrue);
      expect(intent.where, 'within 25 miles of York');
    });

    test('a radius that arrived as a string', () {
      // wpdb returns numbers as strings and json_encode passes them
      // through as strings. A plain double cast throws on that, and
      // it would take the whole intent down - so the results screen
      // would lose its explanation over a formatting detail.
      expect(SearchIntent.fromMap({'radius': '25'}).radius, 25);
      expect(SearchIntent.fromMap({'radius': '25.0'}).radius, 25);
      expect(SearchIntent.fromMap({'radius': 'soon'}).radius, 0);
      expect(SearchIntent.fromMap({'radius': null}).radius, 0);
    });

    test('an unlocated search is not located', () {
      final intent = SearchIntent.fromMap({});

      expect(intent.place, '');
      expect(intent.radius, 0);
      expect(intent.isLocated, isFalse);
      expect(intent.where, '');
    });

    test('half of a location is not a location', () {
      // A place with no radius cannot filter, and a radius with no
      // place has nothing to measure from. Either half alone would
      // print "within 0 miles of York" or "within 25 miles of ".
      expect(
        SearchIntent.fromMap({'place': 'York', 'radius': 0}).isLocated,
        isFalse,
      );
      expect(
        SearchIntent.fromMap({'place': '', 'radius': 25}).isLocated,
        isFalse,
      );
    });

    test('a place that is only whitespace is no place', () {
      expect(
        SearchIntent.fromMap({'place': '   ', 'radius': 25}).isLocated,
        isFalse,
      );
    });
  });

  group('the group outside the radius', () {
    test('knows it is the overflow', () {
      final group = SearchGroup.fromMap({
        'kind': 'events',
        'label': 'A bit further than 25 miles',
        'further': true,
        'items': [
          {'id': 1, 'title': 'Harrogate meet', 'subtitle': '31 mi away'},
        ],
      });

      expect(group.further, isTrue);
      expect(group.kind, 'events');
      expect(group.items.first.subtitle, '31 mi away');
    });

    test('absent means not the overflow', () {
      // Defaulting the other way would caveat every group the server
      // never flagged.
      expect(SearchGroup.fromMap({'kind': 'events'}).further, isFalse);
      expect(
        SearchGroup.fromMap({'kind': 'events', 'further': 'yes'}).further,
        isFalse,
      );
    });

    test('and carries no kind blurb', () {
      // Its label is about distance. "Meets, shows and track days"
      // under that heading reads as a second, unrelated group.
      final group = SearchGroup.fromMap({
        'kind': 'events',
        'further': true,
      });

      expect(group.blurb, '');
      expect(SearchGroup.fromMap({'kind': 'events'}).blurb, isNotEmpty);
    });
  });

  group('an outcome', () {
    SearchOutcome built(List<SearchGroup> groups) => SearchOutcome.ok(
      query: 'anything',
      groups: groups,
      intent: null,
    );

    test('counts everything found across the groups', () {
      final outcome = built([
        SearchGroup(
          kind: 'vehicles',
          label: 'Vehicles',
          items: [
            SearchHit.fromMap({'id': 1}),
            SearchHit.fromMap({'id': 2}),
          ],
        ),
        SearchGroup(
          kind: 'roads',
          label: 'Roads',
          items: [SearchHit.fromMap({'id': 3})],
        ),
      ]);

      expect(outcome.total, 3);
      expect(outcome.empty, isFalse);
      expect(outcome.ok, isTrue);
    });

    test('found nothing is not the same as failed', () {
      final nothing = built([]);

      expect(nothing.ok, isTrue);
      expect(nothing.empty, isTrue);
      expect(nothing.total, 0);

      // A failure is NOT empty: the screen shows a retry for one and
      // "try fewer words" for the other, and conflating them offers a
      // retry that cannot help.
      const failed = SearchOutcome.failed(SearchFailure.offline);

      expect(failed.ok, isFalse);
      expect(failed.empty, isFalse);
      expect(failed.failure, SearchFailure.offline);
    });
  });

  group('asking', () {
    test('an empty question is not sent anywhere', () async {
      // No network call, so this resolves without one. If it ever did
      // reach http.post this test would fail in CI rather than hang.
      final outcome = await SearchAPI.ask('   ');

      expect(outcome.ok, isTrue);
      expect(outcome.groups, isEmpty);
      expect(outcome.query, '');
    });
  });
}
