import 'package:drivelife/components/post_card.dart';
import 'package:drivelife/models/post_model.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/services/posts_service.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// A person's posts, opened at the one that was tapped.
///
/// ── WHY THIS EXISTS ─────────────────────────────────────────────────
///
/// Tapping a tile on a profile used to open PostDetailScreen, which
/// fetches that one post and shows it alone. Reading two posts meant
/// back, tap, back, tap - and the grid lost its scroll position every
/// time. Every other app with a profile grid behaves the way this does:
/// the tile is a position in a feed, not a dead end.
///
/// ── HOW IT SCROLLS BOTH WAYS ────────────────────────────────────────
///
/// Opening at the fifth post means four posts sit ABOVE the viewport,
/// and their heights are not known until they are built - a post card
/// is as tall as its photo and its caption. So there is no offset to
/// jump to.
///
/// [CustomScrollView.center] is the answer, and it is why this is a
/// CustomScrollView rather than a ListView. The sliver carrying that
/// key starts at offset zero; anything listed before it lays out
/// backwards, into negative offsets. So the posts before the tapped one
/// go in their own sliver, reversed, and scrolling up walks back
/// through them while they are measured one at a time.
///
/// It also means appending more posts at the bottom never disturbs what
/// is on screen: the anchor does not move.
///
/// ── WHY EACH POST IS FETCHED AGAIN ──────────────────────────────────
///
/// The grid's own endpoint, get-user-posts, returns four columns and
/// the media - enough for a tile and nowhere near enough for a card.
/// There is no author on it, no like count, no is_liked, no tags. So
/// each post's full row is fetched by id as it comes into view, one
/// post ahead of where you are reading, and PostsService caches it for
/// ten minutes - which is what makes going back to one you have already
/// passed instant.
class ProfilePostsScreen extends StatefulWidget {
  const ProfilePostsScreen({
    super.key,
    required this.userId,
    required this.posts,
    required this.initialIndex,
    this.tagged = false,
    this.nextPage = 1,
    this.hasMore = false,
    this.service,
  });

  /// Whose posts these are. Used to ask for the next page.
  final int userId;

  /// What the grid had already loaded. Passed in rather than refetched
  /// so this opens on the post that was tapped immediately, with no
  /// spinner in front of it.
  final List<Post> posts;

  /// Which of [posts] was tapped. The feed opens here.
  final int initialIndex;

  /// Whether these are posts this person was tagged in rather than
  /// their own, so the next page is asked for the same way the grid
  /// asked for this one.
  final bool tagged;

  /// The page the profile would ask for next, and whether there is one.
  /// Carried over so this screen picks up paging where the grid left
  /// off instead of re-fetching from page one.
  final int nextPage;
  final bool hasMore;

  /// The posts service, so a test can stand one in.
  ///
  /// Null everywhere else, which builds the real one. A seam rather
  /// than a dependency: the two things worth proving about this screen
  /// - that it opens on the post that was tapped, and that the earlier
  /// ones are reachable above it - both need posts to come from
  /// somewhere, and neither should need a network.
  @visibleForTesting
  final PostsService? service;

  @override
  State<ProfilePostsScreen> createState() => _ProfilePostsScreenState();
}

class _ProfilePostsScreenState extends State<ProfilePostsScreen> {
  late final PostsService _service = widget.service ?? PostsService();

  /// Marks the sliver holding the tapped post. See the class note.
  final GlobalKey _anchor = GlobalKey();

  late final List<Post> _posts = List.of(widget.posts);

  /// Where the feed opened. Fixed for the life of the screen: it is the
  /// split between the two slivers, so moving it would mean rebuilding
  /// both and losing the scroll position.
  late final int _pivot;

  late int _page = widget.nextPage;
  late bool _hasMore = widget.hasMore;
  bool _loadingMore = false;

  /// Full post rows, by post id, as they arrive.
  final Map<String, Map<String, dynamic>> _full = {};
  final Set<String> _inFlight = {};

  /// How many posts ahead of the one being read to fetch.
  ///
  /// One. The card below the one you are reading is the next thing you
  /// will see, and the slivers already build a little beyond the
  /// viewport, so this lands before it is needed without turning a
  /// scroll into a burst of requests.
  static const int _readAhead = 1;

  /// How close to the end of the loaded run before asking for more.
  static const int _loadMoreWithin = 3;

  @override
  void initState() {
    super.initState();

    _pivot = _posts.isEmpty
        ? 0
        : widget.initialIndex.clamp(0, _posts.length - 1);

    _warm(_pivot);
  }

  /// Fetch the full row for [index] and the one after it.
  ///
  /// Safe to call from a build: every path awaits before it touches
  /// state, so the setState lands in a later frame rather than during
  /// this one. The two guards make a repeat call free.
  Future<void> _warm(int index) async {
    for (var i = index; i <= index + _readAhead; i++) {
      if (i < 0 || i >= _posts.length) continue;

      final id = _posts[i].id;
      if (id.isEmpty || _full.containsKey(id) || _inFlight.contains(id)) {
        continue;
      }

      _inFlight.add(id);
      final data = await _service.getPostById(postId: id);

      if (!mounted) return;

      _inFlight.remove(id);
      if (data != null) setState(() => _full[id] = data);
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore) return;

    _loadingMore = true;

    final response = await _service.getUserPosts(
      userId: widget.userId,
      page: _page,
      // The same page size the profile grid asks for, written out
      // rather than left to the default: the page numbers carried over
      // from the grid only line up while both ask for nine.
      limit: 9,
      tagged: widget.tagged,
    );

    if (!mounted) {
      _loadingMore = false;
      return;
    }

    setState(() {
      if (response != null) {
        _posts.addAll(response.data);
        _page++;
        _hasMore = _page <= response.totalPages && response.data.isNotEmpty;
      } else {
        // A failed page is not an empty profile. Stopping here leaves
        // what is loaded readable rather than spinning forever, and a
        // pull on the list asks again.
        _hasMore = false;
      }
      _loadingMore = false;
    });
  }

  /// One post in the feed, loaded or not yet.
  Widget _slot(int index) {
    // Reading this one means the next is about to be read.
    _warm(index);

    if (_hasMore && index >= _posts.length - _loadMoreWithin) _loadMore();

    final post = _posts[index];
    final data = _full[post.id];

    if (data == null) return _skeleton(post);

    return PostCard(
      key: ValueKey('profile-post-${post.id}'),
      post: data,
      onEdit: () => _refresh(post.id),
      onDelete: () => _removed(post.id),
      onTapProfile: () => _openAuthor(data),
      onLikeChanged: (isLiked) {
        if (!mounted) return;

        setState(() {
          data['is_liked'] = isLiked;

          // Parsed rather than cast: which endpoint filled a post
          // decides whether the count arrives as an int, a double or a
          // string, and `as int` threw on two of the three.
          final current = switch (data['likes_count']) {
            final int v => v,
            final num v => v.toInt(),
            final String v => int.tryParse(v.trim()) ?? 0,
            _ => 0,
          };

          data['likes_count'] = (current + (isLiked ? 1 : -1)).clamp(
            0,
            9999999,
          );
        });
      },
    );
  }

  /// A post whose row has not arrived yet.
  ///
  /// Square, because that is the shape of the grid tile it was opened
  /// from and the commonest shape of a post. It is a placeholder that
  /// has to hold a plausible height rather than a correct one: get this
  /// badly wrong and the list jumps under the reader's thumb as each
  /// real card replaces it.
  Widget _skeleton(Post post) {
    final width = MediaQuery.sizeOf(context).width;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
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
                Container(
                  width: 120,
                  height: 14,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ],
            ),
          ),
          Container(width: width, height: width, color: Colors.grey.shade200),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  Future<void> _refresh(String postId) async {
    final data = await _service.getPostById(postId: postId, forceRefresh: true);

    if (!mounted || data == null) return;

    setState(() => _full[postId] = data);
  }

  /// Drop a deleted post out of the feed rather than leaving a card
  /// that no longer has anything behind it.
  void _removed(String postId) {
    if (!mounted) return;

    setState(() {
      _full.remove(postId);
      _posts.removeWhere((p) => p.id == postId);
    });

    // Nothing left to read. The profile behind this needs to know
    // something was deleted either way, which is what the `true` is.
    if (_posts.isEmpty) Navigator.pop(context, true);
  }

  void _openAuthor(Map<String, dynamic> data) {
    if (data['club_id'] != null) {
      Navigator.pushNamed(
        context,
        '/club-detail',
        arguments: {'clubId': data['club_id']},
      );
      return;
    }

    if (data['venue_id'] != null) {
      Navigator.pushNamed(
        context,
        '/venue-details',
        arguments: {'venueId': data['venue_id']},
      );
      return;
    }

    Navigator.pushNamed(
      context,
      '/view-profile',
      arguments: {'userId': data['user_id'], 'username': data['username']},
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    // Everything before the tapped post, nearest first. The sliver
    // before the centre lays out backwards, so index 0 here is the post
    // immediately above the one on screen.
    final above = _pivot;

    // The tapped post and everything after it.
    final below = _posts.length - _pivot;

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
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
      body: _posts.isEmpty
          ? const Center(
              child: Text(
                'Post not found',
                style: TextStyle(color: Colors.black),
              ),
            )
          : CustomScrollView(
              center: _anchor,
              slivers: [
                SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (context, i) => _slot(above - 1 - i),
                    childCount: above,
                  ),
                ),

                SliverList(
                  key: _anchor,
                  delegate: SliverChildBuilderDelegate(
                    (context, i) => _slot(_pivot + i),
                    childCount: below,
                  ),
                ),

                SliverToBoxAdapter(
                  child: _hasMore
                      ? Padding(
                          padding: const EdgeInsets.symmetric(vertical: 24),
                          child: Center(
                            child: CircularProgressIndicator(
                              color: theme.primaryColor,
                            ),
                          ),
                        )
                      : const SizedBox(height: 40),
                ),
              ],
            ),
    );
  }
}
