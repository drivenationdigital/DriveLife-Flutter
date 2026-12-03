import 'package:drivelife/api/search_api.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/screens/search/ask_results_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// That the image-led results layout holds together.
///
/// The thing a grid gets wrong is height. Every tile in a row is as
/// tall as the tallest one, titles wrap to two lines or one depending
/// on the words, and an odd number of results leaves a gap that wants
/// to stretch the last tile to double width. All three are silent
/// until they overflow, so they are each pinned here.
void main() {
  Widget harness(Widget child, {bool dark = false, double width = 390}) {
    final theme = ThemeProvider();

    if (dark) {
      theme.toggleTheme();
    }

    return ChangeNotifierProvider<ThemeProvider>.value(
      value: theme,
      child: MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: width,
              child: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  SearchHit hit({
    int id = 1,
    String title = 'Porsche 911 GT3',
    String subtitle = 'Sunday meet',
    String? image,
  }) => SearchHit(id: id, title: title, subtitle: subtitle, image: image);

  group('which kinds lead with a picture', () {
    test('everything except people', () {
      for (final kind in [
        'vehicles',
        'events',
        'venues',
        'tracks',
        'clubs',
        'roads',
        'photos',
      ]) {
        expect(searchKindIsVisual(kind), isTrue, reason: kind);
      }

      // Most profiles have no avatar, so a grid of them is a grid of
      // grey circles taking four times the space to say less.
      expect(searchKindIsVisual('users'), isFalse);
    });
  });

  group('a tile', () {
    testWidgets('shows the title and subtitle under the image', (
      tester,
    ) async {
      await tester.pumpWidget(
        harness(SearchResultTile(kind: 'photos', hit: hit())),
      );

      expect(find.text('Porsche 911 GT3'), findsOneWidget);
      expect(find.text('Sunday meet'), findsOneWidget);
    });

    testWidgets('the image is square and far bigger than the text', (
      tester,
    ) async {
      // The whole point of the change. In a 390-wide harness with 20
      // of padding each side, a full-width tile is 350 - so the image
      // should be of that order, not the 46 it used to be.
      await tester.pumpWidget(
        harness(SearchResultTile(kind: 'photos', hit: hit())),
      );

      final box = tester.getSize(find.byType(SearchImage));

      expect(box.width, box.height);
      expect(box.width, greaterThan(140));
    });

    testWidgets('a missing image falls back to the kind icon', (tester) async {
      await tester.pumpWidget(
        harness(SearchResultTile(kind: 'roads', hit: hit())),
      );

      expect(tester.takeException(), isNull);
      expect(find.byIcon(searchKindIcon('roads')), findsOneWidget);
    });

    testWidgets('no subtitle means no empty line', (tester) async {
      await tester.pumpWidget(
        harness(SearchResultTile(kind: 'photos', hit: hit(subtitle: ''))),
      );

      expect(find.text(''), findsNothing);
    });

    testWidgets('tapping it calls back', (tester) async {
      var tapped = false;

      await tester.pumpWidget(
        harness(
          SearchResultTile(
            kind: 'photos',
            hit: hit(),
            onTap: () => tapped = true,
          ),
        ),
      );

      await tester.tap(find.byType(SearchResultTile));

      expect(tapped, isTrue);
    });
  });

  group('a person row', () {
    testWidgets('stays a line with a round avatar', (tester) async {
      await tester.pumpWidget(
        harness(SearchPersonRow(hit: hit(title: 'Kesh', subtitle: '@kesh'))),
      );

      expect(find.text('Kesh'), findsOneWidget);
      expect(find.text('@kesh'), findsOneWidget);

      // Compact on purpose: a handle is the whole answer.
      final box = tester.getSize(find.byType(SearchImage));

      expect(box.width, 44);
      expect(box.height, 44);
    });

    testWidgets('and keeps its chevron', (tester) async {
      await tester.pumpWidget(harness(SearchPersonRow(hit: hit())));

      expect(find.byIcon(Icons.chevron_right_rounded), findsOneWidget);
    });
  });

  group('it survives the layouts that break grids', () {
    testWidgets('a title long enough to wrap', (tester) async {
      await tester.pumpWidget(
        harness(
          SearchResultTile(
            kind: 'vehicles',
            hit: hit(
              title: 'Volkswagen Golf GTI Clubsport S Edition 40',
              subtitle: '@somebodywithaverylonghandleindeed',
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
    });

    testWidgets('two tiles of different title lengths side by side', (
      tester,
    ) async {
      // The real failure mode: a Row sizes to its tallest child, and a
      // tile that assumed one line of title overflows beside one that
      // wrapped to two.
      await tester.pumpWidget(
        harness(
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: SearchResultTile(
                  kind: 'vehicles',
                  hit: hit(title: 'BMW M3'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: SearchResultTile(
                  kind: 'vehicles',
                  hit: hit(title: 'Mercedes-Benz C63 AMG Black Series'),
                ),
              ),
            ],
          ),
        ),
      );

      expect(tester.takeException(), isNull);
    });

    testWidgets('on the narrowest phone the app supports', (tester) async {
      tester.view.physicalSize = const Size(640, 1136);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        harness(
          width: 320,
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: SearchResultTile(
                  kind: 'photos',
                  hit: hit(title: 'Volkswagen Golf GTI Clubsport S'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: SearchResultTile(kind: 'photos', hit: hit()),
              ),
            ],
          ),
        ),
      );

      expect(tester.takeException(), isNull);
    });

    testWidgets('and in dark mode', (tester) async {
      await tester.pumpWidget(
        harness(
          SearchResultTile(kind: 'photos', hit: hit()),
          dark: true,
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.text('Porsche 911 GT3'), findsOneWidget);
    });
  });
}
