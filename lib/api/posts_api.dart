import 'dart:convert';
import 'dart:io';
import 'package:drivelife/models/post_poll.dart';
import 'package:drivelife/models/tag_suggestion.dart';
import 'package:drivelife/models/tagged_entity.dart';
import 'package:drivelife/screens/create-post/create_post_screen.dart';
import 'package:drivelife/services/app_error_logger.dart';
import 'package:drivelife/services/auth_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:tus_client_dart/tus_client_dart.dart';
import 'package:cross_file/cross_file.dart' show XFile;
import 'package:drivelife/config/app_environment.dart';

class PostsAPI {
  static String get _baseUrl => AppEnvironment.wordpressBase;
  static const _storage = FlutterSecureStorage();
  static final AuthService _authService = AuthService();

  /// The home feed with the network's activity mixed in, from `app/vtest`.
  ///
  /// A different route from [getPosts], not a parameter on it: every
  /// released build calls `app/v2/get-posts`, and nothing on that route
  /// changes. Only a build pointing here sees activity cards.
  ///
  /// Returns the envelope, not just the rows. The mixed feed needs two
  /// things [getPosts] throws away:
  ///
  ///   - `total_pages`, because a page no longer holds `limit` items. The
  ///     old `newPosts.length >= limit` test for "is there more" counted
  ///     posts against a post limit; a page of 10 posts and 6 activities
  ///     tells you nothing about whether an eleventh post exists.
  ///   - `next_before`, the date the page ended on. The activity half is
  ///     paged by cursor rather than offset, so each page picks up exactly
  ///     where the last stopped — see php-api/endpoints/home-feed.php for
  ///     why a date range cannot do it.
  static Future<
    ({List<dynamic> items, int page, int totalPages, String? nextBefore})
  >
  getHomeFeed({
    required String token,
    required int userId,
    int page = 1,
    int limit = 10,
    String? before,
  }) async {
    const empty = (
      items: <dynamic>[],
      page: 1,
      totalPages: 0,
      nextBefore: null,
    );

    try {
      final uri = Uri.parse('$_baseUrl/wp-json/app/vtest/get-posts').replace(
        queryParameters: {
          'user_id': '$userId',
          'page': '$page',
          'limit': '$limit',
          if (before != null && before.isNotEmpty) 'before': before,
        },
      );

      final response = await http.get(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
      );

      if (response.statusCode != 200) {
        debugPrint('[HomeFeed] failed: ${response.statusCode}');
        return empty;
      }

      final data = jsonDecode(response.body);

      if (data is! Map) return empty;

      return (
        items: List<dynamic>.from(data['data'] ?? const []),
        page: int.tryParse('${data['page'] ?? page}') ?? page,
        totalPages: int.tryParse('${data['total_pages'] ?? 0}') ?? 0,
        nextBefore: data['next_before']?.toString(),
      );
    } catch (e) {
      debugPrint('[HomeFeed] error: $e');
      return empty;
    }
  }

  /// [forYou] powers the curated "For You" tab: pass 1 to get the hand-picked
  /// featured posts plus news items, instead of the chronological feed. Items
  /// come back in the order the backend decides — the app renders them as-is.
  static Future<List<dynamic>> getPosts({
    required String token,
    required int userId,
    int page = 1,
    int limit = 10,
    int followingOnly = 0,
    int newsOnly = 0,
    int forYou = 0,
  }) async {
    try {
      final uri = Uri.parse(
        '$_baseUrl/wp-json/app/v2/get-posts?user_id=$userId&following_only=$followingOnly&news_only=$newsOnly&for_you=$forYou&page=$page&limit=$limit',
      );

      final response = await http.get(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return List<Map<String, dynamic>>.from(data['data'] ?? []);
      } else {
        print('Failed to fetch posts: ${response.statusCode}');
      }
    } catch (e) {
      print('Error fetching posts: $e');
    }

    return [];
  }

  /// The most recent spots, for the home page's RECENT SPOTS section.
  ///
  /// `spotted_vehicle` was write-only until this endpoint existed —
  /// the composer set it and nothing ever selected it back, which is
  /// why that section had an empty list hardcoded into its loader.
  ///
  /// Returns an empty list on any failure: the section hides itself
  /// when there is nothing in it, which is the right outcome for a
  /// request that did not come back.
  static Future<List<Map<String, dynamic>>> recentSpots({int limit = 3}) async {
    try {
      final token = await _authService.getToken();

      final response = await http.get(
        Uri.parse('$_baseUrl/wp-json/app/v2/spots?limit=$limit'),
        headers: {
          'Content-Type': 'application/json',
          if (token != null) 'Authorization': 'Bearer $token',
        },
      );

      if (response.statusCode != 200) {
        print('Failed to fetch spots: ${response.statusCode}');
        return [];
      }

      final data = jsonDecode(response.body);

      if (data is! Map || data['success'] != true) return [];

      return List<Map<String, dynamic>>.from(
        (data['spots'] as List? ?? const []).whereType<Map>().map(
          (e) => Map<String, dynamic>.from(e),
        ),
      );
    } catch (e) {
      print('Error fetching spots: $e');
      return [];
    }
  }

  static Future<Map<String, dynamic>> getPostsByHashtag({
    required String hashtag,
    int page = 1,
    int limit = 10,
  }) async {
    final user = await _authService.getParentUser();
    final userId = user != null ? user['id'] : 0;

    try {
      final uri = Uri.parse('$_baseUrl/wp-json/app/v2/get-posts-by-hashtag')
          .replace(
            queryParameters: {
              'hashtag': hashtag,
              'user_id': userId.toString(),
              'page': page.toString(),
              'limit': limit.toString(),
            },
          );

      final response = await http.get(
        uri,
        headers: {'Content-Type': 'application/json'},
      );
      final data = jsonDecode(response.body);
      print("API response for hashtag '$hashtag': $data");

      if (response.statusCode == 200) {
        return {
          'data': List<Map<String, dynamic>>.from(data['data'] ?? []),
          'total_pages': data['total_pages'] ?? 0,
          'page': data['page'] ?? page,
        };
      } else {
        print('Failed to fetch posts by hashtag: ${response.statusCode}');
      }
    } catch (e) {
      print('Error fetching posts by hashtag: $e');
    }

    return {'data': [], 'total_pages': 0, 'page': page};
  }

  static Future<bool> verifyPostCreated() async {
    try {
      final token = await _authService.getToken();
      final user = await _authService.getParentUser();

      if (token == null || user == null) {
        print('User not authenticated');
        return false;
      }

      // Wait a moment for server to finish processing
      await Future.delayed(const Duration(seconds: 2));

      // Fetch the user's most recent post and check if it's within last 2 minutes
      final posts = await getPosts(token: token, userId: user['id'], limit: 1);

      if (posts.isNotEmpty) {
        final latest = posts.first;
        final postDate = DateTime.parse(latest['post_date']);
        final diff = DateTime.now().difference(postDate);
        return diff.inMinutes < 2;
      }
    } catch (_) {}
    return false;
  }

  static Future<Map<String, dynamic>?> getPostById(
    String id,
    String userId,
  ) async {
    try {
      final uri = Uri.parse('$_baseUrl/get-post?post_id=$id&user_id=$userId');
      final response = await http.get(
        uri,
        headers: {'Content-Type': 'application/json'},
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['data'];
      } else {
        print('Failed to load post: ${response.statusCode}');
        return null;
      }
    } catch (e) {
      print('Error fetching post: $e');
      return null;
    }
  }

  static Future<List<Map<String, dynamic>>> loadLikes({
    required String postId,
  }) async {
    try {
      final uri = Uri.parse('$_baseUrl/wp-json/app/v1/post-likes/$postId');

      final response = await http.get(
        uri,
        headers: {'Content-Type': 'application/json'},
      );
      final data = jsonDecode(response.body);
      print(data);

      if (response.statusCode == 200) {
        return List<Map<String, dynamic>>.from(data);
      } else {
        print('Failed to fetch likes: ${response.statusCode}');
      }
    } catch (e) {
      print('Error fetching likes: $e');
    }

    return [];
  }

  /// Everybody who reposted a post, newest first.
  ///
  /// The whole list, not only the people the reader follows - that
  /// shorter list is the row of faces on the card, and comes down with
  /// the post itself.
  static Future<List<Map<String, dynamic>>> loadReposts({
    required String postId,
  }) async {
    try {
      final response = await http.get(
        Uri.parse('$_baseUrl/wp-json/app/v1/post-reposts/$postId'),
        headers: {'Content-Type': 'application/json'},
      );

      if (response.statusCode != 200) {
        debugPrint('Failed to fetch reposts: ${response.statusCode}');
        return [];
      }

      final data = jsonDecode(response.body);

      // A list, or nothing. An error shape drawn as an empty list is
      // "no reposts yet", which is not what happened.
      return data is List
          ? data
                .whereType<Map>()
                .map((r) => Map<String, dynamic>.from(r))
                .toList()
          : [];
    } catch (e) {
      debugPrint('Error fetching reposts: $e');
      return [];
    }
  }

  /// The poll on a post, or null when it has none.
  ///
  /// Asked for by the comments sheet rather than carried on the post: the feed
  /// query is left alone, and a post with no poll costs one small call that
  /// answers null.
  static Future<PostPoll?> fetchPostPoll(int postId) async {
    try {
      final token = await _authService.getToken();

      final response = await http
          .get(
            Uri.parse(
              '$_baseUrl/wp-json/app/v2/post-poll',
            ).replace(queryParameters: {'post_id': '$postId'}),
            headers: {if (token != null) 'Authorization': 'Bearer $token'},
          )
          .timeout(const Duration(seconds: 12));

      if (response.statusCode != 200) return null;

      final body = json.decode(response.body);
      final poll = body is Map ? body['poll'] : null;

      if (poll is! Map) return null;

      return PostPoll.fromJson(Map<String, dynamic>.from(poll));
    } catch (_) {
      // A poll that will not load is not worth breaking the comments over.
      return null;
    }
  }

  /// Votes, and returns the poll as the server settled it.
  ///
  /// The server's copy rather than a guess: a vote cannot be changed, so if
  /// one was already cast this comes back showing that one instead of
  /// pretending the tap counted.
  static Future<PostPoll> votePostPoll({
    required int postId,
    required int optionId,
  }) async {
    final token = await _authService.getToken();
    if (token == null) throw Exception('You need to be signed in to vote.');

    final response = await http
        .post(
          Uri.parse('$_baseUrl/wp-json/app/v2/post-poll/vote'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $token',
          },
          body: json.encode({'post_id': postId, 'option_id': optionId}),
        )
        .timeout(const Duration(seconds: 15));

    final body = json.decode(response.body);

    if (response.statusCode != 200 || body is! Map || body['poll'] is! Map) {
      final message = body is Map && body['message'] != null
          ? '${body['message']}'
          : 'Could not record your vote. Try again in a moment.';
      throw Exception(message);
    }

    return PostPoll.fromJson(Map<String, dynamic>.from(body['poll']));
  }

  /// Who voted for what. The post's author only — the server refuses
  /// anybody else, and the app only offers it when the poll says is_author.
  static Future<List<PollVoter>> fetchPollVoters(int postId) async {
    final token = await _authService.getToken();
    if (token == null) return const [];

    final response = await http
        .get(
          Uri.parse(
            '$_baseUrl/wp-json/app/v2/post-poll/voters',
          ).replace(queryParameters: {'post_id': '$postId'}),
          headers: {'Authorization': 'Bearer $token'},
        )
        .timeout(const Duration(seconds: 15));

    if (response.statusCode != 200) {
      final body = json.decode(response.body);
      throw Exception(
        body is Map && body['message'] != null
            ? '${body['message']}'
            : 'Could not load the votes.',
      );
    }

    final body = json.decode(response.body);
    final list = body is Map ? body['voters'] as List? : null;

    return (list ?? const [])
        .whereType<Map>()
        .map((e) => PollVoter.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  /// Whether a typed registration may be tagged at all.
  ///
  /// The vehicle search returns nothing both for a car nobody has registered
  /// here and for one whose owner has turned tagging off — the first is fine
  /// to tag as a plain plate, the second is not, and from the client the two
  /// answers look identical. Without asking, the app offered to tag a plate
  /// its owner had explicitly opted out of.
  ///
  /// True on any failure. The server refuses the tag regardless, so a network
  /// blip should not block tagging a car nobody has opted out of.
  static Future<bool> isPlateTaggable(String registration) async {
    final plate = registration.trim();
    if (plate.isEmpty) return true;

    try {
      final token = await _authService.getToken();
      if (token == null) return true;

      final response = await http
          .get(
            Uri.parse(
              '$_baseUrl/wp-json/app/v2/plate-taggable',
            ).replace(queryParameters: {'registration': plate}),
            headers: {'Authorization': 'Bearer $token'},
          )
          .timeout(const Duration(seconds: 8));

      if (response.statusCode != 200) return true;

      final body = json.decode(response.body);
      return body is Map ? body['taggable'] != false : true;
    } catch (_) {
      return true;
    }
  }

  /// Runs one pass of the vehicle scan over a post's images.
  ///
  /// Incremental: each image is a model round trip, so the server does a
  /// handful per call. Keep calling while `done` is false. Every response
  /// carries all suggestions found so far, so stopping early still leaves
  /// something usable.
  ///
  /// `available` is false where the site has no AI library installed.
  static Future<Map<String, dynamic>> scanPost({
    required int postId,
    int limit = 4,
  }) async {
    final token = await _authService.getToken();
    if (token == null) throw Exception('Not signed in');

    final response = await http.post(
      Uri.parse('$_baseUrl/wp-json/app/v2/posts/scan'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: json.encode({'post_id': postId, 'limit': limit}),
    );

    // A 404 means this build of the API predates the endpoint — a deployment
    // state, not a failure of the post, and reported as its own thing.
    if (response.statusCode == 404) {
      throw Exception('Photo scanning is not available on the server yet');
    }

    if (response.statusCode != 200) {
      throw Exception('Scan failed (${response.statusCode})');
    }

    return Map<String, dynamic>.from(json.decode(response.body) as Map);
  }

  /// Searches for something to tag: users, vehicles (by registration) or
  /// events.
  ///
  /// [excludeUserId] is left out of the results — the server uses it for the
  /// "not yourself" rule. Omit it to exclude nobody, which is what a gallery
  /// wants: the person who shot it may well be in the photos.
  static Future<List<Map<String, dynamic>>> fetchTaggableEntities({
    required String search,
    required String entityType,
    required List<TaggedEntity> taggedEntities,
    int? excludeUserId,
  }) async {
    String endpoint;

    switch (entityType) {
      case 'car':
        endpoint = '/wp-json/app/v1/get-taggable-vehicles';
        break;
      case 'events':
        endpoint = '/wp-json/app/v1/get-taggable-events';
        break;
      case 'users':
      default:
        endpoint = '/wp-json/app/v1/get-taggable-entities';
        break;
    }

    try {
      final response = await http.post(
        Uri.parse('$_baseUrl$endpoint'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({
          'search': search,
          // The server casts this with %d, so 0 excludes nobody. It used to
          // send the literal string 'USER_ID', which cast to 0 — meaning the
          // "exclude yourself" rule has never actually applied. Kept as 0 by
          // default so existing callers behave exactly as before.
          'user_id': excludeUserId ?? 0,
          'tagged_entities': taggedEntities.map((e) => e.toJson()).toList(),
        }),
      );

      final data = json.decode(response.body);
      print(data);
      if (response.statusCode == 200) {
        return List<Map<String, dynamic>>.from(data);
      }
      return [];
    } catch (e) {
      print('Error fetching taggable entities: $e');
      return [];
    }
  }

  /// The empty answer, typed. A bare const [] in a record field
  /// infers as `List<dynamic>` and will not fit the return type.
  static const List<Map<String, dynamic>> _noTagTargets = [];

  /// Vehicles and people, in one search.
  ///
  /// Backs the Vehicles & Users card on the tagging screen. The server
  /// matches a registration by prefix and a person by handle or
  /// display name, and a username match returns BOTH the person and
  /// the cars in their garage - see dl_tag_search in tag.php.
  ///
  /// Dream cars are never in the answer. A photograph cannot contain a
  /// car somebody has not got.
  ///
  /// Returns two empty lists on any failure. A tagging search that
  /// throws would take out the whole sheet, and the local list of the
  /// user's own garage is still usable without it.
  static Future<
    ({List<Map<String, dynamic>> users, List<Map<String, dynamic>> vehicles})
  >
  searchTagTargets({required String query, required int userId}) async {
    List<Map<String, dynamic>> listOf(dynamic raw) => (raw is List)
        ? raw
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList()
        : <Map<String, dynamic>>[];

    try {
      final response = await http.post(
        Uri.parse('$_baseUrl/wp-json/app/v2/tag-search'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({'search': query, 'user_id': userId}),
      );

      if (response.statusCode != 200) {
        return (users: _noTagTargets, vehicles: _noTagTargets);
      }

      final data = json.decode(response.body);

      if (data is! Map) return (users: _noTagTargets, vehicles: _noTagTargets);

      return (
        users: listOf(data['users']),
        vehicles: listOf(data['vehicles']),
      );
    } catch (e) {
      debugPrint('[PostsAPI] tag search failed: $e');

      return (users: _noTagTargets, vehicles: _noTagTargets);
    }
  }

  static Future<String?> _uploadVideoToCloudflare(
    XFile videoFile, {
    Function(double progress)? onProgress,
  }) async {
    // Tell iOS to keep running even if app is backgrounded
    const backgroundChannel = MethodChannel('com.drivelife/background_task');
    String? taskId;

    if (Platform.isIOS) {
      taskId = await backgroundChannel.invokeMethod('beginBackgroundTask');
    }

    try {
      final user = await _authService.getParentUser();
      if (user == null) {
        throw Exception('User not authenticated');
      }

      final fileSize = await videoFile.length();
      print(
        'Uploading video: ${(fileSize / 1024 / 1024).toStringAsFixed(1)}MB',
      );

      // ── Step 1: Get direct upload URL from your server ──────
      final fileName =
          'video_${user['id']}_${DateTime.now().millisecondsSinceEpoch}.mp4';
      // Base64 encode the filename for TUS metadata
      // final fileNameB64 = base64Encode(utf8.encode(fileName));

      final urlResponse = await http.post(
        Uri.parse('$_baseUrl/wp-json/app/v2/create-stream-upload'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'file_size': fileSize,
          'file_name': fileName, // ← send to server too
        }),
      );
      if (urlResponse.statusCode != 200) {
        throw Exception('Failed to get upload URL: ${urlResponse.statusCode}');
      }

      final urlData = jsonDecode(urlResponse.body);
      final uploadUrl = urlData['upload_url'] as String;
      final streamId = urlData['stream_id'] as String;

      print('Got CF upload URL, stream ID: $streamId');

      // ── Step 2: Upload directly to Cloudflare via TUS ───────
      final client = TusClient(
        videoFile,
        store: TusMemoryStore(),
        maxChunkSize: 5 * 1024 * 1024, // 5MB chunks — TUS handles resuming
      );

      int retryCount = 0;
      const maxRetries = 3;

      while (retryCount < maxRetries) {
        try {
          await client.upload(
            uri: Uri.parse(uploadUrl),
            headers: {},
            onProgress: (double progress, Duration eta) {
              final clamped = (progress / 100).clamp(0.0, 1.0);
              onProgress?.call(clamped);
            },
            onComplete: () {
              onProgress?.call(1.0);
              print('Video upload complete: $streamId');
            },
          );
          break; // success — exit retry loop
        } catch (e) {
          retryCount++;
          print('TUS upload attempt $retryCount failed: $e');
          if (retryCount >= maxRetries) rethrow;
          await Future.delayed(Duration(seconds: 2 * retryCount)); // backoff
        }
      }

      return streamId; // ← return CF stream ID, same as before
    } catch (e) {
      print('Error uploading video to Cloudflare: $e');
      rethrow;
    } finally {
      // Always end the background task
      if (Platform.isIOS && taskId != null) {
        await backgroundChannel.invokeMethod('endBackgroundTask', {
          'taskId': taskId,
        });
      }
    }
  }

  static Future<String?> _uploadImageToCloudflare(
    File imageFile, {
    Function(double progress)? onProgress,
  }) async {
    try {
      // Step 1: Get direct upload URL from your server
      final urlResponse = await http.post(
        Uri.parse('$_baseUrl/wp-json/app/v2/create-image-upload'),
        headers: {'Content-Type': 'application/json'},
      );
      final urlData = jsonDecode(urlResponse.body);
      print('Got CF image upload URL response: $urlData');

      if (urlResponse.statusCode != 200) {
        throw Exception('Failed to get image upload URL');
      }

      final uploadUrl = urlData['upload_url'] as String;
      final imageId = urlData['image_id'] as String;

      // Step 2: Upload directly to Cloudflare Images as multipart
      final request = http.MultipartRequest('POST', Uri.parse(uploadUrl));
      final stream = http.ByteStream(imageFile.openRead());
      final length = await imageFile.length();

      request.files.add(
        http.MultipartFile(
          'file',
          stream,
          length,
          filename: imageFile.path.split('/').last,
        ),
      );

      onProgress?.call(0.3); // CF uploads are fast, fake a progress tick

      final streamed = await request.send();
      final response = await http.Response.fromStream(streamed);

      if (response.statusCode != 200) {
        throw Exception('CF image upload failed: ${response.statusCode}');
      }

      onProgress?.call(1.0);

      // Returns the image ID — build your delivery URL from this
      return imageId;
    } catch (e) {
      print('Error uploading image to Cloudflare: $e');
      rethrow;
    }
  }

  /// Upload media files using chunk upload utility
  static Future<List<Map<String, dynamic>>> uploadMediaFiles({
    required List<MediaItem> mediaList,
    required int userId,
    Function(int current, int total, double percentage)? onProgress,
  }) async {
    final uploadedMedia = <Map<String, dynamic>>[];

    for (int i = 0; i < mediaList.length; i++) {
      final media = mediaList[i];

      try {
        String? mediaId;

        if (media.isVideo) {
          // ↓ Direct TUS upload to Cloudflare — no base64, no WordPress middleman
          mediaId = await _uploadVideoToCloudflare(
            XFile(media.file.path),
            onProgress: (progress) {
              final overall = (i + progress) / mediaList.length;
              onProgress?.call(i, mediaList.length, overall);
            },
          );
        } else {
          mediaId = await _uploadImageToCloudflare(
            media.file,
            onProgress: (progress) {
              final overall = (i + progress) / mediaList.length;
              onProgress?.call(i, mediaList.length, overall);
            },
          );

          // // Images stay on existing chunk upload (already working fine)
          // final bytes = await media.file.readAsBytes();
          // final base64String = base64Encode(bytes);
          // final extension = media.file.path.split('.').last.toLowerCase();
          // final mimeType = _getMimeType(extension, false);
          // final base64Image = 'data:$mimeType;base64,$base64String';

          // mediaId = await ChunkUploadUtility.uploadAndGetUrl(
          //   base64Image: base64Image,
          //   userId: userId,
          //   type: 'post',
          //   onProgress: (current, total, percentage) {
          //     final overall = (i + percentage) / mediaList.length;
          //     onProgress?.call(i, mediaList.length, overall);
          //   },
          // );// Images stay on existing chunk upload (already working fine)
          // final bytes = await media.file.readAsBytes();
          // final base64String = base64Encode(bytes);
          // final extension = media.file.path.split('.').last.toLowerCase();
          // final mimeType = _getMimeType(extension, false);
          // final base64Image = 'data:$mimeType;base64,$base64String';

          // mediaId = await ChunkUploadUtility.uploadAndGetUrl(
          //   base64Image: base64Image,
          //   userId: userId,
          //   type: 'post',
          //   onProgress: (current, total, percentage) {
          //     final overall = (i + percentage) / mediaList.length;
          //     onProgress?.call(i, mediaList.length, overall);
          //   },
          // );
        }

        if (mediaId != null) {
          uploadedMedia.add({
            'url': mediaId,
            'type': media.isVideo ? 'video' : 'image',
            'mime': _getMimeType(
              media.file.path.split('.').last.toLowerCase(),
              media.isVideo,
            ),
            'height': media.height,
            'width': media.width,
            'server': 'cloudflare',
            // On the entry, not in a parallel array: a failed upload is
            // skipped, so the lists would drift apart and the server
            // would file one photo's coordinates against another.
            if (media.meta != null) 'meta': media.meta,
          });
        }
      } catch (e) {
        print('Error uploading media $i: $e');
        await AppLogger.logError(
          error: e.toString(),
          context:
              'PostsAPI.uploadMediaFiles - failed to upload media ${i + 1} of ${mediaList.length}',
          meta: {
            'media_index': i,
            'total_media': mediaList.length,
            'is_video': media.isVideo,
            'file_size': await media.file.length(),
          },
        );

        final errorStr = e.toString();

        // Bad file descriptor = app was backgrounded/killed mid-request
        // The post may have actually succeeded — verify before showing error
        if (errorStr.contains('Bad file descriptor') ||
            errorStr.contains('ClientException')) {
          final postExists = await verifyPostCreated();
          if (postExists) {
            return uploadedMedia;
          }
        }

        throw Exception('Failed to upload media ${i + 1}');
      }
    }

    return uploadedMedia;
  }

  static String _getMimeType(String extension, bool isVideo) {
    if (isVideo) {
      switch (extension) {
        case 'mp4':
          return 'video/mp4';
        case 'mov':
          return 'video/quicktime';
        case 'avi':
          return 'video/x-msvideo';
        default:
          return 'video/mp4';
      }
    } else {
      switch (extension) {
        case 'jpg':
        case 'jpeg':
          return 'image/jpeg';
        case 'png':
          return 'image/png';
        case 'gif':
          return 'image/gif';
        case 'webp':
          return 'image/webp';
        default:
          return 'image/jpeg';
      }
    }
  }

  /// Create post
  static Future<Map<String, dynamic>> createPost({
    required int userId,
    required List<Map<String, dynamic>> media,
    required String caption,

    /// The car, when this post is a spot. Null for an ordinary post.
    ///
    /// The server treats a non-null value as "this IS a spot" — there
    /// is no separate flag, so sending an empty string here would make
    /// every post a spot of nothing. Hence null, never ''.
    String? spottedVehicle,
    Map<String, dynamic>? location,
    String? linkType,
    String? linkUrl,
    dynamic associationId,
    String? associationType,
    List<Map<String, dynamic>>? mentionedUsers,
    List<Map<String, dynamic>>? mentionedHashtags,
    String? newsContent, // Add news content parameter
    /// {question, options: [..]} when the composer attached a poll.
    Map<String, dynamic>? poll,
  }) async {
    try {
      final body = {
        'user_id': userId.toString(),
        'caption': caption,
        if (spottedVehicle != null && spottedVehicle.trim().isNotEmpty)
          'spotted_vehicle': spottedVehicle.trim(),
        'media': json.encode(media),
      };

      if (location != null) {
        body['location'] = json.encode(location);
      }

      if (linkType != null && linkUrl != null) {
        body['asc_link_type'] = linkType;
        body['asc_link'] = linkUrl;
      }

      if (newsContent != null) {
        body['news_content'] = newsContent;
      }

      if (associationId != null && associationType != null) {
        if (associationType != 'car') {
          body['association_id'] = associationId.toString();
          body['association_type'] = associationType;
        }
      }

      if (mentionedUsers != null && mentionedUsers.isNotEmpty) {
        body['mentioned_users'] = json.encode(mentionedUsers);
      }

      if (mentionedHashtags != null && mentionedHashtags.isNotEmpty) {
        body['mentioned_hashtags'] = json.encode(mentionedHashtags);
      }

      // Only sent when there is one, so a post without a poll is byte for
      // byte the request it was before.
      if (poll != null) {
        body['poll'] = json.encode(poll);
      }

      final response = await http.post(
        Uri.parse('$_baseUrl/wp-json/app/v1/create-post'),
        headers: {'Content-Type': 'application/x-www-form-urlencoded'},
        body: body,
      );

      final data = json.decode(response.body);
      if (response.statusCode == 200) {
        if (data['error'] != null) {
          throw Exception(data['error']);
        }

        return data;
      } else {
        throw Exception('Failed to create post: ${response.statusCode}');
      }
    } catch (e) {
      print('Error creating post: $e');
      await AppLogger.logError(
        error: e.toString(),
        context: 'PostsAPI.createPost',
        meta: {
          'user_id': userId,
          'media_count': media.length,
          'has_location': location != null,
          'has_link': linkType != null && linkUrl != null,
          'association_type': associationType,
          'mentioned_users_count': mentionedUsers?.length ?? 0,
          'mentioned_hashtags_count': mentionedHashtags?.length ?? 0,
        },
      );
      rethrow;
    }
  }

  /// Sets the place on an already-published post.
  ///
  /// An empty [name] clears it, which is what removing the chip and
  /// tapping Share has to mean.
  static Future<void> setPostLocation({
    required int postId,
    required String name,
    double? latitude,
    double? longitude,
    /// 'venue' or 'track', so the post joins to the place rather than
    /// only naming it. Anything else is stored as a plain location.
    String kind = '',
    String placeId = '',
  }) async {
    final token = await _authService.getToken();
    if (token == null) throw Exception('Not signed in');

    final response = await http
        .post(
          Uri.parse('$_baseUrl/wp-json/app/v2/posts/$postId/location'),
          headers: {
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $token',
          },
          body: jsonEncode({
            'name': name,
            if (latitude != null) 'lat': latitude,
            if (longitude != null) 'lng': longitude,
            if (kind.isNotEmpty) 'kind': kind,
            if (placeId.isNotEmpty) 'place_id': placeId,
          }),
        )
        .timeout(const Duration(seconds: 12));

    if (response.statusCode != 200) {
      throw Exception('Could not save the location (${response.statusCode})');
    }
  }

  /// What this post's photos were near, from the metadata sent with it.
  ///
  /// The first call turns the stored coordinates into place and event
  /// ids and erases the coordinates; later calls read what was kept.
  ///
  /// Never throws. No suggestions is the same thing the user sees when
  /// the photos genuinely had no location, and is not worth interrupting
  /// an already-published post for.
  static Future<TagSuggestions> postTagSuggestions(int postId) async {
    try {
      final token = await _authService.getToken();
      if (token == null) return TagSuggestions.empty;

      final response = await http
          .get(
            Uri.parse('$_baseUrl/wp-json/app/v2/posts/$postId/tag-suggestions'),
            headers: {'Authorization': 'Bearer $token'},
          )
          .timeout(const Duration(seconds: 12));

      if (response.statusCode != 200) {
        debugPrint('[TagSuggestions] post $postId: ${response.statusCode}');
        return TagSuggestions.empty;
      }

      final body = jsonDecode(response.body);

      if (body is! Map || body['success'] != true) return TagSuggestions.empty;

      return TagSuggestions.fromMap(Map<String, dynamic>.from(body));
    } catch (e) {
      debugPrint('[TagSuggestions] post lookup failed: $e');
      return TagSuggestions.empty;
    }
  }

  /// What was near a photo when it was taken.
  ///
  /// [takenOn] is the photo's own capture date, and without it the
  /// server returns no events at all rather than guessing at today — a
  /// photo from last summer has nothing to do with this afternoon.
  ///
  /// Never throws. A failed lookup means no suggestions, which is the
  /// same thing the user sees when a photo genuinely has no location,
  /// and is not worth interrupting a published post for.
  static Future<TagSuggestions> tagSuggestions({
    required double latitude,
    required double longitude,
    DateTime? takenOn,
  }) async {
    try {
      final query = <String, String>{
        'lat': latitude.toStringAsFixed(6),
        'lng': longitude.toStringAsFixed(6),
        if (takenOn != null)
          'taken_on':
              '${takenOn.year.toString().padLeft(4, '0')}-'
              '${takenOn.month.toString().padLeft(2, '0')}-'
              '${takenOn.day.toString().padLeft(2, '0')}',
      };

      final uri = Uri.parse(
        '$_baseUrl/wp-json/app/v2/post/tag-suggestions',
      ).replace(queryParameters: query);

      final response = await http
          .get(uri)
          .timeout(const Duration(seconds: 8));

      if (response.statusCode != 200) {
        debugPrint('[TagSuggestions] server said ${response.statusCode}');
        return TagSuggestions.empty;
      }

      final body = jsonDecode(response.body);

      if (body is! Map || body['success'] != true) return TagSuggestions.empty;

      return TagSuggestions.fromMap(Map<String, dynamic>.from(body));
    } catch (e) {
      debugPrint('[TagSuggestions] lookup failed: $e');
      return TagSuggestions.empty;
    }
  }

  /// Add tags to post
  static Future<Map<String, dynamic>?> addTagsForPost({
    required int userId,
    required int postId,
    required List<TaggedEntity> tags,
  }) async {
    try {
      final tagsJson = tags
          .map(
            (tag) => {
              'x': tag.x ?? 0.5,
              'y': tag.y ?? 0.5,
              'index': tag.index,
              'label': tag.label,
              'type': tag.type,
              'id': tag.id,
              // Always present, empty for a person: the server indexes this
              // key for car tags whether or not it holds anything.
              'registration': tag.registration,
              // The photo, where the caller knows which one. Beats `index`,
              // which is only as good as both sides agreeing on the order.
              if (tag.mediaId != null) 'media_id': tag.mediaId,
            },
          )
          .toList();

      final response = await http.post(
        Uri.parse('$_baseUrl/wp-json/app/v1/add-tags'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({
          'user_id': userId,
          'post_id': postId,
          'tags': tagsJson,
        }),
      );

      if (response.statusCode == 200) {
        return json.decode(response.body);
      }
      return null;
    } catch (e) {
      print('Error adding tags: $e');
      return null;
    }
  }

  /// The tags currently on a post.
  ///
  /// Each row carries its own `tag_id`, which is what [removePostTag] takes —
  /// listing tags without it meant they could be read but never removed.
  static Future<List<Map<String, dynamic>>> fetchPostTags({
    required int postId,
  }) async {
    // Signed, because the answer depends on who is asking: a plate matching
    // no garage comes back only for the post's own author, who is the only
    // person able to do anything about it.
    final token = await AuthService().getToken();

    // GET, not POST. The route is registered for GET only, and WordPress
    // answers a method it does not have on a path with a 404 — which reads as
    // "no such endpoint" rather than "wrong verb".
    final response = await http.get(
      Uri.parse(
        '$_baseUrl/wp-json/app/v1/get-post-tags',
      ).replace(queryParameters: {'post_id': '$postId'}),
      headers: {if (token != null) 'Authorization': 'Bearer $token'},
    );

    if (response.statusCode != 200) {
      throw Exception('Could not load tags (${response.statusCode})');
    }

    final body = json.decode(response.body);

    // A post with no tags answers with an object rather than a list, which is
    // a shape difference rather than a failure.
    if (body is! List) return const [];

    return body
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  /// Removes one tag from a post.
  ///
  /// The server allows this for the post's author and for the person the tag
  /// is about, and nobody else.
  static Future<void> removePostTag({required int tagId}) async {
    final token = await AuthService().getToken();

    final response = await http.post(
      Uri.parse('$_baseUrl/wp-json/app/v1/remove-post-tag'),
      headers: {
        'Content-Type': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
      },
      body: json.encode({'tag_id': tagId}),
    );

    final body = response.body.isEmpty ? null : json.decode(response.body);

    if (response.statusCode != 200 ||
        (body is Map && body['success'] == false)) {
      throw Exception(
        (body is Map ? body['message']?.toString() : null) ??
            'Could not remove the tag',
      );
    }
  }

  /// Delete post
  static Future<bool> deletePost({
    required String postId,
    required String userId,
  }) async {
    try {
      final token = await _authService.getToken();
      if (token == null) {
        print('No auth token found');
        return false;
      }

      final uri = Uri.parse('$_baseUrl/wp-json/app/v1/delete-post');

      final response = await http.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode({'user_id': userId, 'post_id': postId}),
      );

      if (response.statusCode == 200) {
        return true;
      } else {
        print('Failed to delete post: ${response.statusCode}');
        return false;
      }
    } catch (e) {
      print('Error deleting post: $e');
      return false;
    }
  }

  static Future<Map<String, dynamic>?> updatePost({
    required int userId,
    required Map<String, dynamic> data,
  }) async {
    try {
      final url = Uri.parse('$_baseUrl/wp-json/app/v1/edit-post');

      final body = {'user_id': userId, ...data};

      print('Updating post with data: $body');

      final response = await http.post(
        url,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(body),
      );

      print('Response status: ${response.statusCode}');
      print('Response body: ${response.body}');

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);
        return responseData;
      } else {
        print('Error: ${response.statusCode} - ${response.body}');
        return null;
      }
    } catch (e) {
      print('Error updating post: $e');
      return null;
    }
  }
}
