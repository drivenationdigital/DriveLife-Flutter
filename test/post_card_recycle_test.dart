import 'package:drivelife/components/post_card.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/providers/upload_post_provider.dart';
import 'package:drivelife/providers/user_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// A card handed a different post than the one it was built with.
///
/// ── WHY THIS IS WORTH A TEST ────────────────────────────────────────
///
/// The tagged-user list and the header's location map are worked out
/// once now, in initState, instead of on every build. Doing it per
/// build was the thing worth removing - it walked every tag on every
/// photo and compiled a RegExp for each one, every frame - but it also
/// made both values accidentally immune to the card being recycled:
/// whatever post the card was holding, the answer was rebuilt from it
/// a moment later.
///
/// Caching them takes that away, so didUpdateWidget has to notice a
/// new post and work them out again. A list reusing an element for a
/// different row is exactly when it would otherwise show the previous
/// post's collaborators.
void main() {
  Map<String, dynamic> tag(String username) => {
    'type': 'user',
    'approved': true,
    'entity': {
      'id': username.hashCode,
      'name': username,
      'username': username,
      'image': '',
    },
  };

  Map<String, dynamic> post({
    required String caption,
    String? tagged,
    String location = '',
  }) => {
    'id': caption.hashCode,
    'user_id': 42,
    'username': 'driver',
    'user_profile_image': '',
    'caption': caption,
    'location': location,
    'lat': 0.0,
    'lng': 0.0,
    'media': [
      {
        'media_type': 'image',
        'media_url': 'https://example.invalid/a.jpg',
        'width': 1,
        'height': 1,
        'tags': tagged == null ? const [] : [tag(tagged)],
      },
    ],
    'likes_count': 0,
    'comments_count': 0,
    'is_liked': false,
    'reposts_count': 0,
    'is_reposted': false,
    'repost_faces': const [],
    'post_date': '2026-12-01 10:00:00',
    'created_at': '2026-12-01 10:00:00',
  };

  Future<void> show(WidgetTester tester, Map<String, dynamic> row) async {
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
          ChangeNotifierProvider(create: (_) => UserProvider()),
          ChangeNotifierProvider(create: (_) => UploadPostProvider()),
        ],
        child: MaterialApp(
          home: Scaffold(
            // No key, so pumping a second post reuses this element -
            // which is what a feed does as you scroll.
            body: SingleChildScrollView(child: PostCard(post: row)),
          ),
        ),
      ),
    );

    await tester.pump();
  }

  testWidgets('a tagged collaborator is named on the card', (tester) async {
    await show(tester, post(caption: 'first', tagged: 'ellis'));

    expect(find.textContaining('ellis'), findsWidgets);
  });

  testWidgets('recycled onto another post, it drops the old tag', (
    tester,
  ) async {
    await show(tester, post(caption: 'first', tagged: 'ellis'));
    expect(find.textContaining('ellis'), findsWidgets);

    // Same element, different post. Before didUpdateWidget refreshed
    // them, this still showed ellis.
    await show(tester, post(caption: 'second', tagged: 'morgan'));

    expect(find.textContaining('morgan'), findsWidgets);
    expect(find.textContaining('ellis'), findsNothing);
  });

  testWidgets('recycled onto an untagged post, the row goes', (tester) async {
    await show(tester, post(caption: 'first', tagged: 'ellis'));

    await show(tester, post(caption: 'second'));

    expect(find.textContaining('ellis'), findsNothing);
  });
}
