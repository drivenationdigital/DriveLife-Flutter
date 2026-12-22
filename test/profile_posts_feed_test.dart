import 'package:drivelife/models/post_model.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/providers/user_provider.dart';
import 'package:drivelife/screens/profile/profile_posts_screen.dart';
import 'package:drivelife/services/posts_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// Reading a profile's posts as a feed.
///
/// ── WHAT THESE GUARD ────────────────────────────────────────────────
///
/// Tapping a tile on a profile used to open that one post alone, so
/// reading the next one was back, tap, back, tap - and the grid lost
/// its place each time.
///
/// The hard part is not showing a list. It is opening PART WAY INTO
/// one: the posts above the tapped tile have no known height until
/// they are built, so there is no offset to jump to. The screen splits
/// the run at the tapped index and hangs the later half off
/// CustomScrollView.center, which lets the earlier half lay out
/// backwards as it is scrolled into.
///
/// These check the two things that split can get wrong - opening on
/// the wrong post, and mapping the reversed upper half to the wrong
/// index - because both of those put somebody on a post they did not
/// tap.
class _FakePostsService extends PostsService {
  _FakePostsService(this.rows);

  /// Full post rows by id, as get-post would answer.
  final Map<String, Map<String, dynamic>> rows;

  /// Which ids were actually asked for, in order. The screen should
  /// fetch what is on screen and the one after it, not all of them.
  final List<String> asked = [];

  @override
  Future<Map<String, dynamic>?> getPostById({
    required String postId,
    bool forceRefresh = false,
  }) async {
    asked.add(postId);
    return rows[postId];
  }

  @override
  Future<PostsResponse?> getUserPosts({
    required int userId,
    int page = 1,
    int limit = 9,
    bool tagged = false,
    bool forceRefresh = false,
  }) async => PostsResponse(totalPages: 1, page: page, limit: limit, data: []);
}

void main() {
  /// A thin grid row: id and media, which is all get-user-posts sends.
  Post tile(String id) => Post(id: id, caption: '', media: const []);

  /// A full row, as get-post sends it.
  Map<String, dynamic> row(String id) => {
    'id': id,
    'caption': 'Post $id caption',
    'user_id': 7,
    'username': 'driver',
    'user_profile_image': '',
    'media': const [],
    'likes_count': 0,
    'comments_count': 0,
    'is_liked': false,
    'created_at': '2026-12-01 10:00:00',
  };

  Future<_FakePostsService> open(
    WidgetTester tester, {
    required int at,
    int count = 6,
  }) async {
    final ids = List.generate(count, (i) => '$i');
    final service = _FakePostsService({for (final id in ids) id: row(id)});

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
          ChangeNotifierProvider(create: (_) => UserProvider()),
        ],
        child: MaterialApp(
          home: ProfilePostsScreen(
            userId: 7,
            posts: ids.map(tile).toList(),
            initialIndex: at,
            service: service,
          ),
        ),
      ),
    );

    await tester.pump();
    await tester.pump();

    return service;
  }

  testWidgets('opens on the post that was tapped, not the first', (
    tester,
  ) async {
    // The whole point. Tapping the fourth tile and landing on the first
    // post is the bug this screen exists to not have.
    await open(tester, at: 3);

    expect(find.byKey(const ValueKey('profile-post-3')), findsOneWidget);
  });

  testWidgets('does not fetch the whole profile to show one post', (
    tester,
  ) async {
    // Six posts in the run, and opening on one of them must not mean
    // six requests. The posts above are fetched as they are scrolled
    // into, which is what keeps opening a tile cheap.
    final service = await open(tester, at: 3, count: 6);

    expect(service.asked, isNot(contains('0')));
    expect(service.asked, contains('3'));
  });

  testWidgets('reads on into the posts after it', (tester) async {
    // Scrolling down continues through the run rather than ending at
    // the post that was opened.
    final service = await open(tester, at: 0, count: 6);

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
    await tester.pump();
    await tester.pump();
    await tester.pump();

    // The post after the one it opened on is on screen and loaded -
    // not a skeleton that never filled, which is what a read-ahead
    // that never fires looks like.
    expect(find.byKey(const ValueKey('profile-post-1')), findsOneWidget);
    expect(service.asked, contains('1'));
  });

  testWidgets('scrolls up into the posts before it', (tester) async {
    // The half that has no known height, reached by dragging the other
    // way. If the index arithmetic for the reversed upper list is
    // wrong, this lands on the wrong post rather than on nothing - so
    // the assertion names the post that must be there.
    await open(tester, at: 3, count: 6);

    await tester.drag(find.byType(CustomScrollView), const Offset(0, 600));
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(find.byKey(const ValueKey('profile-post-2')), findsOneWidget);
  });

  testWidgets('an index past the end does not crash the screen', (
    tester,
  ) async {
    // A grid that reloaded under the tap can hand over an index that no
    // longer exists. Clamped to the last post rather than thrown.
    await open(tester, at: 99, count: 3);

    expect(find.byKey(const ValueKey('profile-post-2')), findsOneWidget);
  });
}
