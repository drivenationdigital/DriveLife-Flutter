import 'package:drivelife/providers/theme_provider.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../services/posts_service.dart';
import '../../components/post_card.dart';

class PostDetailScreen extends StatefulWidget {
  final String postId;
  final String? highlightCommentId; // Optional comment ID to highlight

  const PostDetailScreen({
    super.key,
    required this.postId,
    this.highlightCommentId,
  });

  @override
  State<PostDetailScreen> createState() => _PostDetailScreenState();
}

class _PostDetailScreenState extends State<PostDetailScreen> {
  final PostsService _postsService = PostsService();
  Map<String, dynamic>? _post;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadPost();
  }

  Future<void> _loadPost({bool forceRefresh = false}) async {
    // Data should already be preloaded/cached, so this will be instant
    final response = await _postsService.getPostById(
      postId: widget.postId,
      forceRefresh: forceRefresh,
    );

    print(response); // Debug log to check the response

    if (!mounted) return;

    setState(() {
      // API returns raw JSON, so just use it directly
      if (response != null) {
        _post = response; // Already in correct format for PostCard
      }
      _isLoading = false;
    });
  }

  Future<void> _refreshPost() async {
    await _loadPost(forceRefresh: true);

    if (!mounted) return;

    // Show feedback
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Post refreshed'),
        duration: Duration(seconds: 1),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    // Show skeleton with app bar while loading
    if (_isLoading) {
      return Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        appBar: AppBar(
          backgroundColor: Theme.of(context).scaffoldBackgroundColor,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios, color: Colors.black),
            onPressed: () => Navigator.of(context).pop(),
          ),
          centerTitle: true,
          title: Image.asset(
            'assets/logo-dark.png',
            height: 18,
            alignment: Alignment.center,
          ),
        ),
        body: _buildPostSkeleton(),
      );
    }

    if (_post == null) {
      return Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        appBar: AppBar(
          backgroundColor: Theme.of(context).scaffoldBackgroundColor,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios, color: Colors.black),
            onPressed: () => Navigator.of(context).pop(),
          ),
          centerTitle: true,
          title: Image.asset(
            'assets/logo-dark.png',
            height: 18,
            alignment: Alignment.center,
          ),
        ),
        body: const Center(
          child: Text('Post not found', style: TextStyle(color: Colors.black)),
        ),
      );
    }

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios, color: Colors.black),
          onPressed: () => Navigator.of(context).pop(),
        ),
        centerTitle: true,
        title: Image.asset(
          'assets/logo-dark.png',
          height: 18,
          alignment: Alignment.center,
        ),
      ),
      body: RefreshIndicator(
        onRefresh: _refreshPost,
        color: theme.primaryColor,
        child: SingleChildScrollView(
          physics:
              const AlwaysScrollableScrollPhysics(), // ✅ Allows pull-to-refresh even if content fits
          child: Padding(
            padding: const EdgeInsets.only(bottom: 40), // Bottom spacing
            child: PostCard(
              openCommentsOnLoad:
                  widget.highlightCommentId !=
                  null, // Open comments if we have a comment to highlight
              onEdit: () {
                // Refresh post
                _refreshPost();
              },
              onDelete: () => Navigator.pop(context, true),
              post: _post!,
              onTapProfile: () {
                if (_post == null) return;

                if (_post!['club_id'] != null) {
                  Navigator.pushNamed(
                    context,
                    '/club-detail',
                    arguments: {'clubId': _post!['club_id']},
                  );
                  return;
                }

                if (_post!['venue_id'] != null) {
                  Navigator.pushNamed(
                    context,
                    '/venue-details',
                    arguments: {'venueId': _post!['venue_id']},
                  );
                  return;
                }

                Navigator.pushNamed(
                  context,
                  '/view-profile',
                  arguments: {
                    'userId': _post!['user_id'],
                    'username': _post!['username'],
                  },
                );
              },
              onLikeChanged: (isLiked) {
                if (!mounted) return;
                setState(() {
                  _post!['is_liked'] = isLiked;
                  _post!['likes_count'] += isLiked ? 1 : -1;
                });
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPostSkeleton() {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header skeleton
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 100,
                      height: 16,
                      decoration: BoxDecoration(
                        color: Colors.grey.shade300,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Container(
                      width: 60,
                      height: 12,
                      decoration: BoxDecoration(
                        color: Colors.grey.shade300,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Media skeleton
          Container(height: 400, color: Colors.grey.shade300),

          // Actions skeleton
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(width: 16),
                Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(width: 16),
                Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ],
            ),
          ),

          // Likes skeleton
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Container(
              width: 60,
              height: 16,
              decoration: BoxDecoration(
                color: Colors.grey.shade300,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
          const SizedBox(height: 8),

          // Caption skeleton
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: double.infinity,
                  height: 14,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  width: 200,
                  height: 14,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
