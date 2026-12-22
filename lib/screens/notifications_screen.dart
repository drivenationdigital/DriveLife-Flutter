import 'package:drivelife/utils/image_decode.dart';
import 'package:drivelife/routes.dart';
import 'package:drivelife/screens/media/gallery_view_screen.dart';
import 'package:drivelife/screens/media/images_of_you_screen.dart';
import 'package:drivelife/models/notification_group.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/providers/user_provider.dart';
import 'package:drivelife/services/user_service.dart';
import 'package:drivelife/widgets/formatted_text.dart';
import 'package:flutter/material.dart';
import 'package:drivelife/providers/account_provider.dart';
import 'package:provider/provider.dart';
import 'package:shimmer/shimmer.dart';
import '../api/notifications_api.dart';
import '../widgets/profile/profile_avatar.dart';
import 'package:drivelife/screens/clubs/invite_modal.dart';

class NotificationsScreen extends StatefulWidget {
  /// Drawn as a tab body rather than as a screen of its own.
  ///
  /// Everything below the app bar is the same either way; embedded just
  /// drops the Scaffold and the bar, because MessagesScreen supplies
  /// both and two app bars stacked is two back buttons.
  final bool embedded;

  const NotificationsScreen({super.key, this.embedded = false});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen>
    with AutomaticKeepAliveClientMixin {
  /// The last list this screen loaded, for the life of the process.
  ///
  /// Two different things used to put a spinner here. One was the tab
  /// switch, which a PageView answers by disposing the page — that is
  /// what wantKeepAlive is for. The other is coming back to the screen
  /// later, which builds a new State no matter what, and for that the
  /// data has to outlive the widget.
  ///
  /// KEYED BY ACCOUNT. It was a bare static, shared by every account on
  /// the device — so switching account showed the previous one's
  /// notifications, and kept showing them, because a cache with no owner
  /// cannot tell that its owner changed. The key is the fix rather than
  /// clearing on switch: this survives going back to an account the way
  /// it is meant to, and still cannot hand one account another's list.
  static final Map<String, List<dynamic>> _lastLoaded = {};
  static final Map<String, Map<String, List<dynamic>>> _lastGrouped = {};

  /// Whose notifications this instance is showing.
  String _accountKey = '';

  /// Kept across tab switches; see [_lastLoaded] for the other half.
  @override
  bool get wantKeepAlive => true;

  List<dynamic> _allNotifications = [];
  Map<String, List<dynamic>> _groupedNotifications = {};
  bool _loading = true;
  bool _hasMore = true;
  String? _errorMessage;

  final UserService _userService = UserService();

  @override
  void initState() {
    super.initState();

    _accountKey =
        '${context.read<AccountManager>().activeAccount?.user.id ?? ''}';

    // Stale first, fresh second — but only this account's stale. If this
    // screen has been open before for this account, show that list
    // straight away and fetch behind it; a spinner over a list that is a
    // minute old tells the user nothing they did not already know.
    final cached = _lastLoaded[_accountKey];
    if (cached != null && cached.isNotEmpty) {
      _allNotifications = cached;
      _groupedNotifications = _lastGrouped[_accountKey] ?? {};
      _loading = false;
      _loadNotifications(isRefresh: true);
      return;
    }

    _loadNotifications();
  }

  Future<void> _loadNotifications({
    bool loadOld = false,
    bool isRefresh = false,
  }) async {
    if (!mounted) return;

    if (!isRefresh) {
      setState(() {
        _loading = true;
        _errorMessage = null; // ✅ ADD THIS
      });
    }

    final response = await NotificationsAPI.getUserNotifications(
      loadOldNotifications: loadOld,
    );
    print(response);

    if (!mounted) return;

    if (response != null && response['success'] != false) {
      final data = response['data'] ?? response;

      final List<dynamic> notifications = [
        ...(data['recent'] ?? []),
        ...(data['last_week'] ?? []),
        ...(data['last_30_days'] ?? []),
      ];
      final grouped = _groupNotificationsFromBuckets(data);

      _lastLoaded[_accountKey] = notifications;
      _lastGrouped[_accountKey] = grouped;

      setState(() {
        _allNotifications = notifications;
        _groupedNotifications = grouped;
        _hasMore = data['has_more_notifications'] ?? false;
        _loading = false;
      });

      if (notifications.isNotEmpty) {
        NotificationsAPI.markMultipleNotificationsAsRead();
      }
    } else {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Map<String, List<dynamic>> _groupNotificationsFromBuckets(
    Map<String, dynamic> notifications,
  ) {
    List<dynamic> safeList(dynamic v) => v is List ? v : <dynamic>[];

    final recent = safeList(notifications['recent']);
    final lastWeek = safeList(notifications['last_week']);
    final last30 = safeList(notifications['last_30_days']);

    final grouped = <String, List<dynamic>>{
      if (recent.isNotEmpty) 'Recent': recent,
      if (lastWeek.isNotEmpty) 'This Week': lastWeek,
      if (last30.isNotEmpty) 'Last 30 Days': last30,
    };

    return grouped;
  }

  Future<void> _refreshNotifications() async {
    await _loadNotifications(isRefresh: true);
  }

  void _handleNotificationTap(Map<String, dynamic> notification) {
    final entity = notification['entity'];
    final entityType = entity?['entity_type'];
    final entityId = entity?['entity_id'];
    final initiatorData = entity?['initiator_data'] ?? {};

    // ✅ Check initiator type
    final initiatorEntityType = initiatorData['entity_type'] ?? 'user';
    final initiatorId = initiatorData['id'];
    final entityPostId = initiatorData['entity_post_id'];

    if (entityType == 'gallery_photo') {
      final data = entity?['entity_data'];
      final map = data is Map ? Map<String, dynamic>.from(data) : const {};
      final galleryId = int.tryParse('${map['gallery_id']}') ?? 0;
      final photoId = int.tryParse('${map['photo_id']}') ?? 0;
      final title = '${map['gallery_name'] ?? ''}';

      if (galleryId > 0) {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => GalleryViewScreen(
              galleryId: galleryId,
              entityTitle: title,
              galleryName: title,
              initialPhotoId: photoId > 0 ? photoId : null,
            ),
          ),
        );
      }
      return;
    }

    final rawEntityData = entity?['entity_data'];
    final entityData = rawEntityData is Map
        ? Map<String, dynamic>.from(rawEntityData)
        : const <String, dynamic>{};

    final galleryId = entityData['gallery_id'];

    // Gallery tags wait in the pending queue on the Photos tab. That is
    // genuinely where they are answered — nothing inside a gallery shows a
    // tag that is still waiting on a yes.
    //
    // Recognised by the gallery in the payload as well as by the entity type,
    // for the same reason a post is recognised by its post id: the type names
    // what was tagged, the data says where it is, and a type this build does
    // not know sends the reader nowhere at all.
    // A vehicle tagged in a post waits for its owner's yes, exactly
    // like a gallery tag, and is answered on the same screen. The
    // post itself shows no pending tag and has no accept control, so
    // opening it was the thing that "didn't really do anything".
    //
    // Safe to send every one of these here: the notification is
    // deleted the moment the tag is answered, so one that still
    // exists is one that still needs answering.
    if (entityType == 'car' && notification['type'] == 'post') {
      Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => const ImagesOfYouScreen()));
      return;
    }

    if (entityType == 'gallery' ||
        entityType == 'gallery_car' ||
        (galleryId != null && '$galleryId' != '0')) {
      Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => const ImagesOfYouScreen()));
      return;
    }

    // Anything that happened ON a post opens that post: a tag on you, a tag
    // on your car, a like, a comment.
    //
    // Decided by the post id in the notification rather than by entity type,
    // because the type says what was tagged and not where it is. Sending
    // 'car' to the pending queue with the gallery tags was wrong twice over:
    // a post's vehicle tag is not in that queue, so it opened a screen saying
    // there was nothing to review; and a tag on YOU fell past this to the
    // profile branch, which opened whoever did the tagging instead of the
    // photo they did it in.
    final postId = entityType == 'post' ? entityId : entityData['post_id'];

    if (postId != null && '$postId'.isNotEmpty && '$postId' != '0') {
      Navigator.pushNamed(
        context,
        '/post-detail',
        arguments: {
          'postId': postId.toString(),
          'highlightCommentId': entityType == 'comment'
              ? entityId.toString()
              : null,
        },
      );
      return;
    }

    if (notification['type'] == 'follow' ||
        entityType == 'user' ||
        entityType == 'club' ||
        entityType == 'venue') {
      // ✅ Route to club or user profile based on who initiated
      if (initiatorEntityType == 'club' && entityPostId != null) {
        Navigator.pushNamed(
          context,
          '/club-detail',
          arguments: {'clubId': entityPostId},
        );
      } else if (initiatorEntityType == 'venue' && entityPostId != null) {
        Navigator.pushNamed(
          context,
          AppRoutes.venueDetails,
          arguments: {'venueId': entityPostId},
        );
      } else {
        Navigator.pushNamed(
          context,
          '/view-profile',
          arguments: {
            'userId': initiatorId,
            'username': initiatorData['display_name'] ?? '',
          },
        );
      }
    }
  }

  Future<void> _handleFollowBack(int userId, bool wasFollowing) async {
    if (wasFollowing) return;
    if (!mounted) return;

    final userProvider = Provider.of<UserProvider>(context, listen: false);
    final currentUserId = userProvider.user?.id;

    if (currentUserId == null) return;

    bool success;
    try {
      success = await _userService.followUser(userId, currentUserId);
    } catch (e) {
      success = false;
    }

    if (!mounted) return;

    if (success) {
      // Update UserProvider's following list
      if (!wasFollowing) {
        // Optimistic update
        userProvider.addFollowing(userId.toString());
      } else {
        userProvider.removeFollowing(userId.toString());
      }

      _refreshNotifications();

      // SUCCESS TOAST
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            wasFollowing ? 'Unfollowed successfully' : 'Followed successfully',
          ),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
        ),
      );
    } else {
      // ERROR TOAST
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Something went wrong. Please try again.'),
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    // Required by AutomaticKeepAliveClientMixin. Without it the mixin
    // does nothing at all — it asserts in debug and is simply ignored in
    // release, so the page goes back to being rebuilt on every tab
    // switch and the only symptom is the spinner this was meant to
    // remove.
    super.build(context);

    final theme = Provider.of<ThemeProvider>(context);
    final sessionUserFollowing =
        Provider.of<UserProvider>(context, listen: false).user?.following
            as List<dynamic>?;

    final body = _loading
        ? const _NotificationSkeleton()
        : _errorMessage != null
        ? _buildErrorState()
        : _allNotifications.isEmpty
        ? _buildEmptyState()
        : _buildNotificationsList(theme, sessionUserFollowing);

    // As a tab body, the bar above already belongs to MessagesScreen.
    if (widget.embedded) return body;

    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios, color: Colors.black),
          onPressed: () => Navigator.pop(context),
        ),
        centerTitle: true,
        title: Image.asset('assets/logo-dark.png', height: 18),
      ),
      body: body,
    );
  }

  Widget _buildEmptyState() {
    return const Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.notifications_none, size: 64, color: Colors.grey),
          SizedBox(height: 16),
          Text(
            'No notifications yet',
            style: TextStyle(color: Colors.grey, fontSize: 16),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.error_outline, size: 64, color: Colors.red),
          const SizedBox(height: 16),
          Text(
            _errorMessage!,
            style: const TextStyle(color: Colors.grey, fontSize: 16),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: () => _loadNotifications(),
            child: const Text('Retry'),
          ),
        ],
      ),
    );
  }

  Widget _buildNotificationsList(
    ThemeProvider theme,
    List<dynamic>? sessionUserFollowing,
  ) {
    return RefreshIndicator(
      onRefresh: _refreshNotifications,
      color: theme.primaryColor,
      child: ListView.builder(
        padding: const EdgeInsets.only(top: 8),
        itemCount: _groupedNotifications.length,
        itemBuilder: (context, groupIndex) {
          final groupName = _groupedNotifications.keys.elementAt(groupIndex);
          final rows = _groupedNotifications[groupName]!;

          // Once per bucket. Called inline it ran again for every row
          // in the bucket, which is the whole list rebuilt per item.
          final collapsed = groupNotifications(rows);

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildSectionHeader(groupName),
              // ── COLLAPSED HERE, NOT IN THE PAYLOAD ──────────────
              //
              // Ten people liking one post is ten rows from the server
              // and one row on screen. The grouping is built fresh from
              // whatever arrived, every build, and nothing outside this
              // list knows about it — see groupNotifications().
              //
              // Per bucket rather than across all of them, so a like
              // from today is never folded into one from last week
              // under a "Recent" heading it does not belong to.
              ...collapsed.asMap().entries.map((entry) {
                final group = entry.value;
                final isLast = entry.key == collapsed.length - 1;

                return Column(
                  children: [
                    _NotificationTile(
                      group: group,
                      theme: theme,
                      sessionUserFollowing: sessionUserFollowing,
                      // The newest of them. They all point at the same
                      // post, so any would do — the newest is the one
                      // whose avatar and timestamp the row is showing.
                      onTap: () => _handleNotificationTap(group.newest),
                      onFollowBack: _handleFollowBack,
                    ),
                    if (!isLast)
                      const Divider(
                        height: 1,
                        indent: 68,
                        color: Color(0xFFEEEEEE),
                      ),
                  ],
                );
              }),
              const SizedBox(height: 16),
            ],
          );
        },
      ),
    );
  }

  Widget _buildSectionHeader(String title) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      color: const Color(0xFFF8F8F8),
      child: Text(
        title,
        style: const TextStyle(
          color: Colors.black87,
          fontSize: 13,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.5,
        ),
      ),
    );
  }
}

class _NotificationSkeleton extends StatelessWidget {
  const _NotificationSkeleton();

  @override
  Widget build(BuildContext context) {
    return Shimmer.fromColors(
      baseColor: Colors.grey.shade300,
      highlightColor: Colors.grey.shade100,
      child: ListView.builder(
        padding: const EdgeInsets.only(top: 8),
        itemCount: 8,
        itemBuilder: (context, index) {
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Avatar skeleton
                Container(
                  width: 44,
                  height: 44,
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 12),

                // Content skeleton
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: double.infinity,
                        height: 14,
                        color: Colors.white,
                      ),
                      const SizedBox(height: 8),
                      Container(width: 150, height: 14, color: Colors.white),
                      const SizedBox(height: 8),
                      Container(width: 80, height: 12, color: Colors.white),
                    ],
                  ),
                ),

                const SizedBox(width: 12),

                // Thumbnail skeleton
                Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _NotificationTile extends StatelessWidget {
  final NotificationGroup group;
  final ThemeProvider theme;
  final List<dynamic>? sessionUserFollowing;
  final VoidCallback onTap;
  final Function(int userId, bool wasFollowing) onFollowBack;

  const _NotificationTile({
    required this.group,
    required this.theme,
    required this.sessionUserFollowing,
    required this.onTap,
    required this.onFollowBack,
  });

  /// The one this row is drawn from: the newest of the group, which for
  /// everything ungrouped is the only one there is.
  ///
  /// A getter rather than a second field, so there is no way for the
  /// two to disagree about which notification this row is about.
  Map<String, dynamic> get notification => group.newest;

  Widget _buildEntityAvatar(
    BuildContext context,
    Map<String, dynamic> initiatorData,
    String? imageUrl,
    bool isClub,
  ) {
    final hasImage = imageUrl != null && imageUrl.isNotEmpty;

    return GestureDetector(
      onTap: () => _navigateToInitiator(context, initiatorData),
      child: CircleAvatar(
        radius: 22,
        backgroundColor: Colors.grey.shade200,
        backgroundImage: hasImage ? NetworkImage(imageUrl) : null,
        child: !hasImage
            ? Icon(
                isClub ? Icons.car_repair : Icons.place,
                color: Colors.grey.shade600,
                size: 22,
              )
            : null,
      ),
    );
  }

  void _navigateToInitiator(
    BuildContext context,
    Map<String, dynamic> initiatorData,
  ) {
    final initiatorEntityType = initiatorData['entity_type'] ?? 'user';
    final entityPostId = initiatorData['entity_post_id'];
    final userId = initiatorData['id'];

    if (initiatorEntityType == 'club' && entityPostId != null) {
      Navigator.pushNamed(
        context,
        '/club-detail',
        arguments: {'clubId': entityPostId},
      );
    } else if (initiatorEntityType == 'venue' && entityPostId != null) {
      Navigator.pushNamed(
        context,
        AppRoutes.venueDetails,
        arguments: {'venueId': entityPostId},
      );
    } else {
      Navigator.pushNamed(
        context,
        '/view-profile',
        arguments: {
          'userId': userId,
          'username': initiatorData['display_name'] ?? '',
        },
      );
    }
  }

  Future<void> _showInviteModal(
    BuildContext context,
    String clubName,
    String inviteId,
    String notificationId,
  ) async {
    await showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => ClubInviteModal(
        clubName: clubName,
        inviteId: inviteId,
        notificationId: notificationId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    print(notification);
    final entity = notification['entity'] ?? {};
    final initiatorData = entity['initiator_data'] ?? {};
    final entityDataRaw = entity['entity_data'];
    final Map<String, dynamic> entityData =
        entityDataRaw is Map<String, dynamic> ? entityDataRaw : {};

    final profileImage = initiatorData['profile_image'];

    // ── ONE NAME, USED TWICE ────────────────────────────────────────
    //
    // _buildMessageContent draws this in bold and then prints the
    // message from displayName.length onwards, so the two have to
    // agree to the character. They used to be worked out separately
    // and disagreed whenever display_name was missing: this said
    // 'Unknown', the message said 'User', and the row rendered as
    // "ked your post".
    //
    // For a group it is the list of people — "Ali, Sam and 18 others"
    // — which is the same substitution in the same place.
    // The pieces of the name line, and the same line as one string.
    // The spans are drawn from the pieces; the string is what the
    // message is built to start with and what gets sliced off it.
    final nameChunks = group.isGrouped
        ? group.nameChunks
        : <NameChunk>[
            (
              text: '${initiatorData['display_name'] ?? ''}'.trim().isEmpty
                  ? 'Someone'
                  : '${initiatorData['display_name']}'.trim(),
              bold: true,
            ),
          ];

    final displayName = nameChunks.map((c) => c.text).join();

    // Only one person's tick to show, and a group has several people.
    final isVerified =
        !group.isGrouped && initiatorData['user_verified'] == true;
    final message = _buildNotificationMessage(notification, displayName);
    final timeAgo = _formatTimeAgo(notification['date'] ?? '');

    // Read only when every one of them has been. See
    // NotificationGroup.anyUnread.
    final isRead = !group.anyUnread;
    final isFollow = notification['type'] == 'follow';
    // Gallery notifications carry media_url rather than a social post's
    // media, so without the fallback their rows rendered with no thumbnail.
    final postMedia = entityData['media'] ?? entityData['media_url'];

    final initiatorEntityType = initiatorData['entity_type'] ?? 'user';
    final isClub = initiatorEntityType == 'club';
    final isVenue = initiatorEntityType == 'venue';
    final isEntityAccount = isClub || isVenue;

    final userId = initiatorData['id'] is int
        ? initiatorData['id'] as int
        : int.tryParse(initiatorData['id']?.toString() ?? '') ?? 0;

    final following = _isFollowing(userId);

    final isInvite = notification['type'] == 'invite';
    // final inviteStatus = entityData['invite_status'] ?? 'pending';
    // final isPendingInvite = isInvite && inviteStatus == 'pending';
    final clubName = entityData['club_name']?.toString() ?? 'a group';

    final clubJoinRequest = notification['type'] == 'join_request';
    final clubId = entityData['club_id']?.toString() ?? '';

    return InkWell(
      onTap: onTap,
      child: Container(
        color: isRead ? Colors.white : const Color(0xFFF8F8F8),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            isEntityAccount
                ? _buildEntityAvatar(
                    context,
                    initiatorData,
                    profileImage,
                    isClub,
                  )
                : ProfileAvatar(
                    imageUrl: profileImage,
                    radius: 22,
                    onTap: () => _navigateToInitiator(context, initiatorData),
                  ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildMessageContent(
                    context,
                    nameChunks,
                    displayName,
                    isVerified,
                    message,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    timeAgo,
                    style: const TextStyle(color: Colors.grey, fontSize: 12),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            _buildRightWidget(context, isFollow, following, userId, postMedia),
            if (isInvite) ...[
              const SizedBox(width: 8),
              _buildInviteAcceptButton(
                clubName,
                entityData['invite_id'],
                context,
                notification['_id'],
              ),
            ],

            // if join request show button to take to club page
            if (clubJoinRequest) ...[
              const SizedBox(width: 8),
              ElevatedButton(
                onPressed: () {
                  final id = int.tryParse(clubId);
                  if (id == null) {
                    // handle bad ID — show snackbar, return early, etc.
                    return;
                  }

                  Navigator.pushNamed(
                    context,
                    '/club-detail',
                    arguments: {'clubId': id, 'tab': 'members'},
                  );
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: theme.primaryColor,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 3,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                child: const Text(
                  'View Request',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  bool _isFollowing(int userId) {
    if (sessionUserFollowing == null) return false;
    return sessionUserFollowing!.any((id) {
      if (id is int) return id == userId;
      if (id is String) return int.tryParse(id) == userId;
      return false;
    });
  }

  Widget _buildInviteAcceptButton(
    String clubName,
    String inviteId,
    BuildContext context,
    String notificationId,
  ) {
    return ElevatedButton(
      onPressed: () => _showInviteModal(
        context,
        clubName,
        inviteId,
        notificationId,
      ), // ← was empty
      style: ElevatedButton.styleFrom(
        backgroundColor: theme.primaryColor,
        foregroundColor: Colors.white,
        elevation: 0,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 3),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      ),
      child: const Text(
        'View Invite',
        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
    );
  }

  Widget _buildMessageContent(
    BuildContext context,
    List<NameChunk> nameChunks,
    String displayName,
    bool isVerified,
    String message,
  ) {
    final initiatorData = notification['entity']?['initiator_data'] ?? {};
    final entityType = initiatorData['entity_type'] ?? 'user';
    final isEntity = entityType == 'club' || entityType == 'venue';

    return Row(
      children: [
        Expanded(
          child: RichText(
            text: TextSpan(
              children: [
                // ── THE NAMES BOLD, THE JOINS BETWEEN THEM NOT ──────
                //
                // "Ali, Sam and 18 others" is four pieces, and only two
                // of them are names. Bolding the whole run made ", "
                // and " and " look like part of a name, which on a line
                // whose entire job is listing names is the one thing a
                // reader is trying to tell apart.
                //
                // One chunk for anything ungrouped, so this is the same
                // single bold span it always was.
                for (final chunk in nameChunks)
                  TextSpan(
                    text: chunk.text,
                    style: TextStyle(
                      color: chunk.bold ? Colors.black : Colors.black87,
                      fontWeight: chunk.bold
                          ? FontWeight.w600
                          : FontWeight.normal,
                      fontSize: 14,
                    ),
                  ),

                // ✅ Entity badge (like Discord)
                if (isEntity)
                  WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    child: Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: Container(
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
                    ),
                  ),

                if (isVerified) ...[
                  const WidgetSpan(child: SizedBox(width: 4)),
                  WidgetSpan(
                    child: Icon(
                      Icons.verified,
                      size: 14,
                      color: theme.primaryColor,
                    ),
                  ),
                ],
                if (notification['type'] != 'comment') ...[
                  const WidgetSpan(child: SizedBox(width: 6)),
                  TextSpan(
                    text: message.substring(displayName.length),
                    style: const TextStyle(color: Colors.black87, fontSize: 14),
                  ),
                ] else ...[
                  const TextSpan(text: ' ', style: TextStyle(fontSize: 14)),
                  WidgetSpan(
                    child: SizedBox(
                      width: MediaQuery.of(context).size.width - 140,
                      child: FormattedText(
                        text: message.substring(displayName.length),
                        showAllText: false,
                        maxTextLength: 100,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRightWidget(
    BuildContext context,
    bool isFollow,
    bool following,
    int userId,
    dynamic postMedia,
  ) {
    if (isFollow && !following) {
      return ElevatedButton(
        onPressed: () => onFollowBack(userId, following),
        style: ElevatedButton.styleFrom(
          backgroundColor: theme.primaryColor,
          foregroundColor: Colors.white,
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 3),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        ),
        child: Text(
          following ? 'Following' : 'Follow',
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
      );
    } else if (postMedia != null && postMedia.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: Image.network(
          postMedia,
          // Decoded for a 50pt box. Without this the SOURCE
          // size is decoded and held, at four bytes a pixel.
          cacheWidth: decodeWidthAt(context, 50),
          width: 50,
          height: 50,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => Container(
            width: 50,
            height: 50,
            color: Colors.grey.shade300,
            child: const Icon(Icons.broken_image, color: Colors.grey),
          ),
        ),
      );
    }
    return const SizedBox.shrink();
  }

  // ✅ OPTIMIZE - Cache these helper methods
  /// [name] is who the message must START with, to the character.
  ///
  /// Handed in rather than worked out here because the caller draws it
  /// in bold and then slices this string at its length — and because
  /// for a grouped row it is not one person's name at all. See the
  /// note in build().
  static String _buildNotificationMessage(
    Map<String, dynamic> notification,
    String name,
  ) {
    final type = notification['type']?.toString() ?? '';
    final entity = (notification['entity'] is Map)
        ? Map<String, dynamic>.from(notification['entity'])
        : <String, dynamic>{};
    final entityType = entity['entity_type']?.toString();
    final rawEntityData = entity['entity_data'];
    final Map<String, dynamic> entityData = rawEntityData is Map
        ? Map<String, dynamic>.from(rawEntityData)
        : <String, dynamic>{};

    String ellipsis(String s, int max) =>
        s.length <= max ? s : '${s.substring(0, max)}...';

    String typeLabel(String? t) {
      switch (t) {
        case 'comment':
          return 'comment';
        case 'car':
          // The word people read, not the value we store. entityType
          // stays 'car' - it is matched against all over this file
          // and sent by the server - and only the sentence it builds
          // changes: "liked your vehicle", "mentioned you in a
          // vehicle".
          return 'vehicle';
        case 'post':
        case 'tag':
          return 'post';
        default:
          return 'post';
      }
    }

    switch (type) {
      case 'like':
        final comment = entityData['comment']?.toString();
        final base = '$name liked your ${typeLabel(entityType)}';
        return comment != null && comment.trim().isNotEmpty
            ? '$base: "$comment"'
            : base;

      // Reads the same post branch as a like on the server, because
      // it is the same shape of thing: a mark against the post.
      case 'repost':
        return '$name reposted your ${typeLabel(entityType)}';

      case 'comment':
        if (entityType == 'gallery_photo') {
          final gallery = entityData['gallery_name']?.toString().trim() ?? '';
          return gallery.isEmpty
              ? '$name commented on your photo'
              : '$name commented on your photo in "$gallery"';
        }

        final comment = entityData['comment']?.toString() ?? '';
        final snippet = ellipsis(comment, 50);
        return snippet.isEmpty
            ? '$name commented on your post'
            : '$name commented on your post: "$snippet"';

      case 'follow':
        return '$name followed you';

      case 'mention':
        final comment = entityData['comment']?.toString();
        final base = '$name mentioned you in a ${typeLabel(entityType)}';
        return comment != null && comment.trim().isNotEmpty
            ? '$base: "$comment"'
            : base;

      case 'post':
        final taggedTarget = entityType == 'car' ? 'your vehicle' : 'you';
        return '$name has tagged $taggedTarget in a post';

      case 'tag':
        // Recognised by the gallery in the payload as well as by the entity
        // type, exactly as the tap handler does it. Without the second test a
        // type this build does not know falls through to the bare "tagged
        // you" below, which says neither what was tagged nor where it is.
        final galleryId = entityData['gallery_id'];
        final inGallery =
            entityType == 'gallery' ||
            entityType == 'gallery_car' ||
            (galleryId != null && '$galleryId' != '0');

        if (inGallery) {
          final gallery = entityData['gallery_name']?.toString().trim() ?? '';
          final what = entityType == 'gallery_car' ? 'your vehicle' : 'you';

          return gallery.isEmpty
              ? '$name tagged $what in a gallery'
              : '$name tagged $what in "$gallery"';
        }
        // "in a post" is only true when there IS a post behind it. A genuine
        // post tag always carries post_id and media (see the 'user' and 'car'
        // cases in get_notification_entity_data); a gallery tag written before
        // gallery notifications existed carries neither, and claiming a post
        // sent people looking for one that was never there.
        final hasPost =
            entityData['post_id'] != null || entityData['media'] != null;

        // ── WHOSE CAR, AND WHOSE POST ─────────────────────────────
        //
        // Both the other way round from what this used to say. A
        // 'tag' + 'car' notification is written by one thing only: the
        // accept in dl_mm_apply_post_tag(). The vehicle's owner has
        // confirmed a plate match on somebody else's photo, and it is
        // the PHOTOGRAPHER who is told.
        //
        // So the car is the sender's and the post is the reader's.
        // "tagged your car in a post" read as a stranger claiming your
        // vehicle, which is the opposite of what happened.
        //
        // ── AND "tagged" WAS STILL THE WRONG VERB ────────────────
        //
        // The owner did not tag anything. A plate match found their
        // car on somebody else's photo and they pressed Accept -
        // so telling the photographer that the owner tagged it
        // credits them with the photographer's own action. It read
        // as nonsense to the person who had just accepted.
        //
        // "confirmed" is true whichever way the tag arrived, placed
        // by hand or suggested by the match, and claims only the
        // part that is certain: the owner said yes.
        //
        // Kept word for word in step with notifications.php, which
        // writes the push for the same event. Two copies of one
        // sentence, and the push is the one nobody re-reads.
        if (!hasPost) {
          return entityType == 'car'
              ? '$name confirmed their vehicle'
              : '$name tagged you';
        }

        return entityType == 'car'
            ? '$name confirmed their vehicle in your post'
            : '$name tagged you in a post';
      case 'invite':
        final clubName = entityData['club_name']?.toString() ?? 'a group';
        return '$name invited you to join $clubName';
      case 'join_request':
        final clubName = entityData['club_name']?.toString() ?? 'a group';
        return '$name requested to join $clubName';
      case 'join_approval':
        final clubName = entityData['club_name']?.toString() ?? 'a group';
        return '$name approved your request to join $clubName';
      case 'club':
        if (entityType == 'post') {
          final clubName = entityData['club_name']?.toString() ?? 'a group';
          final caption = entityData['caption']?.toString().trim() ?? '';
          if (caption.isNotEmpty) {
            final snippet = ellipsis(caption, 80);
            return '$clubName shared a new post: "$snippet"';
          }
          return '$clubName shared a new post';
        }
        return '$name interacted with your group';
      case 'venue':
        if (entityType == 'post') {
          final venueName = entityData['venue_name']?.toString() ?? 'a venue';
          final caption = entityData['caption']?.toString().trim() ?? '';
          if (caption.isNotEmpty) {
            final snippet = ellipsis(caption, 80);
            return '$venueName shared a new post: "$snippet"';
          }
          return '$venueName shared a new post';
        }
        return '$name interacted with your venue';
      default:
        return '$name interacted with your content';
    }
  }

  static String _formatTimeAgo(String dateStr) {
    try {
      final date = DateTime.parse(dateStr);
      final now = DateTime.now();
      final diff = now.difference(date);

      if (diff.inDays > 365) {
        final years = (diff.inDays / 365).floor();
        return '${years}y ago';
      } else if (diff.inDays > 30) {
        final months = (diff.inDays / 30).floor();
        return '${months}mo ago';
      } else if (diff.inDays > 0) {
        return '${diff.inDays}d ago';
      } else if (diff.inHours > 0) {
        return '${diff.inHours}h ago';
      } else if (diff.inMinutes > 0) {
        return '${diff.inMinutes}m ago';
      } else {
        return 'Just now';
      }
    } catch (e) {
      return '';
    }
  }
}
