import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/widgets/comment_item.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// The AUTHOR chip on a comment by whoever posted the thing.
///
/// ── THE RISK THIS GUARDS ────────────────────────────────────────────
///
/// A first attempt at this shipped commented out, gated on the widget's
/// `isOwner` flag. That flag means the VIEWER may delete the comment,
/// so it would have marked your own comments as the author's under
/// everybody else's posts - telling every reader that the person
/// replying wrote the post. Wrong, and wrong in a way nothing would
/// have flagged: the badge would have looked correct on your own
/// profile, where the two happen to coincide.
///
/// So the two must be tested apart: `is_author` drives the chip, and
/// `isOwner` must not.
void main() {
  Widget harness(
    Map<String, dynamic> comment, {
    bool isOwner = false,
    bool isReply = false,
  }) => ChangeNotifierProvider(
    create: (_) => ThemeProvider(),
    child: MaterialApp(
      home: Scaffold(
        body: CommentItem(
          comment: comment,
          isOwner: isOwner,
          isReply: isReply,
        ),
      ),
    ),
  );

  Map<String, dynamic> comment({
    Object? isAuthor,
    String name = 'keshanth',
  }) => {
    'id': 1,
    'user_id': '67244',
    'display_name': name,
    'comment': 'lovely motor',
    'comment_date': DateTime.now().toIso8601String(),
    'likes_count': 0,
    'liked': false,
    if (isAuthor != null) 'is_author': isAuthor,
  };

  testWidgets('the author of the post gets the chip', (tester) async {
    await tester.pumpWidget(harness(comment(isAuthor: true)));

    expect(find.text('AUTHOR'), findsOneWidget);
    expect(find.text('keshanth'), findsOneWidget);
  });

  testWidgets('everybody else does not', (tester) async {
    await tester.pumpWidget(harness(comment(isAuthor: false)));

    expect(find.text('AUTHOR'), findsNothing);
  });

  testWidgets('and neither does a comment from before the endpoint shipped', (
    tester,
  ) async {
    // The key is simply absent until comments.php is deployed, and a
    // news article never carries it at all. Absent must read as "not
    // the author", not as a crash and not as a chip on everybody.
    await tester.pumpWidget(harness(comment()));

    expect(find.text('AUTHOR'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('being able to delete your own comment is not being the author', (
    tester,
  ) async {
    // The bug the disabled first attempt would have shipped.
    await tester.pumpWidget(harness(comment(isAuthor: false), isOwner: true));

    expect(find.text('AUTHOR'), findsNothing);
  });

  testWidgets('a reply by the author gets it too', (tester) async {
    // get_post_comments walks every comment, replies included, so the
    // server flags these as well - the narrower row must still draw it.
    await tester.pumpWidget(
      harness(comment(isAuthor: true), isReply: true),
    );

    expect(find.text('AUTHOR'), findsOneWidget);
  });

  testWidgets('a truthy-looking string does not count', (tester) async {
    // wpdb hands back strings for almost everything, so if the flag
    // ever arrives as "1" or "false" the check must not take either
    // for a yes on the strength of being a non-empty string.
    await tester.pumpWidget(harness(comment(isAuthor: 'false')));

    expect(find.text('AUTHOR'), findsNothing);
  });

  testWidgets('a long name ellipsises rather than pushing the chip off', (
    tester,
  ) async {
    // The name is Flexible for exactly this. Without it a long display
    // name takes the whole row and the chip overflows off the edge.
    tester.view.physicalSize = const Size(320 * 3, 640 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      harness(
        comment(
          isAuthor: true,
          name: 'a display name quite a lot longer than the row is wide',
        ),
      ),
    );

    expect(find.text('AUTHOR'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
