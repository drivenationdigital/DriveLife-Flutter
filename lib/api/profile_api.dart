import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'dart:io';
import 'package:drivelife/models/user_model.dart';
import 'package:drivelife/services/auth_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:device_info_plus/device_info_plus.dart';
import 'package:drivelife/config/app_environment.dart';

class ProfileAPI {
  static String get _baseUrl => AppEnvironment.wordpressBase;
  static const _storage = FlutterSecureStorage();
  static final AuthService _authService = AuthService();

  /// Update user's last location
  static Future<Map<String, dynamic>?> updateLastLocation({
    required Map<String, double> coords,
    required int userId,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$_baseUrl/wp-json/app/v1/update-last-location'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({
          'coords': {
            'latitude': coords['latitude'],
            'longitude': coords['longitude'],
          },
          'user_id': userId,
        }),
      );

      print('🌍 Update location response: ${response.body}');

      final data = json.decode(response.body);

      if (response.statusCode != 200 && response.statusCode != 201) {
        return {
          'success': false,
          'message': data['message'] ?? 'Failed to update location',
          'code': data['code'] ?? 'update_error',
        };
      }

      return data;
    } catch (error) {
      return {
        'success': false,
        'message': 'Network error: ${error.toString()}',
        'code': 'network_error',
      };
    }
  }

  /// Stops this device receiving notifications for one account.
  ///
  /// ── WHY SIGNING OUT HAS TO SAY SO ───────────────────────────────
  ///
  /// A device token belongs to the app INSTALL, not to the account.
  /// Registering only ever turns a row ON, so without this call a
  /// phone keeps a live row for every account ever signed in on it —
  /// and a broadcast then sends that phone one push per account.
  ///
  /// Which is what five identical notifications on one lock screen
  /// was, and why pushes kept arriving for accounts signed out of
  /// weeks ago.
  ///
  /// Only this account's row is touched. Another account still signed
  /// in on the same phone keeps its notifications, which is the whole
  /// point of letting two be signed in at once.
  ///
  /// Never throws and never blocks the sign-out. Somebody leaving an
  /// account must leave it whatever the network is doing; the tidy
  /// cron catches a row this could not reach.
  static Future<void> releaseDeviceFromUser({
    required int userId,
    required String deviceToken,
  }) async {
    try {
      final response = await http.post(
        Uri.parse(
          '$_baseUrl/wp-json/expoapi/v1/set-associated-user-as-inactive',
        ),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'user_id': userId, 'device_id': deviceToken}),
      );

      debugPrint(
        '[Device] released from user $userId: ${response.statusCode}',
      );
    } catch (e) {
      debugPrint('[Device] could not release from user $userId: $e');
    }
  }

  static Future<Map<String, dynamic>?> associateDeviceWithUser({
    required int userId,
    required String deviceToken,
  }) async {
    try {
      final uri = Uri.parse(
        '$_baseUrl/wp-json/expoapi/v1/associate-user-with-device',
      );

      final deviceType = Platform.isAndroid
          ? 'android'
          : Platform.isIOS
          ? 'ios'
          : 'unknown';

      final deviceInfoPlugin = DeviceInfoPlugin();
      String deviceName = 'Unknown Device';

      if (Platform.isAndroid) {
        final info = await deviceInfoPlugin.androidInfo;
        // e.g. "Samsung Galaxy S21"
        deviceName = '${info.manufacturer} ${info.model}';
      } else if (Platform.isIOS) {
        final info = await deviceInfoPlugin.iosInfo;
        // e.g. "Mark's iPhone 12 Pro Max"
        deviceName =
            info.name; // this is the device name set by the user in Settings
      }

      final response = await http.post(
        uri,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'user_id': userId,
          'device_id': deviceToken,
          'device_type': deviceType,
          'device_name': deviceName,

          // Minutes from UTC, so the daily games can open on this
          // phone's clock rather than the server's. Read fresh on
          // every call on purpose: it changes when the clocks go
          // back and when the person flies somewhere, neither of
          // which the app is told about.
          //
          // inMinutes, not inHours: India is +5:30 and Nepal is
          // +5:45, and hours would round both to the wrong day
          // boundary.
          'tz_offset_minutes': DateTime.now().timeZoneOffset.inMinutes,
        }),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        print('✅ Device associated with user: $data');
        return data;
      } else {
        print('❌ Failed to associate device: ${response.statusCode}');
        return null;
      }
    } catch (e) {
      print('❌ Error associating device with user: $e');
      return null;
    }
  }

  /// Add user profile links
  static Future<Map<String, dynamic>?> addUserProfileLinks({
    required Map<String, String> link,
    required String type,
  }) async {
    try {
      final token = await _authService.getToken();
      if (token == null) {
        print('No auth token found');
        return null;
      }

      final uri = Uri.parse('$_baseUrl/wp-json/app/v1/add-profile-links');

      final response = await http.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode({'link': link, 'type': type}),
      );

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      } else {
        print('Failed to add profile link: ${response.statusCode}');
        return null;
      }
    } catch (e) {
      print('Error adding profile link: $e');
      return null;
    }
  }

  /// Update social links
  static Future<Map<String, dynamic>?> updateSocialLinks(
    Map<String, String> links,
  ) async {
    try {
      final token = await _authService.getToken();
      if (token == null) {
        print('No auth token found');
        return null;
      }

      final uri = Uri.parse('$_baseUrl/wp-json/app/v1/update-social-links');

      final response = await http.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode({'links': links}),
      );

      final data = jsonDecode(response.body);
      if (response.statusCode == 200) {
        return data;
      } else {
        print('Failed to update social links: ${response.statusCode}');
        return null;
      }
    } catch (e) {
      print('Error updating social links: $e');
      return null;
    }
  }

  /// Remove profile link
  static Future<bool> removeProfileLink(String linkId) async {
    try {
      final token = await _authService.getToken();
      if (token == null) {
        print('No auth token found');
        return false;
      }

      final uri = Uri.parse('$_baseUrl/wp-json/app/v1/remove-profile-link');

      final response = await http.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode({'link_id': linkId}),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        return data['error'] == null;
      }
      return false;
    } catch (e) {
      print('Error removing profile link: $e');
      return false;
    }
  }

  /// Update user details
  static Future<Map<String, dynamic>?> updateUserDetails({
    required Map<String, dynamic> details,
    bool emailChanged = false,
  }) async {
    try {
      final token = await _authService.getToken();
      if (token == null) {
        print('No auth token found');
        return null;
      }

      final uri = Uri.parse('$_baseUrl/wp-json/app/v1/update-user-details');

      final response = await http
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
            },
            body: jsonEncode({...details, 'email_changed': emailChanged}),
          )
          .timeout(
            const Duration(seconds: 30),
            onTimeout: () {
              throw Exception('Connection timed out');
            },
          );

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      } else {
        print('Failed to update user details: ${response.statusCode}');
        return null;
      }
    } catch (e) {
      print('Error updating user details: $e');
      rethrow;
    }
  }

  // Update user billing details
  static Future<Map<String, dynamic>?> updateUserBillingInfo({
    required BillingInfo billingDetails,
  }) async {
    try {
      final token = await _authService.getToken();
      final uri = Uri.parse('$_baseUrl/wp-json/app/v1/update-billing-info');

      final response = await http.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode({'billing_details': billingDetails.toJson()}),
      );

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      } else {
        print('Failed to update billing details: ${response.statusCode}');
        return null;
      }
    } catch (e) {
      print('Error updating billing details: $e');
      return null;
    }
  }

  /// Upload image in chunks to Cloudflare
  static Future<Map<String, dynamic>?> _uploadImageInChunks({
    required String base64Image,
    required int userId,
    required String type, // 'profile' or 'cover'
  }) async {
    try {
      const chunkSize = 500000; // 500KB chunks

      // Remove data URL prefix to get pure base64
      final parts = base64Image.split(',');
      final base64Data = parts.length > 1 ? parts[1] : base64Image;

      // Extract extension
      final extensionMatch = RegExp(
        r'data:image/(\w+);',
      ).firstMatch(base64Image);
      final extension = extensionMatch?.group(1) ?? 'jpg';

      // Generate filename
      final fileName =
          '${type}_${DateTime.now().millisecondsSinceEpoch}.$extension';

      // Calculate total chunks
      final totalChunks = (base64Data.length / chunkSize).ceil();

      Map<String, dynamic>? lastResponse;

      // Upload chunks sequentially
      for (int i = 0; i < totalChunks; i++) {
        final start = i * chunkSize;
        final end = (start + chunkSize < base64Data.length)
            ? start + chunkSize
            : base64Data.length;
        final chunk = base64Data.substring(start, end);

        final uri = Uri.parse(
          '$_baseUrl/wp-json/app/v1/upload-media-cloudflare-chunks',
        );

        final response = await http.post(
          uri,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'user_id': userId,
            'file_name': fileName,
            'chunk_index': i,
            'total_chunks': totalChunks,
            'chunk_data': chunk,
          }),
        );

        if (response.statusCode == 200) {
          final data = jsonDecode(response.body);

          if (data['success'] != true) {
            throw Exception(data['message'] ?? 'Chunk upload failed');
          }

          lastResponse = data;
        } else {
          throw Exception('Failed to upload chunk $i');
        }
      }

      return lastResponse;
    } catch (e) {
      print('Error uploading image in chunks: $e');
      rethrow;
    }
  }

  /// Update profile image
  static Future<Map<String, dynamic>?> updateProfileImageChunk({
    required String base64Image,
    int? userId,
  }) async {
    try {
      final token = await _authService.getToken();
      if (token == null && userId == null) {
        print('No auth token found');
        return null;
      }

      // Get user ID if not provided
      int? userIdToUse = userId;
      if (userIdToUse == null) {
        // TODO: Get from UserProvider or storage
        print('User ID required');
        return null;
      }

      // Upload image in chunks
      final uploadResult = await _uploadImageInChunks(
        base64Image: base64Image,
        userId: userIdToUse,
        type: 'profile',
      );

      if (uploadResult == null ||
          uploadResult['success'] != true ||
          uploadResult['media_id'] == null) {
        throw Exception('Failed to upload image');
      }

      final mediaUrl = uploadResult['media_id'][0]['url'];

      // Save media ID to profile
      final uri = Uri.parse('$_baseUrl/wp-json/app/v2/save-profile-media-id');

      final response = await http.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode({
          'user_id': userIdToUse,
          'media_id': mediaUrl,
          'type': 'profile',
        }),
      );

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      } else {
        print('Failed to save profile image: ${response.statusCode}');
        return null;
      }
    } catch (e) {
      print('Error updating profile image: $e');
      rethrow;
    }
  }

  /// Update cover image
  static Future<Map<String, dynamic>?> updateCoverImageChunk({
    required String base64Image,
    int? userId,
  }) async {
    try {
      final token = await _authService.getToken();
      if (token == null && userId == null) {
        print('No auth token found');
        return null;
      }

      // Get user ID if not provided
      int? userIdToUse = userId;
      if (userIdToUse == null) {
        // TODO: Get from UserProvider or storage
        print('User ID required');
        return null;
      }

      // Upload image in chunks
      final uploadResult = await _uploadImageInChunks(
        base64Image: base64Image,
        userId: userIdToUse,
        type: 'cover',
      );

      if (uploadResult == null ||
          uploadResult['success'] != true ||
          uploadResult['media_id'] == null) {
        throw Exception('Failed to upload image');
      }

      final mediaUrl = uploadResult['media_id'][0]['url'];

      // Save media ID to cover
      final uri = Uri.parse('$_baseUrl/wp-json/app/v2/save-cover-media-id');

      final response = await http.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode({
          'user_id': userIdToUse,
          'media_id': mediaUrl,
          'type': 'cover',
        }),
      );

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      } else {
        print('Failed to save cover image: ${response.statusCode}');
        return null;
      }
    } catch (e) {
      print('Error updating cover image: $e');
      rethrow;
    }
  }

  /// Get a direct CF upload URL from your server
  static Future<Map<String, dynamic>?> _getImageUploadUrl() async {
    final response = await http.post(
      Uri.parse('$_baseUrl/wp-json/app/v2/create-image-upload'),
      headers: {'Content-Type': 'application/json'},
    );

    if (response.statusCode != 200) {
      throw Exception('Failed to get image upload URL: ${response.statusCode}');
    }

    return jsonDecode(response.body);
  }

  /// Upload image bytes directly to Cloudflare Images
  static Future<String?> _uploadImageToCloudflare({
    required Uint8List imageBytes,
    required String uploadUrl,
    required String fileName,
  }) async {
    try {
      final request = http.MultipartRequest('POST', Uri.parse(uploadUrl));

      request.files.add(
        http.MultipartFile.fromBytes('file', imageBytes, filename: fileName),
      );

      final streamedResponse = await request.send();
      final response = await http.Response.fromStream(streamedResponse);

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        // Returns the CF image ID
        return data['result']?['id']?.toString();
      } else {
        throw Exception(
          'CF upload failed: ${response.statusCode} ${response.body}',
        );
      }
    } catch (e) {
      print('Error uploading image to Cloudflare: $e');
      rethrow;
    }
  }

  static Future<Map<String, dynamic>?> updateCoverImage({
    required File imageFile, // ← was String base64Image
    int? userId,
  }) async {
    try {
      final token = await _authService.getToken();
      if (token == null && userId == null) return null;
      if (userId == null) {
        print('User ID required');
        return null;
      }

      // ── Read bytes directly from file ────────────────────────
      final imageBytes = await imageFile.readAsBytes();
      final fileName =
          'cover_${userId}_${DateTime.now().millisecondsSinceEpoch}.jpg';

      // ── Get direct upload URL ────────────────────────────────
      final uploadUrlData = await _getImageUploadUrl();
      if (uploadUrlData == null) throw Exception('Failed to get upload URL');

      // ── Upload directly to Cloudflare ────────────────────────
      final imageId = await _uploadImageToCloudflare(
        imageBytes: imageBytes,
        uploadUrl: uploadUrlData['upload_url'],
        fileName: fileName,
      );

      if (imageId == null) throw Exception('Failed to upload image');

      // ── Save to profile (unchanged) ──────────────────────────
      final response = await http.post(
        Uri.parse('$_baseUrl/wp-json/app/v2/save-cover-media-id'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode({
          'user_id': userId,
          'media_id': imageId,
          'type': 'cover',
        }),
      );

      return response.statusCode == 200 ? jsonDecode(response.body) : null;
    } catch (e) {
      print('Error updating cover image: $e');
      rethrow;
    }
  }

  // Same change for profile image:
  static Future<Map<String, dynamic>?> updateProfileImage({
    required File imageFile, // ← was String base64Image
    int? userId,
  }) async {
    try {
      final token = await _authService.getToken();
      if (token == null && userId == null) return null;
      if (userId == null) {
        print('User ID required');
        return null;
      }

      final imageBytes = await imageFile.readAsBytes();
      final fileName =
          'profile_${userId}_${DateTime.now().millisecondsSinceEpoch}.jpg';

      final uploadUrlData = await _getImageUploadUrl();
      if (uploadUrlData == null) throw Exception('Failed to get upload URL');

      final imageId = await _uploadImageToCloudflare(
        imageBytes: imageBytes,
        uploadUrl: uploadUrlData['upload_url'],
        fileName: fileName,
      );

      if (imageId == null) throw Exception('Failed to upload image');

      final response = await http.post(
        Uri.parse('$_baseUrl/wp-json/app/v2/save-profile-media-id'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode({
          'user_id': userId,
          'media_id': imageId,
          'type': 'profile',
        }),
      );

      return response.statusCode == 200 ? jsonDecode(response.body) : null;
    } catch (e) {
      print('Error updating profile image: $e');
      rethrow;
    }
  }

  /// Update username
  static Future<Map<String, dynamic>?> updateUsername({
    required String username,
    int? userId,
    bool isRegistration = false,
  }) async {
    try {
      final token = await _authService.getToken();
      if (token == null && !isRegistration) {
        return {'success': false, 'message': 'Not authenticated'};
      }

      // Get user ID if not provided
      int? userIdToUse = userId;
      if (userIdToUse == null) {
        return {'success': false, 'message': 'User ID not provided'};
      }

      final uri = Uri.parse('$_baseUrl/wp-json/app/v1/update-username');

      final response = await http
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
            },
            body: jsonEncode({'user_id': userIdToUse, 'username': username}),
          )
          .timeout(
            const Duration(seconds: 30),
            onTimeout: () {
              throw Exception('Connection timed out');
            },
          );

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      } else {
        print('Failed to update username: ${response.statusCode}');
        return {'success': false, 'message': 'Failed to update username'};
      }
    } catch (e) {
      print('Error updating username: $e');
      rethrow;
    }
  }

  /// Update selected content IDs
  static Future<Map<String, dynamic>?> updateContentIds({
    required List<int> contentIds,
    required int userId,
  }) async {
    try {
      final uri = Uri.parse('$_baseUrl/wp-json/app/v1/update-selected-content');

      final response = await http.post(
        uri,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'user_id': userId, 'content_ids': contentIds}),
      );

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      } else {
        print('Failed to update content IDs: ${response.statusCode}');
        return null;
      }
    } catch (e) {
      print('Error updating content IDs: $e');
      return null;
    }
  }

  /// Update about user content IDs
  static Future<Map<String, dynamic>?> updateAboutUserIds({
    required List<int> contentIds,
    required int userId,
  }) async {
    try {
      final uri = Uri.parse('$_baseUrl/wp-json/app/v1/update-about-content');

      final response = await http.post(
        uri,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'user_id': userId, 'content_ids': contentIds}),
      );

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      } else {
        print('Failed to update about user IDs: ${response.statusCode}');
        return null;
      }
    } catch (e) {
      print('Error updating about user IDs: $e');
      return null;
    }
  }

  /// Update password
  static Future<Map<String, dynamic>?> updatePassword({
    required String newPassword,
    required String oldPassword,
  }) async {
    try {
      final token = await _authService.getToken();
      if (token == null) {
        print('No auth token found');
        return null;
      }

      final uri = Uri.parse('$_baseUrl/wp-json/app/v1/update-password');

      final response = await http
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
            },
            body: jsonEncode({
              'new_password': newPassword,
              'old_password': oldPassword,
            }),
          )
          .timeout(
            const Duration(seconds: 30),
            onTimeout: () {
              throw Exception('Connection timed out');
            },
          );

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      } else {
        print('Failed to update password: ${response.statusCode}');
        return null;
      }
    } catch (e) {
      print('Error updating password: $e');
      rethrow;
    }
  }

  /// Delete user account
  /// Deletes the account for good.
  ///
  /// ── ONE OF TWO PROOFS IS REQUIRED ────────────────────────────────
  ///
  /// Either [password], or [provider] plus [idToken] from a fresh
  /// Apple/Google sheet. The server accepts exactly one of those and
  /// rejects the call with no proof at all — the app's own token is
  /// deliberately not enough, because this is irreversible and takes
  /// the posts, garage and messages with it.
  ///
  /// The provider path exists because an account created with Apple or
  /// Google has a random password that has never been shown to anybody,
  /// so there is nothing for its owner to type.
  static Future<Map<String, dynamic>?> deleteUserAccount({
    required int userId,
    String? password,
    String? provider,
    String? idToken,
    String? authorizationCode,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('$_baseUrl/wp-json/app/v1/delete_account'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({
          'user_id': userId,
          // Only the proof actually being used is sent. An empty
          // password alongside a provider token would look to the
          // server like a failed password attempt.
          if (password != null && password.isNotEmpty) 'password': password,
          if (provider != null && idToken != null && idToken.isNotEmpty) ...{
            'provider': provider,
            'id_token': idToken,
          },
          // Apple only, and only so the server can hand the grant back
          // after the account is gone — guideline 5.1.1(v). It is not a
          // credential for anything else: single-use, minutes-long, and
          // never accepted as proof of identity.
          if (authorizationCode != null && authorizationCode.isNotEmpty)
            'authorization_code': authorizationCode,
        }),
      );

      final data = json.decode(response.body);

      if (response.statusCode != 200 && response.statusCode != 201) {
        return {
          'success': false,
          'message': data['message'] ?? 'Failed to delete account',
          'code': data['code'] ?? 'delete_error',
        };
      }

      return data;
    } catch (error) {
      return {
        'success': false,
        'message':
            'Oops, unable to delete your account. Please try again later.',
        'code': 'network_error',
      };
    }
  }
}
