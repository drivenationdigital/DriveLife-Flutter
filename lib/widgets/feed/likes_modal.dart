import 'package:drivelife/api/posts_api.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// The people who did something to a post: liked it, reposted it.
///
/// One sheet for both, because both are the same thing on screen - a
/// title, a count and a list of people to tap through to - and the
/// only differences are the words and which endpoint is read.
class PostPeopleModal extends StatefulWidget {
  final String postId;

  /// 'Liked by', 'Reposted by'.
  final String title;

  /// What to say when nobody has.
  final String emptyLabel;

  /// Who to ask. Returns rows carrying user_id, username,
  /// display_name and profile_image.
  final Future<List<Map<String, dynamic>>> Function(String postId) load;

  const PostPeopleModal({
    super.key,
    required this.postId,
    required this.title,
    required this.emptyLabel,
    required this.load,
  });

  /// The likes sheet, which is what this was before it was two.
  factory PostPeopleModal.likes(String postId) => PostPeopleModal(
    postId: postId,
    title: 'Liked by',
    emptyLabel: 'No likes yet',
    load: (id) => PostsAPI.loadLikes(postId: id),
  );

  /// Everybody who reposted it, newest first.
  factory PostPeopleModal.reposts(String postId) => PostPeopleModal(
    postId: postId,
    title: 'Reposted by',
    emptyLabel: 'No reposts yet',
    load: (id) => PostsAPI.loadReposts(postId: id),
  );

  @override
  State<PostPeopleModal> createState() => _PostPeopleModalState();
}

class _PostPeopleModalState extends State<PostPeopleModal> {
  bool _isLoading = true;
  List<Map<String, dynamic>> _users = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final users = await widget.load(widget.postId);
    if (!mounted) return;
    setState(() {
      _users = users;
      _isLoading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.6,
      ),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Handle
          Container(
            margin: const EdgeInsets.only(top: 12),
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.grey.shade300,
              borderRadius: BorderRadius.circular(2),
            ),
          ),

          // Header
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Row(
              children: [
                Text(
                  widget.title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (!_isLoading) ...[
                  const SizedBox(width: 6),
                  Text(
                    '${_users.length}',
                    style: TextStyle(fontSize: 16, color: Colors.grey.shade500),
                  ),
                ],
              ],
            ),
          ),

          const Divider(height: 1),

          // Content
          if (_isLoading)
            Padding(
              padding: EdgeInsets.symmetric(vertical: 48),
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: theme.primaryColor,
              ),
            )
          else if (_users.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 48),
              child: Text(
                widget.emptyLabel,
                style: TextStyle(color: Colors.grey.shade500, fontSize: 15),
              ),
            )
          else
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: _users.length,
                itemBuilder: (context, index) {
                  final user = _users[index];
                  return ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 4,
                    ),
                    leading: CircleAvatar(
                      radius: 22,
                      backgroundImage: user['profile_image'] != null
                          ? NetworkImage(user['profile_image'])
                          : null,
                      backgroundColor: Colors.grey.shade200,
                      child: user['profile_image'] == null
                          ? const Icon(Icons.person, color: Colors.grey)
                          : null,
                    ),
                    title: Text(
                      user['display_name'] ?? '',
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                    subtitle: Text(
                      '@${user['username']}',
                      style: TextStyle(
                        color: Colors.grey.shade500,
                        fontSize: 13,
                      ),
                    ),
                    onTap: () {
                      Navigator.pop(context);
                      Navigator.pushNamed(
                        context,
                        '/view-profile',
                        arguments: {
                          // user_id, not id: that is the column the
                          // endpoints select, and 'id' was never in
                          // these rows - so every tap here opened a
                          // profile screen with nothing to look up.
                          'userId': user['user_id'] ?? user['id'],
                          'username': user['username'],
                        },
                      );
                    },
                  );
                },
              ),
            ),

          SizedBox(height: MediaQuery.of(context).padding.bottom + 8),
        ],
      ),
    );
  }
}
