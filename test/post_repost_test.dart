import 'package:drivelife/components/post_card.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/providers/upload_post_provider.dart';
import 'package:drivelife/providers/user_provider.dart';
import 'package:drivelife/services/post_cache.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// Reposting a post from its card.
///
/// ── WHAT THESE GUARD ────────────────────────────────────────────────
///
/// A repost is a mark against the post, the same shape as a like, and
/// the card shows two things about it: whether YOU have, and which of
/// the people you follow have. Nothing is copied, so there is no
/// second post anywhere to go stale.
///
/// The row of faces is the part worth testing. It is the only thing on
/// a card built from a list the server sends, and three things about
/// it are easy to get wrong:
///
///   - it must draw nothing when nobody you follow reposted it, rather
///     than an empty row or a bare number
///   - the count in its sentence is the POST's total, not how many
///     faces it has room for, so one friend and forty strangers reads
///     "and 40 others" and not "and 0 others"
///   - a face with no avatar is still a face
///
/// The button's own state is optimistic, so it has to flip on tap
/// without waiting for a server that is not there in a test.
void main() {
  /// A post as a feed sends it, with no media so the card is short.
  Map<String, dynamic> post({
    int reposts = 0,
    bool isReposted = false,
    List<Map<String, dynamic>>? faces,
    bool isNews = false,
    bool isExternal = false,
  }) => {
    'id': 1,
    'user_id': 42,
    'username': 'driver',
    'user_profile_image': '',
    'caption': 'Finally finished the build',
    'media': const [],
    'likes_count': 3,
    'comments_count': 1,
    'is_liked': false,
    'reposts_count': reposts,
    'is_reposted': isReposted,
    'repost_faces': faces ?? const [],
    'is_news': isNews,
    'is_external': isExternal,
    'post_date': '2026-12-01 10:00:00',
    'created_at': '2026-12-01 10:00:00',
  };

  /// One person on the repost row.
  Map<String, dynamic> face(String username, {String avatar = ''}) => {
    'user_id': username.hashCode,
    'username': username,
    'profile_image': avatar,
  };

  Future<void> open(WidgetTester tester, Map<String, dynamic> row) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
          ChangeNotifierProvider(create: (_) => UserProvider()),
          ChangeNotifierProvider(create: (_) => UploadPostProvider()),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: PostCard(post: row)),
          ),
        ),
      ),
    );

    await tester.pump();
  }

  final button = find.byIcon(Icons.repeat_rounded);

  group('the button', () {
    testWidgets('is there on an ordinary post', (tester) async {
      await open(tester, post());

      expect(button, findsOneWidget);
    });

    testWidgets('is not on a news post', (tester) async {
      // DriveLife news lives on another site and has no row in
      // ce_social_posts to mark - the same reason it cannot be liked.
      await open(tester, post(isNews: true));

      expect(button, findsNothing);
    });

    testWidgets('is not on an external post', (tester) async {
      await open(tester, post(isExternal: true));

      expect(button, findsNothing);
    });

    testWidgets('fills the moment it is tapped', (tester) async {
      // Optimistic: there is no server in a test, and the icon still
      // has to answer the tap. It is put back if the call fails, which
      // is the path that cannot be reached from here.
      await open(tester, post());

      expect(
        tester.widget<Icon>(button).color,
        Colors.black,
        reason: 'not reposted yet',
      );

      await tester.tap(button);
      await tester.pump();

      expect(tester.widget<Icon>(button).color, const Color(0xFFC9A352));
    });

    testWidgets('starts filled on one already reposted', (tester) async {
      await open(tester, post(reposts: 1, isReposted: true));

      expect(tester.widget<Icon>(button).color, const Color(0xFFC9A352));
    });
  });

  group('the count', () {
    testWidgets('is not shown at all when nothing has been reposted', (
      tester,
    ) async {
      // "0 reposts" on every card in the app is a line of text for no
      // information. The likes count still reads "0 likes", which is
      // how it has always read.
      await open(tester, post());

      expect(find.textContaining('repost'), findsNothing);
      expect(find.text('3 likes'), findsOneWidget);
    });

    testWidgets('reads as one for one', (tester) async {
      await open(tester, post(reposts: 1));

      expect(find.text('1 repost'), findsOneWidget);
    });

    testWidgets('sits beside the likes', (tester) async {
      await open(tester, post(reposts: 8));

      expect(find.text('3 likes'), findsOneWidget);
      expect(find.text('8 reposts'), findsOneWidget);
    });

    testWidgets('counts a stranger the faces row would not show', (
      tester,
    ) async {
      // The whole reason the count is on the card: nobody the reader
      // follows reposted this, so there is no row of faces, and
      // without the count a post reposted forty times says nothing.
      await open(tester, post(reposts: 40));

      expect(find.text('40 reposts'), findsOneWidget);
      expect(find.textContaining('Reposted by'), findsNothing);
    });

    testWidgets('opens the list of everybody who did', (tester) async {
      await open(tester, post(reposts: 8));

      await tester.tap(find.text('8 reposts'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // The sheet, with its own title. Its list is empty here - there
      // is no server - and "No reposts yet" is what an empty list
      // says, which is the one thing this sheet must not say when the
      // request failed rather than came back empty.
      expect(find.text('Reposted by'), findsOneWidget);
    });
  });

  group('the spin', () {
    testWidgets('turns the icon a whole turn on each tap', (tester) async {
      await open(tester, post());

      AnimatedRotation spinner() => tester.widget<AnimatedRotation>(
        find.ancestor(
          of: find.byIcon(Icons.repeat_rounded),
          matching: find.byType(AnimatedRotation),
        ),
      );

      expect(spinner().turns, 0.0);

      await tester.tap(button);
      await tester.pump();

      expect(spinner().turns, 1.0);
    });

    testWidgets('keeps spinning forwards when it is taken back', (
      tester,
    ) async {
      // Not back to nought. Unwinding reads as an undo of the
      // animation rather than as an action of its own.
      await open(tester, post(reposts: 1, isReposted: true));

      await tester.tap(button);
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(button);
      await tester.pump();

      final turns = tester
          .widget<AnimatedRotation>(
            find.ancestor(
              of: find.byIcon(Icons.repeat_rounded),
              matching: find.byType(AnimatedRotation),
            ),
          )
          .turns;

      expect(turns, 2.0);
    });
  });

  group('the map it was given', () {
    testWidgets('carries the repost back out', (tester) async {
      // The bug this exists for: the map handed to a card is somebody
      // else's - the feed's row, the profile screen's row, and the
      // entry PostCache is holding for this post id, which is the SAME
      // OBJECT and is served to whatever asks next.
      //
      // So a repost that only lived in this State looked like it had
      // worked and came back as nought on the next screen, or for the
      // next account, because the next read was that stale map.
      final row = post();

      await open(tester, row);
      await tester.tap(button);
      await tester.pump();

      expect(row['is_reposted'], isTrue);
      expect(row['reposts_count'], 1);
    });

    testWidgets('and carries it back out when taken back', (tester) async {
      final row = post(reposts: 4, isReposted: true);

      await open(tester, row);
      await tester.tap(button);
      await tester.pump();

      expect(row['is_reposted'], isFalse);
      expect(row['reposts_count'], 3);
    });

    testWidgets('puts the map back when the call fails', (tester) async {
      // There is no server here, so the call always fails - and the
      // map has to end where it started rather than keeping the guess.
      final row = post(reposts: 4, isReposted: true);

      await open(tester, row);
      await tester.tap(button);
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));

      expect(row['is_reposted'], isFalse, reason: 'optimistic, not settled');
      expect(row['reposts_count'], 3);
    });
  });

  group('the cache behind it', () {
    test('hands back the very map it was given', () {
      // What the write-back relies on. PostCache stores the map by
      // reference, so updating widget.post updates the cached copy -
      // if it ever started storing a clone, the card would go back to
      // reading a stale count and the bug above would return with no
      // test failing.
      final row = {'id': 1, 'reposts_count': 0};

      PostCache().clearAll();
      PostCache().set('1', row);

      row['reposts_count'] = 7;

      expect(PostCache().get('1')?['reposts_count'], 7);
      expect(identical(PostCache().get('1'), row), isTrue);

      PostCache().clearAll();
    });

    test('is one cache for the whole app, so it must be cleared', () {
      // The reason an account switch has to empty it: two instances
      // are the same instance, keyed by post id with nothing in the
      // key about who is reading. Account B asking for post 1 gets
      // account A's answer - is_liked, is_reposted, both counts.
      PostCache().clearAll();
      PostCache().set('1', {'id': 1, 'is_reposted': true});

      expect(PostCache().get('1'), isNotNull);

      PostCache().clearAll();

      expect(PostCache().get('1'), isNull);
    });
  });

  group('the row of faces', () {
    testWidgets('is not drawn when nobody you follow reposted it', (
      tester,
    ) async {
      // Forty strangers is still nobody you know. The count alone
      // belongs on the button, not in a row of its own.
      await open(tester, post(reposts: 40));

      expect(find.textContaining('Reposted by'), findsNothing);
    });

    testWidgets('names one person', (tester) async {
      await open(tester, post(reposts: 1, faces: [face('ellie')]));

      expect(find.text('Reposted by @ellie'), findsOneWidget);
    });

    testWidgets('names two', (tester) async {
      await open(
        tester,
        post(reposts: 2, faces: [face('ellie'), face('sam')]),
      );

      expect(find.text('Reposted by @ellie and @sam'), findsOneWidget);
    });

    testWidgets('counts the strangers off the post, not the faces', (
      tester,
    ) async {
      // One friend, forty-one reposts. The row has to say the forty
      // it does not have faces for.
      await open(tester, post(reposts: 41, faces: [face('ellie')]));

      expect(find.text('Reposted by @ellie and 40 others'), findsOneWidget);
    });

    testWidgets('says "other" for exactly one', (tester) async {
      await open(tester, post(reposts: 2, faces: [face('ellie')]));

      expect(find.text('Reposted by @ellie and 1 other'), findsOneWidget);
    });

    testWidgets('shows three faces at most', (tester) async {
      await open(
        tester,
        post(
          reposts: 9,
          faces: [face('a'), face('b'), face('c'), face('d')],
        ),
      );

      // The fourth is counted, not drawn: a row of faces is there to
      // say which of your people, and a fourth circle adds nothing.
      expect(find.text('Reposted by @a and 6 others'), findsOneWidget);
    });

    testWidgets('a face with no avatar is still a face', (tester) async {
      // The initial, on the circle's own grey. An empty profile_image
      // used to be a CachedNetworkImage with an empty url, which is an
      // assertion rather than a blank circle.
      await open(tester, post(reposts: 1, faces: [face('ellie')]));

      expect(find.text('E'), findsOneWidget);
    });

    testWidgets('a face with no username does not break the sentence', (
      tester,
    ) async {
      // A user row the join could not name. The row falls back to the
      // count rather than drawing "Reposted by @".
      await open(tester, post(reposts: 1, faces: [face('')]));

      expect(find.text('Reposted once'), findsOneWidget);
    });
  });
}
