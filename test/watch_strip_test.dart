import 'package:drivelife/models/creator.dart';
import 'package:drivelife/models/long_video.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/widgets/home/watch_strip.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The creators-and-videos section on the home page.
///
/// ── WHAT THESE GUARD ────────────────────────────────────────────────
///
/// This section is on the page conditionally: a fresh installation has
/// no creators, and somebody who follows nobody may still have the
/// editorial picks or may not. So the interesting cases are the empty
/// ones, and they are the ones nobody looks at while building it.
///
/// A section that hides its contents but keeps its heading reads as
/// something that failed to load, and the 28 points of space before it
/// belong to the panel outside - which is why it reports back whether
/// it drew anything at all.
void main() {
  Creator creator(int id, String name) => Creator(id: id, name: name);

  LongVideo video(String id, String title) =>
      LongVideo(postId: id, title: title, authorName: 'Someone');

  Future<List<bool>> pump(
    WidgetTester tester, {
    List<Creator> creators = const [],
    List<LongVideo> videos = const [],
    int refreshToken = 0,
    VoidCallback? onSeeAll,
  }) async {
    final ready = <bool>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: WatchStrip(
              theme: ThemeProvider(),
              refreshToken: refreshToken,
              onSeeAll: onSeeAll,
              onReady: ready.add,
              fetchCreators: () async => creators,
              fetchVideos: () async => videos,
            ),
          ),
        ),
      ),
    );

    await tester.pump();
    await tester.pump();

    return ready;
  }

  testWidgets('draws nothing at all when there is nothing', (tester) async {
    // Not a heading over an empty row. An installation with no
    // creators is a real state, and announcing a section that has
    // nothing in it is worse than not having the section.
    final ready = await pump(tester);

    // DlHeading uppercases, which is the house style for a section
    // heading - Flutter has no textTransform.
    expect(find.text('FAVOURITE CREATORS'), findsNothing);
    expect(find.text('Latest videos'), findsNothing);
    expect(ready, [false]);
  });

  testWidgets('tells the panel it has nothing, so the gap goes too', (
    tester,
  ) async {
    // The space above this section lives in YourWeekPanel. Without
    // this report it would leave 28 points of nothing between the
    // events and whatever comes next.
    final ready = await pump(tester);

    expect(ready, isNotEmpty);
    expect(ready.last, isFalse);
  });

  testWidgets('shows the circles when there are creators', (tester) async {
    final ready = await pump(
      tester,
      creators: [creator(1, 'Mat Watson Cars'), creator(2, 'Seen Through')],
    );

    expect(find.text('FAVOURITE CREATORS'), findsOneWidget);
    expect(find.text('Mat Watson Cars'), findsOneWidget);
    expect(ready.last, isTrue);
  });

  testWidgets('falls back to initials when a creator has no picture', (
    tester,
  ) async {
    // Two letters, not one and not three: a channel called "Mat Watson
    // Cars" reads as MW. Nobody uploads a picture for every creator,
    // so this is the common case rather than the broken one.
    await pump(tester, creators: [creator(1, 'Mat Watson Cars')]);

    expect(find.text('MW'), findsOneWidget);
  });

  testWidgets('shows the videos, with who they are by', (tester) async {
    await pump(
      tester,
      videos: [video('10', 'Driving the new GR Yaris')],
    );

    expect(find.text('Latest videos'), findsOneWidget);
    expect(find.text('Driving the new GR Yaris'), findsOneWidget);
    expect(find.text('Someone'), findsOneWidget);
  });

  testWidgets('shows videos even with no creators to show', (tester) async {
    // The two halves are independent. Somebody who follows nobody can
    // still have the editorial picks' videos, and hiding those because
    // the circles are empty would hide the content for the row that
    // exists to lead to it.
    await pump(tester, videos: [video('10', 'A video')]);

    expect(find.text('A video'), findsOneWidget);
    expect(find.text('FAVOURITE CREATORS'), findsOneWidget);
  });

  testWidgets('the heading is only a link when there is somewhere to go', (
    tester,
  ) async {
    await pump(tester, creators: [creator(1, 'Someone')]);

    expect(find.text('Watch all'), findsNothing);

    await pump(
      tester,
      creators: [creator(1, 'Someone')],
      onSeeAll: () {},
    );

    expect(find.text('Watch all'), findsOneWidget);
  });

  testWidgets('reloads when the panel around it refreshes', (tester) async {
    // Pull-to-refresh on the home page has to reach in here, or the
    // videos stay as they were at launch until the app is restarted.
    var calls = 0;

    Widget build(int token) => MaterialApp(
      home: Scaffold(
        body: WatchStrip(
          theme: ThemeProvider(),
          refreshToken: token,
          fetchCreators: () async {
            calls++;
            return [creator(1, 'Someone')];
          },
          fetchVideos: () async => const [],
        ),
      ),
    );

    await tester.pumpWidget(build(0));
    await tester.pump();
    expect(calls, 1);

    // Same token: a rebuild for any other reason must not refetch.
    await tester.pumpWidget(build(0));
    await tester.pump();
    expect(calls, 1);

    await tester.pumpWidget(build(1));
    await tester.pump();
    expect(calls, 2);
  });
}
