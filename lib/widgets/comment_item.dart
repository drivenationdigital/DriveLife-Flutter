import 'package:drivelife/utils/image_decode.dart';
import 'package:drivelife/routes.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/widgets/formatted_text.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../api/interactions_api.dart';

class CommentItem extends StatefulWidget {
  final Map<String, dynamic> comment;
  final bool isReply;
  final bool isOwner;
  final VoidCallback? onReplyTap;
  final VoidCallback? onDeleteTap;

  const CommentItem({
    super.key,
    required this.comment,
    this.isReply = false,
    this.isOwner = false,
    this.onReplyTap,
    this.onDeleteTap,
  });

  @override
  State<CommentItem> createState() => _CommentItemState();
}

class _CommentItemState extends State<CommentItem> {
  late bool liked;
  late int likeCount;
  bool _isExpanded = false;

  @override
  void initState() {
    super.initState();
    liked = widget.comment['liked'] ?? false;
    likeCount = widget.comment['likes_count'] ?? 0;
  }

  Future<void> _toggleLike() async {
    HapticFeedback.lightImpact();

    setState(() {
      liked = !liked;
      likeCount += liked ? 1 : -1;
    });

    final res = await InteractionsAPI.maybeLikeComment(
      widget.comment['id'],
      widget.comment['user_id'],
    );

    if (res == null) {
      // rollback UI
      setState(() {
        liked = !liked;
        likeCount += liked ? 1 : -1;
      });
    }
  }

  String _getTimeAgo(String? dateString) {
    if (dateString == null) return '';

    try {
      final date = DateTime.parse(dateString);
      final now = DateTime.now();
      final difference = now.difference(date);

      if (difference.inDays > 365) {
        final years = (difference.inDays / 365).floor();
        return '${years}y';
      } else if (difference.inDays > 30) {
        final months = (difference.inDays / 30).floor();
        return '${months}mo';
      } else if (difference.inDays > 0) {
        return '${difference.inDays}d';
      } else if (difference.inHours > 0) {
        return '${difference.inHours}h';
      } else if (difference.inMinutes > 0) {
        return '${difference.inMinutes}m';
      } else {
        return 'now';
      }
    } catch (e) {
      return '';
    }
  }

  void _handleDelete() {
    HapticFeedback.mediumImpact();
    widget.onDeleteTap?.call();
  }

  IconData _getEntityIcon(String? entityType) {
    switch (entityType) {
      case 'club':
        return Icons.car_repair;
      case 'venue':
        return Icons.place;
      default:
        return Icons.person;
    }
  }

  void _onCommentUserTap(Map<String, dynamic> comment) {
    final entityType = comment['entity_type'] ?? 'user';
    final entityPostId = comment['entity_post_id'];
    final userId = comment['user_id'];

    if (entityType == 'club' && entityPostId != null) {
      Navigator.pushNamed(
        context,
        '/club-detail',
        arguments: {'clubId': entityPostId},
      );
    } else if (entityType == 'venue' && entityPostId != null) {
      Navigator.pushNamed(
        context,
        AppRoutes.venueDetails,
        arguments: {'venueId': entityPostId},
      );
    } else {
      Navigator.pushNamed(
        context,
        '/view-profile',
        arguments: {'userId': userId, 'username': comment['user_login'] ?? ''},
      );
    }
  }

  void _openGifFullscreen(BuildContext context, String url) {
    HapticFeedback.lightImpact();
    showDialog(
      context: context,
      barrierColor: Colors.black87,
      builder: (ctx) => GestureDetector(
        onTap: () => Navigator.pop(ctx),
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            child: Stack(
              children: [
                Center(
                  child: InteractiveViewer(
                    child: Image.network(
                      url,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => Container(
                        color: const Color(0xFFF0F0F0),
                        alignment: Alignment.center,
                        child: Icon(
                          Icons.broken_image_outlined,
                          color: Colors.grey.shade400,
                          size: 20,
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: 8,
                  right: 8,
                  child: IconButton(
                    icon: const Icon(Icons.close, color: Colors.white),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    final c = widget.comment;
    final username = c['display_name'] ?? c['user_login'] ?? 'user';
    final timeAgo = _getTimeAgo(c['comment_date']);
    final commentText = c['comment'] ?? "";
    final entityType = c['entity_type'] ?? 'user';
    final isEntity = entityType == 'club' || entityType == 'venue';

    // get_post_comments has been sending this all along; nothing here ever
    // drew it, so a verified account's comments were the only place in the
    // app their badge did not appear. The server reports false for clubs
    // and venues, which carry the CLUB/VENUE chip below instead.
    final isVerified = c['user_verified'] == true;

    // == true, not a cast: the key is absent entirely until the
    // comments endpoint carrying it is deployed, and on a news article
    // it never arrives at all.
    final isAuthor = c['is_author'] == true;

    final likedByOwner = c['liked_by_owner'] == true;
    final ownerProfileImage = c['owner_profile_image'];

    return GestureDetector(
      onLongPress: widget.onDeleteTap != null ? _handleDelete : null,
      child: Padding(
        padding: EdgeInsets.only(
          left: widget.isReply ? 56 : 16,
          right: 16,
          top: 12,
          bottom: 4,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ✅ Profile picture with owner like overlay
            GestureDetector(
              onTap: () => _onCommentUserTap(c),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  CircleAvatar(
                    radius: widget.isReply ? 14 : 18,
                    backgroundColor: Colors.grey.shade300,
                    // Cached on disk and decoded to the size drawn.
                    // It was a plain NetworkImage, which does neither:
                    // every avatar in a comment thread was fetched
                    // again from cold on each launch, and a 1000px
                    // photograph was decoded whole to fill a 36-point
                    // circle. See ProfileAvatar for the long version.
                    backgroundImage:
                        (c['profile_image'] != null &&
                            c['profile_image'].toString().isNotEmpty)
                        ? _avatar(
                            context,
                            c['profile_image'].toString(),
                            widget.isReply ? 14 : 18,
                          )
                        : null,
                    // Conditional, like the image it guards — see the
                    // note in ChatProfileCache.
                    onBackgroundImageError:
                        (c['profile_image'] != null &&
                            c['profile_image'].toString().isNotEmpty)
                        ? (_, _) {}
                        : null,
                    child:
                        (c['profile_image'] == null ||
                            c['profile_image'].toString().isEmpty)
                        ? Icon(
                            _getEntityIcon(c['entity_type']),
                            size: widget.isReply ? 14 : 18,
                            color: Colors.grey.shade600,
                          )
                        : null,
                  ),

                  // ✅ Owner liked indicator (floating circle)
                  if (likedByOwner)
                    Positioned(
                      right: -10,
                      bottom: 20,
                      child: Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 1.5),
                        ),
                        child: CircleAvatar(
                          radius: 7,
                          backgroundColor: Colors.grey.shade200,
                          // 7 points across, and it was decoding the
                          // owner's full-size photograph to draw it -
                          // once per comment in the list.
                          backgroundImage:
                              (ownerProfileImage != null &&
                                  ownerProfileImage.toString().isNotEmpty)
                              ? _avatar(
                                  context,
                                  ownerProfileImage.toString(),
                                  7,
                                )
                              : null,
                          child:
                              (ownerProfileImage == null ||
                                  ownerProfileImage.toString().isEmpty)
                              ? Icon(Icons.favorite, size: 7, color: Colors.red)
                              : null,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 12),

            // Content
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // ✅ Username with entity badge
                  Row(
                    children: [
                      // Flexible, so a long display name ellipsises
                      // instead of pushing the badge off the row — which it
                      // would, the moment a badge was added to it.
                      Flexible(
                        child: Text(
                          username,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            color: Colors.black,
                            fontSize: 14,
                          ),
                        ),
                      ),

                      if (isVerified) ...[
                        const SizedBox(width: 4),
                        Icon(
                          Icons.verified,
                          size: 14,
                          color: theme.primaryColor,
                        ),
                      ],

                      // ✅ Entity badge (like Discord)
                      if (isEntity) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: theme.primaryColor.withOpacity(0.1),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                entityType == 'club'
                                    ? Icons.car_repair
                                    : Icons.place,
                                size: 10,
                                color: theme.primaryColor.withOpacity(0.8),
                              ),
                              const SizedBox(width: 3),
                              Text(
                                entityType.toUpperCase(),
                                style: TextStyle(
                                  fontSize: 9,
                                  fontWeight: FontWeight.w700,
                                  color: theme.primaryColor.withOpacity(0.8),
                                  letterSpacing: 0.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],

                      // Whoever posted the thing being commented on,
                      // marked the way Instagram marks them.
                      //
                      // NOT widget.isOwner, which the disabled first
                      // attempt at this used. That flag means the
                      // VIEWER may delete the comment, so it put
                      // "Author" on your own comments under everybody
                      // else's posts - which is why it never shipped.
                      //
                      // The real answer comes from the server:
                      // get_post_comments compares each comment's user
                      // against the post's owner, because the app is
                      // handed a post id and never the owner behind it.
                      // Absent on a news article, which has no local
                      // row and so no author to point at.
                      if (isAuthor) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: theme.subtextColor.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            'AUTHOR',
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                              color: theme.subtextColor,
                              letterSpacing: 0.5,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),

                  // Comment text with FormattedText
                  if (commentText.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    FormattedText(
                      text: commentText,
                      showAllText: _isExpanded,
                      maxTextLength: 100,
                      onSuffixPressed: () {
                        setState(() => _isExpanded = !_isExpanded);
                      },
                      suffix: _isExpanded ? 'less' : 'more',
                      onUserTagPressed: (userId) {
                        Navigator.pushNamed(
                          context,
                          '/view-profile',
                          arguments: {'userId': userId},
                        );
                      },
                    ),
                  ],

                  // Image (if present)
                  if (c['image_url'] != null &&
                      c['image_url'].toString().isNotEmpty) ...[
                    SizedBox(
                      height:
                          (commentText.isNotEmpty ||
                              (c['gif_url'] != null &&
                                  c['gif_url'].toString().isNotEmpty))
                          ? 8
                          : 4,
                    ),
                    GestureDetector(
                      onTap: () => _openGifFullscreen(
                        context,
                        c['image_url'].toString(),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: widget.isReply ? 200 : 240,
                            maxHeight: widget.isReply ? 200 : 260,
                          ),
                          child: Container(
                            color: Colors.grey.shade100,
                            child: Image.network(
                              c['image_url'].toString(),
                              // Decoded for no wider than the screen; the source can be far wider.
                              cacheWidth: decodeWidthFor(context),
                              fit: BoxFit.cover,
                              loadingBuilder: (context, child, progress) {
                                if (progress == null) return child;
                                return SizedBox(
                                  width: widget.isReply ? 200 : 240,
                                  height: widget.isReply ? 200 : 260,
                                  child: const Center(
                                    child: SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    ),
                                  ),
                                );
                              },
                              errorBuilder: (_, __, ___) => Container(
                                width: widget.isReply ? 200 : 240,
                                height: 80,
                                alignment: Alignment.center,
                                child: Icon(
                                  Icons.broken_image_outlined,
                                  color: Colors.grey.shade400,
                                  size: 24,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],

                  // GIF (if present)
                  if (c['gif_url'] != null &&
                      c['gif_url'].toString().isNotEmpty) ...[
                    SizedBox(height: commentText.isNotEmpty ? 8 : 4),
                    GestureDetector(
                      onTap: () =>
                          _openGifFullscreen(context, c['gif_url'].toString()),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: widget.isReply ? 200 : 240,
                            maxHeight: widget.isReply ? 160 : 200,
                          ),
                          child: Container(
                            color: Colors.grey.shade100,
                            child: Image.network(
                              c['gif_url'].toString(),
                              // Decoded for no wider than the screen; the source can be far wider.
                              cacheWidth: decodeWidthFor(context),
                              fit: BoxFit.cover,
                              loadingBuilder: (context, child, progress) {
                                if (progress == null) return child;
                                return SizedBox(
                                  width: widget.isReply ? 200 : 240,
                                  height: widget.isReply ? 160 : 200,
                                  child: const Center(
                                    child: SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    ),
                                  ),
                                );
                              },
                              errorBuilder: (_, __, ___) => Container(
                                width: widget.isReply ? 200 : 240,
                                height: 80,
                                alignment: Alignment.center,
                                child: Icon(
                                  Icons.broken_image_outlined,
                                  color: Colors.grey.shade400,
                                  size: 24,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],

                  const SizedBox(height: 8),

                  // Actions row
                  Row(
                    children: [
                      // Time ago
                      if (timeAgo.isNotEmpty) ...[
                        Text(
                          timeAgo,
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.grey.shade600,
                          ),
                        ),
                        const SizedBox(width: 6),
                      ],

                      // Like count
                      if (likeCount > 0) ...[
                        Text(
                          likeCount == 1 ? '1 like' : '$likeCount likes',
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.grey.shade600,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(width: 16),
                      ],

                      // Reply button
                      GestureDetector(
                        onTap: widget.onReplyTap,
                        child: Text(
                          'Reply',
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.grey.shade600,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            const SizedBox(width: 12),

            // Like button
            GestureDetector(
              onTap: _toggleLike,
              child: Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Icon(
                  liked ? Icons.favorite : Icons.favorite_border,
                  size: 16,
                  color: liked ? Colors.red : Colors.grey.shade600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A cached, size-bounded avatar image for a CircleAvatar.
///
/// The same idiom as [ProfileAvatar], as a function, because these two
/// call sites are inside CircleAvatars that already carry their own
/// children and error handling and would not survive being replaced
/// wholesale.
///
/// Width ONLY: ResizeImage defaults to ResizeImagePolicy.exact, which
/// honours both dimensions and squashes anything that is not square -
/// and a profile photograph rarely is.
ImageProvider _avatar(BuildContext context, String url, double radius) {
  final pixels = (radius * 2 * MediaQuery.devicePixelRatioOf(context))
      .round()
      .clamp(32, 512);

  return ResizeImage(
    CachedNetworkImageProvider(url),
    width: pixels,
    allowUpscaling: false,
  );
}
