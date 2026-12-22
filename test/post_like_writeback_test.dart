import 'package:drivelife/components/post_card.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/providers/upload_post_provider.dart';
import 'package:drivelife/providers/user_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// Liking a post, and what the card writes back into the map.
///
/// ── WHY THE MAP IS THE SUBJECT ──────────────────────────────────────
///
/// The map a card is handed is shared: the feed holds it, PostCache
/// holds it, and didUpdateWidget reads is_liked and likes_count back
/// OUT of it whenever the feed rebuilds - which liking a post makes it
/// do. So a like that is not written back is a like that gets undone
/// by the next rebuild.
///
/// It used not to be written back here at all. Every screen with a
/// feed did it from onLikeChanged instead, six copies of the same two
/// lines, four of which CAST the count rather than parsing it:
///
///     (post['likes_count'] as int) + (isLiked ? 1 : -1)
///
/// Endpoints disagree about whether a count is an int, a double or a
/// string, so on those four screens liking a post threw. The two that
/// had been fixed carried a comment saying as much.
///
/// These assertions are on the map rather than on the heart, because
/// the map is the thing six other files were getting wrong.
void main() {
  Map<String, dynamic> post({dynamic likes = 3, bool isLiked = false}) => {
    'id': 1,
    'user_id': 42,
    'username': 'driver',
    'user_profile_image': '',
    'caption': 'Finally finished the build',
    'media': const [],
    'likes_count': likes,
    'comments_count': 1,
    'is_liked': isLiked,
    'reposts_count': 0,
    'is_reposted': false,
    'repost_faces': const [],
    'post_date': '2026-12-01 10:00:00',
    'created_at': '2026-12-01 10:00:00',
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

  final heart = find.byKey(const ValueKey('post-like'));

  testWidgets('a like lands in the map the card was given', (tester) async {
    final row = post();

    await open(tester, row);
    await tester.tap(heart);
    await tester.pump();

    expect(row['is_liked'], isTrue);
    expect(row['likes_count'], 4);
  });

  testWidgets('a count that arrived as a STRING still counts', (tester) async {
    // The case that threw on four screens. int.tryParse, not a cast.
    final row = post(likes: '3');

    await open(tester, row);
    await tester.tap(heart);
    await tester.pump();

    expect(row['likes_count'], 4);
  });

  testWidgets('a count that arrived as a DOUBLE still counts', (tester) async {
    final row = post(likes: 3.0);

    await open(tester, row);
    await tester.tap(heart);
    await tester.pump();

    expect(row['likes_count'], 4);
  });

  testWidgets('unliking writes the decrease back too', (tester) async {
    final row = post(likes: 4, isLiked: true);

    await open(tester, row);
    await tester.tap(heart);
    await tester.pump();

    expect(row['is_liked'], isFalse);
    expect(row['likes_count'], 3);
  });

  testWidgets('a second tap mid-flight does not count twice', (tester) async {
    // One toggle endpoint serves both directions, so two taps inside
    // the same request used to send two toggles and draw one. The
    // guard sits in front of the setState, so the second tap changes
    // neither the picture nor the map.
    final row = post();

    await open(tester, row);

    await tester.tap(heart);
    await tester.pump();
    await tester.tap(heart);
    await tester.pump();

    expect(row['likes_count'], 4, reason: 'not 5, and not back to 3');
    expect(row['is_liked'], isTrue);
  });
}
