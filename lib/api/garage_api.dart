import 'package:drivelife/api/cloudflare_images.dart';
import 'dart:async';
import 'dart:convert';
import 'package:drivelife/services/auth_service.dart';
import 'package:flutter/foundation.dart';
import 'package:drivelife/utils/chunk_upload_utility.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:drivelife/config/app_environment.dart';
import 'package:drivelife/models/vehicle_guess.dart';
import 'package:drivelife/services/app_error_logger.dart';

class GarageAPI {
  static String get _apiUrl => AppEnvironment.wordpressBase;
  static const FlutterSecureStorage _storage = FlutterSecureStorage();
  static final AuthService _authService = AuthService();

  /// Get authorization headers
  static Future<Map<String, String>> _getHeaders() async {
    final headers = {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    };

    final authToken = await _authService.getToken();

    if (authToken != null && authToken.isNotEmpty) {
      headers['Authorization'] = 'Bearer $authToken';
    }

    return headers;
  }

  /// Photos already on the site showing this vehicle's plate.
  ///
  /// The scan records every plate it reads whether or not a garage matched at
  /// the time, so a car added today may already appear in photos taken months
  /// ago. Read-only: [claimPhotoMatches] is what attaches them.
  ///
  /// Quiet on failure — this is a bonus offered after adding a vehicle, and an
  /// error over it would make a successful add look like it went wrong.
  static Future<Map<String, dynamic>> fetchPhotoMatches({
    required int garageId,
  }) async {
    try {
      final headers = await _getHeaders();

      final response = await http.get(
        Uri.parse(
          '$_apiUrl/wp-json/app/v2/garage/photo-matches',
        ).replace(queryParameters: {'garage_id': '$garageId'}),
        headers: headers,
      );

      if (response.statusCode != 200) return const {'total': 0};

      final body = jsonDecode(response.body);
      return body is Map ? Map<String, dynamic>.from(body) : const {'total': 0};
    } catch (_) {
      return const {'total': 0};
    }
  }

  /// Attaches those photos to the vehicle.
  ///
  /// Separate from the count because a registration typed into a form is not
  /// proof of ownership — appearing in other people's photos has to be asked
  /// for, not done automatically to whoever's plate was entered.
  static Future<int> claimPhotoMatches({required int garageId}) async {
    final headers = await _getHeaders();

    final response = await http.post(
      Uri.parse('$_apiUrl/wp-json/app/v2/garage/claim-photos'),
      headers: headers,
      body: jsonEncode({'garage_id': garageId}),
    );

    final body = jsonDecode(response.body);

    if (response.statusCode != 200 ||
        (body is Map && body['success'] != true)) {
      throw Exception(
        (body is Map ? body['message']?.toString() : null) ??
            'Could not add these photos',
      );
    }

    return int.tryParse('${body['claimed']}') ?? 0;
  }

  /// Likes or unlikes a vehicle, returning the state it settled on.
  ///
  /// The caller is taken from the token server-side, never sent — as a
  /// parameter anyone could like anything as anyone.
  ///
  /// Returns null when the call failed, which is distinct from a successful
  /// unlike: the caller has to put its optimistic flip back on null and
  /// leave it alone on a real answer.
  /// Why the last gallery call failed, for the message the user sees.
  ///
  /// A field rather than a richer return type because both callers want
  /// the list on success and a sentence on failure, and threading a
  /// result record through for one string is more machinery than the
  /// problem. Set on every exit from the two methods below.
  static String? lastGalleryError;

  /// Attach already-uploaded Cloudflare images to a vehicle's gallery.
  ///
  /// Ids, not bytes. The app uploads straight to Cloudflare — see
  /// CloudflareImages — so by the time this runs the only thing left is
  /// recording which ids belong to which vehicle, and a six-photograph
  /// upload never sits inside one PHP request.
  ///
  /// Returns the gallery as the server now has it, or null on failure.
  static Future<List<Map<String, dynamic>>?> addGalleryImages({
    required String garageId,
    required List<String> imageIds,
  }) async {
    if (imageIds.isEmpty) return null;

    try {
      final token = await _authService.getToken();
      if (token == null) return null;

      final response = await http.post(
        Uri.parse('$_apiUrl/wp-json/app/v2/garage/images'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode({'garage_id': garageId, 'images': imageIds}),
      );

      // Logged in full, both ways. A gallery add can fail at four
      // different points — the route missing, the token rejected, the
      // body not parsed, the insert refused — and every one of them
      // used to arrive at the caller as the same null, which is why the
      // first failure could not be told apart from the others.
      debugPrint(
        '[GarageAPI] gallery add -> ${response.statusCode} ${response.body}',
      );

      if (response.statusCode != 200) {
        lastGalleryError = 'server said ${response.statusCode}';
        return null;
      }

      final body = jsonDecode(response.body);

      if (body is! Map || body['success'] != true) {
        lastGalleryError = body is Map
            ? '${body['message'] ?? 'refused'}'
            : 'unexpected response';
        return null;
      }

      lastGalleryError = null;

      return (body['gallery'] as List? ?? const [])
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();
    } catch (e) {
      debugPrint('[GarageAPI] gallery add threw: $e');
      lastGalleryError = '$e';
      return null;
    }
  }

  /// Set the order of a vehicle's photographs.
  ///
  /// [order] is the stored value of each photograph — what the API
  /// calls `image` — first one first. The server makes the first one
  /// the cover and the rest the gallery, which is why there is no
  /// separate "make this the cover": that is a reorder.
  ///
  /// Returns the photo list as the server now has it, or null.
  static Future<List<Map<String, dynamic>>?> setGalleryOrder({
    required String garageId,
    required List<String> order,
  }) async {
    if (order.isEmpty) return null;

    try {
      final token = await _authService.getToken();
      if (token == null) return null;

      final response = await http.post(
        Uri.parse('$_apiUrl/wp-json/app/v2/garage/images/order'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode({'garage_id': garageId, 'order': order}),
      );

      debugPrint(
        '[GarageAPI] gallery order -> ${response.statusCode} '
        '${response.body}',
      );

      if (response.statusCode != 200) {
        lastGalleryError = 'server said ${response.statusCode}';
        return null;
      }

      final body = jsonDecode(response.body);
      if (body is! Map || body['success'] != true) {
        lastGalleryError = body is Map ? '${body['message']}' : 'refused';
        return null;
      }

      lastGalleryError = null;

      return (body['gallery'] as List? ?? const [])
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();
    } catch (e) {
      debugPrint('[GarageAPI] gallery order threw: $e');
      lastGalleryError = '$e';
      return null;
    }
  }

  /// Remove one photograph, wherever it is kept.
  ///
  /// By its stored value rather than a row id, because the cover has no
  /// row — it lives in a column on the vehicle. The server works out
  /// which it is and promotes the next photograph if the cover goes.
  static Future<List<Map<String, dynamic>>?> removeGalleryPhoto({
    required String garageId,
    required String image,
  }) async {
    try {
      final token = await _authService.getToken();
      if (token == null) return null;

      final response = await http.post(
        Uri.parse('$_apiUrl/wp-json/app/v2/garage/images/remove'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode({'garage_id': garageId, 'image': image}),
      );

      debugPrint(
        '[GarageAPI] gallery remove -> ${response.statusCode} '
        '${response.body}',
      );

      if (response.statusCode != 200) {
        lastGalleryError = 'server said ${response.statusCode}';
        return null;
      }

      final body = jsonDecode(response.body);
      if (body is! Map || body['success'] != true) {
        lastGalleryError = body is Map ? '${body['message']}' : 'refused';
        return null;
      }

      lastGalleryError = null;

      return (body['gallery'] as List? ?? const [])
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();
    } catch (e) {
      debugPrint('[GarageAPI] gallery remove threw: $e');
      lastGalleryError = '$e';
      return null;
    }
  }

  /// Remove one photograph from a vehicle's gallery.
  ///
  /// By the gallery row's id, not the Cloudflare one — the app never
  /// sees the latter, and a request naming it could reach the same
  /// photograph on somebody else's vehicle.
  static Future<List<Map<String, dynamic>>?> deleteGalleryImage(
    int imageRowId,
  ) async {
    try {
      final token = await _authService.getToken();
      if (token == null) return null;

      final response = await http.delete(
        Uri.parse('$_apiUrl/wp-json/app/v2/garage/images/$imageRowId'),
        headers: {'Authorization': 'Bearer $token'},
      );

      if (response.statusCode != 200) {
        debugPrint(
          '[GarageAPI] gallery delete failed: '
          '${response.statusCode}',
        );
        return null;
      }

      final body = jsonDecode(response.body);
      if (body is! Map || body['success'] != true) return null;

      return (body['gallery'] as List? ?? const [])
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();
    } catch (e) {
      debugPrint('[GarageAPI] gallery delete threw: $e');
      return null;
    }
  }

  static Future<({bool liked, int likes})?> toggleVehicleLike(
    String garageId,
  ) async {
    try {
      final token = await _authService.getToken();
      if (token == null) return null;

      final response = await http.post(
        Uri.parse('$_apiUrl/wp-json/app/v2/garage/like'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode({'garage_id': garageId}),
      );

      if (response.statusCode != 200) {
        debugPrint('[GarageAPI] like failed: ${response.statusCode}');
        return null;
      }

      final body = jsonDecode(response.body);

      if (body is! Map || body['success'] != true) return null;

      return (
        liked: body['liked'] == true,
        likes: (body['likes'] is int)
            ? body['likes'] as int
            : int.tryParse('${body['likes']}') ?? 0,
      );
    } catch (e) {
      debugPrint('[GarageAPI] like failed: $e');
      return null;
    }
  }

  /// Vehicles across every user, for the garage leaderboard.
  ///
  /// Not ranked yet — nothing counts likes against a vehicle, so the server
  /// returns them in random order. [period] and [region] travel so the app
  /// side does not change when it is; the server ignores them for now.
  static Future<List<dynamic>> getLeaderboard({
    String period = 'month',
    String region = 'worldwide',
    int limit = 50,
  }) async {
    try {
      final uri = Uri.parse('$_apiUrl/wp-json/app/v2/garage-leaderboard')
          .replace(
            queryParameters: {
              'period': period,
              'region': region,
              'limit': '$limit',
            },
          );

      final response = await http.get(
        uri,
        headers: {'Content-Type': 'application/json'},
      );

      if (response.statusCode != 200) return [];

      final body = jsonDecode(response.body);

      if (body is Map && body['data'] is List) {
        return body['data'] as List<dynamic>;
      }

      return [];
    } catch (e) {
      debugPrint('[GarageAPI] leaderboard failed: $e');
      return [];
    }
  }

  /// How many dream cars this account may still add.
  ///
  /// Dream cars are capped and real ones are not — a dream car needs no
  /// plate and no proof, so it is the cheapest row to invent and the
  /// first thing a points rule would be farmed through.
  ///
  /// Null on any failure, and the caller should stay PERMISSIVE when it
  /// is null: the server enforces the limit, and this exists only so
  /// somebody is told before filling in a form rather than after.
  static Future<({int used, int limit, int remaining})?>
  dreamAllowance() async {
    try {
      final user = await AuthService().getUser();
      final userId = user?['id'];
      if (userId == null) return null;

      final response = await http.get(
        Uri.parse(
          '$_apiUrl/wp-json/app/v2/garage/dream-allowance?user_id=$userId',
        ),
        headers: {'Content-Type': 'application/json'},
      );

      if (response.statusCode != 200) return null;

      final body = jsonDecode(response.body);
      if (body is! Map || body['success'] != true) return null;

      return (
        used: (body['used'] as num?)?.toInt() ?? 0,
        limit: (body['limit'] as num?)?.toInt() ?? 5,
        remaining: (body['remaining'] as num?)?.toInt() ?? 0,
      );
    } catch (e) {
      debugPrint('[Garage] dreamAllowance threw: $e');
      return null;
    }
  }

  static Future<List<dynamic>?> getUserGarage(int userId) async {
    try {
      final response = await http.get(
        Uri.parse('$_apiUrl/wp-json/app/v2/get-user-garage?user_id=$userId'),
        headers: {'Content-Type': 'application/json'},
      );

      if (response.statusCode == 200) {
        return jsonDecode(response.body) as List<dynamic>;
      }
      return [];
    } catch (e) {
      print('Error fetching garage: $e');
      return [];
    }
  }

  static Future<Map<String, dynamic>?> getGarageById(String garageId) async {
    try {
      // Authenticated, because the response carries `is_liked` — whether
      // THIS person has liked the vehicle. Unauthenticated the server has
      // nobody to answer for and returns false every time, so the like
      // button reset itself on every load and the next tap un-liked the
      // row that was already there.
      //
      // Optional, not required: everything else here is public, so a signed
      // -out read should still return the vehicle rather than a 401.
      final token = await _authService.getToken();

      final response = await http.get(
        Uri.parse('$_apiUrl/wp-json/app/v2/get-garage?garage_id=$garageId'),
        headers: {
          'Content-Type': 'application/json',
          if (token != null) 'Authorization': 'Bearer $token',
        },
      );

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      }
      return null;
    } catch (e) {
      print('Error fetching garage by id: $e');
      return null;
    }
  }

  static Future<Map<String, dynamic>?> getPostsForGarage(
    String garageId, {
    int page = 1,
    bool tagged = false,
  }) async {
    try {
      final uri = Uri.parse('$_apiUrl/wp-json/app/v2/get-garage-posts').replace(
        queryParameters: {
          'garage_id': garageId,
          'page': page.toString(),
          'limit': '9',
          'tagged': tagged ? '1' : '0',
        },
      );

      final response = await http.get(
        uri,
        headers: {'Content-Type': 'application/json'},
      );

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      }
      return null;
    } catch (e) {
      print('Error fetching garage posts: $e');
      return null;
    }
  }

  /// What the photographs say the vehicle is.
  ///
  /// ── WHY THIS REPLACED THE PLATE LOOKUP ──────────────────────────
  ///
  /// The registration lookup is a UK vehicle database queried off a UK
  /// plate, which means it can only ever work for some of the garage:
  /// imports, project cars, track cars on trade plates and every dream
  /// car have nothing to look up. It is still here — see
  /// [lookupVehicleByReg], still wired, just no longer the thing the
  /// form leads with — because a plate that does resolve resolves
  /// exactly.
  ///
  /// Photographs work for all of it, and people adding a car to a
  /// garage have photographs. Nulls come back as empty strings and
  /// everything is correctable, so a wrong guess costs a tap.
  ///
  /// ── THE BYTES GO UP, NOT A LINK TO THEM ─────────────────────────
  ///
  /// It used to take URLs, which meant the photographs had to be
  /// somewhere fetchable first — so the screen uploaded them to
  /// Cloudflare before there was a vehicle to attach them to. Every
  /// abandoned add left images behind that nothing referenced and
  /// nothing would ever delete, and a photograph that had been sent
  /// already still showed as new.
  ///
  /// Scanning is a question, not a decision. A question should leave
  /// nothing behind, so the bytes are posted, read and dropped, and the
  /// only upload that ever happens is the one at Save.
  ///
  /// Never throws and never reports failure as an error: not being able
  /// to tell what a car is, is an ordinary outcome, and the screen's
  /// answer to it is the form somebody would have filled in anyway.
  /// The performance figures for a vehicle that is already named.
  ///
  /// ── A SECOND CALL, ON PURPOSE ───────────────────────────────────
  ///
  /// These used to come back with the scan, and that is what made
  /// adding a vehicle feel slow. Identifying a car and recalling its
  /// figures are two different jobs: the first needs the photographs,
  /// the second needs nothing but the name — nothing in a photograph
  /// shows how fast a car is.
  ///
  /// So the scan answers as soon as it has read the badges, and this
  /// runs afterwards against TEXT ALONE while somebody is already
  /// filling the form in. No images go up, so it is a fraction of the
  /// request and a fraction of the wait.
  ///
  /// Empty strings are the normal answer for a name that covers
  /// several variants. Never throws.
  static Future<VehicleGuess> vehicleStats({
    required String make,
    required String model,
    String variant = '',
    String year = '',
  }) async {
    if (make.trim().isEmpty || model.trim().isEmpty) return VehicleGuess.none;

    try {
      final response = await http.post(
        Uri.parse('$_apiUrl/wp-json/app/v2/garage/stats'),
        headers: await _getHeaders(),
        body: jsonEncode({
          'make': make,
          'model': model,
          'variant': variant,
          'year': year,
        }),
      );

      if (response.statusCode != 200) {
        debugPrint('[Garage] stats HTTP ${response.statusCode}');
        return VehicleGuess.none;
      }

      final body = jsonDecode(response.body);

      if (body is! Map || body['stats'] is! Map) {
        debugPrint('[Garage] stats found nothing: ${body is Map ? body['why'] : body}');
        return VehicleGuess.none;
      }

      // Reusing VehicleGuess rather than a type of its own: the three
      // fields read the same keys, land in the same controllers, and
      // get cleared by the same "Not right?" — a second class would be
      // the same three strings under a different name.
      return VehicleGuess.fromMap(
        Map<String, dynamic>.from(body['stats'] as Map),
      );
    } catch (e) {
      debugPrint('[Garage] stats threw: $e');
      return VehicleGuess.none;
    }
  }

  /// Reads the number plate out of the photographs, and nothing else.
  ///
  /// ── A SECOND CALL, FOR A REASON OF SIZE ─────────────────────────
  ///
  /// The scan sends 1024px images because that is plenty for a badge
  /// and a body shape. A number plate on a three-quarter shot is about
  /// six per cent of the frame — sixty pixels across for seven
  /// characters — and at that size it is not a reading problem, it is
  /// a resolution problem. No prompt fixes it.
  ///
  /// So the plate gets its own pass at its own size, run after the
  /// form is already on screen. Send BIGGER images than the scan did.
  ///
  /// An empty string is the ordinary answer for half the photographs
  /// people take: angled, dirty, cropped, or a car with no plate on
  /// it. Never throws.
  static Future<String> readPlate(List<Uint8List> photos) async {
    final usable = photos.where((b) => b.isNotEmpty).toList();

    if (usable.isEmpty) return '';

    try {
      final response = await http.post(
        Uri.parse('$_apiUrl/wp-json/app/v2/garage/plate'),
        headers: await _getHeaders(),
        body: jsonEncode({'photos': usable.map(base64Encode).toList()}),
      );

      if (response.statusCode != 200) {
        debugPrint('[Garage] plate HTTP ${response.statusCode}');
        return '';
      }

      final body = jsonDecode(response.body);

      if (body is! Map) return '';

      final plate = '${body['registration'] ?? ''}'.trim();

      if (plate.isEmpty) {
        debugPrint('[Garage] no plate read: ${body['why']}');
      }

      return plate;
    } catch (e) {
      debugPrint('[Garage] plate threw: $e');
      return '';
    }
  }

  /// Uploads scan photographs to Cloudflare and remembers them as
  /// owned by nothing yet.
  ///
  /// ── WHY THEY GO TO CLOUDFLARE AND NOT TO US ────────────────────
  ///
  /// Because nothing about a photograph then touches our web server's
  /// body limit. Post media has always worked this way; vehicle
  /// scanning did not, and that is where the HTTP 413s came from -
  /// and where an iPhone HEIC that neither compressor would open got
  /// dropped in silence, leaving a scan with nothing to look at.
  ///
  /// Compression becomes an optimisation rather than a requirement:
  /// a smaller upload is quicker, and a failure to compress costs
  /// seconds instead of the whole scan.
  ///
  /// ── AND WHY THEY ARE REGISTERED ────────────────────────────────
  ///
  /// The vehicle these belong to does not exist yet - working out
  /// what it is is the point of the scan. A row on the server holds
  /// each image as unowned for an hour; creating the vehicle releases
  /// them, and abandoning the add leaves them to be deleted. Without
  /// that, every abandoned add left an image on Cloudflare that
  /// nothing referenced and nothing would ever remove.
  ///
  /// Returns the Cloudflare ids, in the order given. A photograph
  /// that would not upload is simply absent.
  /// ── KEYED, NOT ORDERED ────────────────────────────────────────
  ///
  /// Returns a map of the caller's key to the Cloudflare id, rather
  /// than a list in the same order. A photograph that will not upload
  /// is simply absent, and matching two lists by index after one of
  /// them has gaps in it is how the wrong picture gets attributed to
  /// the wrong file.
  ///
  /// The caller keys by file path, so the gallery save can look up
  /// what has already been uploaded instead of uploading it twice.
  static Future<Map<String, String>> uploadScanPhotos(
    List<({String key, Uint8List bytes})> photos,
  ) async {
    final ids = <String, String>{};

    for (final photo in photos) {
      final id = await CloudflareImages.uploadAndGetId(
        bytes: photo.bytes,
        fileName: 'scan_${ids.length}.jpg',
      );

      if (id == null || id.isEmpty) {
        debugPrint('[Garage] a scan photo did not upload');
        continue;
      }

      ids[photo.key] = id;

      // Registered individually and never awaited as a group: the
      // scan should not wait on bookkeeping, and an image that fails
      // to register still scans - it just shows up on the admin page
      // as an orphan instead of being reaped on a timer.
      unawaited(_registerTempImage(id));
    }

    return ids;
  }

  static Future<void> _registerTempImage(String mediaId) async {
    try {
      await http
          .post(
            Uri.parse('$_apiUrl/wp-json/app/v2/temp-images'),
            headers: await _getHeaders(),
            body: jsonEncode({'media_id': mediaId}),
          )
          .timeout(const Duration(seconds: 10));
    } catch (e) {
      debugPrint('[Garage] could not register temp image: $e');
    }
  }

  /// Deletes scan photographs the person has decided not to use.
  ///
  /// Called when somebody backs out of adding a vehicle. The server
  /// only deletes rows that are still unclaimed and still theirs, so
  /// this cannot take a photograph off a car that was created a
  /// moment earlier.
  ///
  /// Never throws and never blocks leaving the screen. If it does not
  /// get through, the hour-long expiry still catches them - this is
  /// the prompt path, not the only one.
  static Future<void> releaseScanPhotos(List<String> mediaIds) async {
    if (mediaIds.isEmpty) return;

    try {
      await http
          .post(
            Uri.parse('$_apiUrl/wp-json/app/v2/temp-images/release'),
            headers: await _getHeaders(),
            body: jsonEncode({'media_ids': mediaIds}),
          )
          .timeout(const Duration(seconds: 12));
    } catch (e) {
      debugPrint('[Garage] could not release scan photos: $e');
    }
  }

  /// Identifies a vehicle from photographs already on Cloudflare.
  ///
  /// The request carries ids, so it is a few hundred bytes whatever
  /// the pictures weigh. The server fetches them and downscales for
  /// Gemini - see garage-identify.php.
  static Future<VehicleGuess> identifyVehicleFromMedia(
    List<String> mediaIds,
  ) async {
    if (mediaIds.isEmpty) return VehicleGuess.none;

    try {
      final response = await http
          .post(
            Uri.parse('$_apiUrl/wp-json/app/v2/garage/identify'),
            headers: await _getHeaders(),
            body: jsonEncode({'media_ids': mediaIds}),
          )
          .timeout(const Duration(seconds: 90));

      if (response.statusCode != 200) {
        debugPrint('[Garage] identify HTTP ${response.statusCode}');

        unawaited(
          AppLogger.logError(
            error: 'identify HTTP ${response.statusCode}',
            context: 'garage.identify',
            meta: {'photos': mediaIds.length, 'via': 'cloudflare'},
          ),
        );

        return VehicleGuess.none;
      }

      final body = jsonDecode(response.body);

      // Same shape the bytes path reads - the endpoint is the same
      // one, answering the same question by a different route.
      if (body is! Map || body['vehicle'] is! Map) {
        return VehicleGuess.none;
      }

      return VehicleGuess.fromMap(
        Map<String, dynamic>.from(body['vehicle'] as Map),
      );
    } catch (e) {
      debugPrint('[Garage] identify threw: $e');

      unawaited(
        AppLogger.logError(
          error: 'identify threw: $e',
          context: 'garage.identify',
          meta: {'photos': mediaIds.length, 'via': 'cloudflare'},
        ),
      );

      return VehicleGuess.none;
    }
  }

  static Future<VehicleGuess> identifyVehicle(List<Uint8List> photos) async {
    final usable = photos.where((b) => b.isNotEmpty).toList();

    // Nothing to send. The caller reports this one, with the detail
    // of what happened to each photograph - see _scanPhotos.
    if (usable.isEmpty) return VehicleGuess.none;

    try {
      // ── MULTIPART, THE WAY POST MEDIA GOES ─────────────────────
      //
      // This used to base64 the photographs into a JSON body, and
      // base64 is four characters for every three bytes - so the
      // request was a third larger than the pictures. Two totalling
      // 1,020,676 bytes became a 1.36MB request and came back HTTP
      // 413 from a server that stops at 1MB, while the error log
      // recorded 1,020,676 and looked comfortably inside it.
      //
      // Multipart is what the post upload path has always used, and
      // it carries bytes as bytes. The same server limit now takes a
      // third more picture, which is a third better identification
      // for nothing.
      //
      // It is only the TRANSPORT that is borrowed from that path.
      // Posts also upload to Cloudflare first and send an id, and
      // this endpoint deliberately does not - see the note at the
      // top of garage-identify.php. Scanning is a question, not a
      // decision, and every abandoned add used to leave an image
      // behind that nothing referenced and nothing would delete.
      final request = http.MultipartRequest(
        'POST',
        Uri.parse('$_apiUrl/wp-json/app/v2/garage/identify'),
      );

      // Content-Type is set by MultipartRequest, boundary and all.
      // Copying ours over the top produces a body no server can
      // parse, so it is the one header that must not be forwarded.
      final headers = await _getHeaders();
      headers.remove('Content-Type');
      headers.remove('content-type');
      request.headers.addAll(headers);

      for (var i = 0; i < usable.length; i++) {
        request.files.add(
          http.MultipartFile.fromBytes(
            'photos[]',
            usable[i],
            filename: 'scan_$i.jpg',
          ),
        );
      }

      final sent = usable.fold<int>(0, (sum, b) => sum + b.length);

      final response = await http.Response.fromStream(await request.send());

      if (response.statusCode != 200) {
        debugPrint('[Garage] identify HTTP ${response.statusCode}');

        // A 401 here is a signed-out token and looks, on the screen,
        // exactly like a car nothing recognised. Worth knowing which.
        unawaited(
          AppLogger.logError(
            error: 'identify HTTP ${response.statusCode}',
            context: 'garage.identify',
            meta: {
              'photos': usable.length,
              // The number that matters for a 413.
              // Bytes on the wire now, not base64 characters.
              'sent_bytes': sent,
              'bytes': usable.fold<int>(0, (sum, b) => sum + b.length),
            },
          ),
        );

        return VehicleGuess.none;
      }

      final body = jsonDecode(response.body);

      if (body is! Map || body['vehicle'] is! Map) {
        // A 200 with no vehicle is the server saying it could not tell,
        // which is not a failure. The reasons are logged, not shown:
        // "could not fetch image 2" is our problem, not the owner's.
        final why = body is Map ? body['why'] : null;

        debugPrint('[Garage] identify found nothing: $why');

        // The server's own explanation, which is the one thing that
        // separates "the photographs were not clear" from "the key is
        // dead" - and which nobody can see from a user's handset.
        unawaited(
          AppLogger.logError(
            error: 'identify found nothing',
            context: 'garage.identify',
            meta: {
              'why': why is List ? why.join(' | ') : '$why',
              'photos': usable.length,
              'bytes': usable.fold<int>(0, (sum, b) => sum + b.length),
            },
          ),
        );

        return VehicleGuess.none;
      }

      return VehicleGuess.fromMap(
        Map<String, dynamic>.from(body['vehicle'] as Map),
      );
    } catch (e) {
      debugPrint('[Garage] identify threw: $e');

      unawaited(
        AppLogger.logError(
          error: 'identify threw: $e',
          context: 'garage.identify',
          meta: {'photos': usable.length},
        ),
      );

      return VehicleGuess.none;
    }
  }

  static Future<Map<String, dynamic>?> lookupVehicleByReg(String reg) async {
    try {
      final response = await http.post(
        Uri.parse('$_apiUrl/wp-json/app/v2/vehicle-spec-lookup'),
        headers: await _getHeaders(),
        body: jsonEncode({'registration': reg}),
      );

      final body = jsonDecode(response.body) as Map<String, dynamic>;

      print('Vehicle lookup response: $body');

      if (response.statusCode == 200 && body['success'] == true) {
        return body['data'] as Map<String, dynamic>;
      }
      return null;
    } catch (e) {
      print('Vehicle lookup error: $e');
      return null;
    }
  }

  static Future<List<dynamic>?> getVehicleMods(String garageId) async {
    try {
      final response = await http.get(
        Uri.parse(
          '$_apiUrl/wp-json/app/v2/get-vehicle-mods?garage_id=$garageId',
        ),
        headers: {'Content-Type': 'application/json'},
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        // ✅ Extract 'mods' array from response
        return data['mods'] as List<dynamic>;
      }
      return null;
    } catch (e) {
      print('Error fetching vehicle mods: $e');
      return null;
    }
  }

  static Future<dynamic> addVehicleToGaragelegacy(
    Map<String, dynamic> data,
    String userId,
  ) async {
    final uri = Uri.parse('$_apiUrl/wp-json/app/v1/add-vehicle-to-garage');

    try {
      final body = <String, dynamic>{...data, 'user_id': userId};

      final response = await http.post(
        uri,
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode(body),
      );

      // JS returns parsed json no matter what
      final responseData = jsonDecode(response.body);
      return responseData;
    } on TimeoutException {
      // match JS TimeOutError shape
      throw {
        'message': 'Failed to add your vehicle, your connection timed out',
        'name': 'TimeOutError',
      };
    } catch (e) {
      print('Error adding vehicle to garage: $e');
      rethrow;
    }
  }

  static Future<Map<String, dynamic>?> updateVehiclelegacy(
    String vehicleId,
    Map<String, dynamic> payload,
    String userId,
  ) async {
    try {
      final response = await http.put(
        Uri.parse('$_apiUrl/wp-json/app/v1/garage/$vehicleId'),
        headers: const {'Content-Type': 'application/json'},
        body: json.encode({...payload, 'user_id': userId}),
      );

      if (response.statusCode == 200) {
        return json.decode(response.body);
      }
      return null;
    } catch (e) {
      print('Error updating vehicle: $e');
      return null;
    }
  }

  static Future<dynamic> addVehicleToGarage(
    Map<String, dynamic> data,
    String userId, {
    Function(int current, int total, double percentage)? onUploadProgress,
  }) async {
    try {
      // Extract cover photo if present
      final coverPhoto = data['cover_photo'];
      String? coverPhotoUrl;

      // If cover photo is provided, upload it in chunks first
      if (coverPhoto != null && coverPhoto.isNotEmpty) {
        print('Uploading cover photo in chunks...');

        coverPhotoUrl = await ChunkUploadUtility.uploadAndGetUrl(
          base64Image: coverPhoto,
          userId: int.parse(userId),
          type: 'garage',
          onProgress: onUploadProgress,
        );

        if (coverPhotoUrl == null) {
          throw Exception('Failed to upload cover photo');
        }

        print('Cover photo uploaded successfully: $coverPhotoUrl');
      }

      // Prepare the request body
      final body = <String, dynamic>{...data, 'user_id': userId};

      // Replace base64 cover_photo with the uploaded URL
      if (coverPhotoUrl != null) {
        body['cover_photo'] = coverPhotoUrl;
        body['use_uploaded_url'] =
            true; // Flag to tell backend to use URL directly
      }

      print('Adding vehicle to garage...');

      final uri = Uri.parse('$_apiUrl/wp-json/app/v2/add-vehicle-to-garage');

      final response = await http.post(
        uri,
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode(body),
      );

      final responseData = jsonDecode(response.body);
      return responseData;
    } on TimeoutException {
      throw {
        'message': 'Failed to add your vehicle, your connection timed out',
        'name': 'TimeOutError',
      };
    } catch (e) {
      print('Error adding vehicle to garage: $e');
      rethrow;
    }
  }

  /// Update vehicle in garage with chunk-based image upload
  /// This method handles large cover photos by uploading them in chunks
  /// Update vehicle in garage with chunk-based image upload
  ///
  /// This method handles large cover photos by uploading them in chunks
  ///
  /// Parameters:
  /// - [vehicleId]: Vehicle ID to update
  /// - [payload]: Updated vehicle data
  /// - [userId]: User ID
  /// - [onUploadProgress]: Optional callback for upload progress (current, total, percentage)
  static Future<Map<String, dynamic>?> updateVehicle(
    String vehicleId,
    Map<String, dynamic> payload,
    String userId, {
    Function(int current, int total, double percentage)? onUploadProgress,
  }) async {
    try {
      // Extract cover photo if present
      final coverPhoto = payload['cover_photo'];
      String? coverPhotoValue;
      bool isNewUpload = false;

      // If cover photo is provided, check what type it is
      if (coverPhoto != null && coverPhoto.isNotEmpty) {
        if (coverPhoto.startsWith('data:image')) {
          // It's a new base64 image, upload it
          print('Uploading new cover photo in chunks...');

          coverPhotoValue = await ChunkUploadUtility.uploadAndGetUrl(
            base64Image: coverPhoto,
            userId: int.parse(userId),
            type: 'garage',
            onProgress: onUploadProgress,
          );

          if (coverPhotoValue == null) {
            throw Exception('Failed to upload cover photo');
          }

          isNewUpload = true;
          print('Cover photo uploaded successfully with ID: $coverPhotoValue');
        } else {
          // It's an existing URL or ID, use it directly
          coverPhotoValue = coverPhoto;
          print('Using existing cover photo: $coverPhotoValue');
        }
      }

      // Prepare the request body
      final body = <String, dynamic>{
        ...payload,
        'user_id': userId,
        'garage_id': vehicleId,
      };

      // Replace base64 cover_photo with the media ID or keep existing value
      if (coverPhotoValue != null) {
        body['cover_photo'] = coverPhotoValue;
      }

      if (isNewUpload) {
        body['use_uploaded_url'] = true; // Flag for new uploads
      }

      print('Updating vehicle...');

      final response = await http.put(
        Uri.parse('$_apiUrl/wp-json/app/v2/garage/$vehicleId'),
        headers: const {'Content-Type': 'application/json'},
        body: json.encode(body),
      );

      if (response.statusCode == 200) {
        return json.decode(response.body);
      }

      print('Update failed with status: ${response.statusCode}');
      return null;
    } catch (e) {
      print('Error updating vehicle: $e');
      return null;
    }
  }

  static Future<Map<String, dynamic>?> deleteVehicle(
    String garageId,
    String userId,
  ) async {
    try {
      final response = await http.post(
        Uri.parse('$_apiUrl/wp-json/app/v1/delete-garage'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({'user_id': userId, 'garage_id': garageId}),
      );

      if (response.statusCode == 200) {
        return json.decode(response.body);
      }
      return null;
    } catch (e) {
      print('Error deleting vehicle: $e');
      return null;
    }
  }

  static Future<Map<String, dynamic>?> addVehicleModLegacy(
    Map<String, dynamic> payload,
    String userId,
  ) async {
    try {
      final response = await http.post(
        Uri.parse('$_apiUrl/wp-json/app/v2/add-vehicle-mod'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({...payload, 'user_id': userId}),
      );

      if (response.statusCode == 200) {
        return json.decode(response.body);
      }
      return null;
    } catch (e) {
      print('Error adding vehicle mod: $e');
      return null;
    }
  }

  static Future<Map<String, dynamic>?> updateVehicleModLegacy(
    Map<String, dynamic> payload,
    String modId,
    String userId,
  ) async {
    try {
      final response = await http.post(
        Uri.parse('$_apiUrl/wp-json/app/v2/update-vehicle-mod'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({...payload, 'mod_id': modId, 'user_id': userId}),
      );

      final data = json.decode(response.body);
      if (response.statusCode == 200) {
        return data;
      }
      return null;
    } catch (e) {
      print('Error updating vehicle mod: $e');
      return null;
    }
  }

  /// Add vehicle modification with chunk-based image upload
  ///
  /// Parameters:
  /// - [payload]: Mod data including mod_image
  /// - [userId]: User ID
  /// - [onUploadProgress]: Optional callback for upload progress (current, total, percentage)
  static Future<Map<String, dynamic>?> addVehicleMod(
    Map<String, dynamic> payload,
    String userId, {
    Function(int current, int total, double percentage)? onUploadProgress,
  }) async {
    try {
      // Extract mod image if present
      final modImage = payload['mod_image'];
      String? modImageUrl;

      // If mod image is provided, upload it in chunks first
      if (modImage != null && modImage.isNotEmpty) {
        print('Uploading mod image in chunks...');

        modImageUrl = await ChunkUploadUtility.uploadAndGetUrl(
          base64Image: modImage,
          userId: int.parse(userId),
          type: 'mod',
          onProgress: onUploadProgress,
        );

        if (modImageUrl == null) {
          throw Exception('Failed to upload mod image');
        }

        print('Mod image uploaded successfully: $modImageUrl');
      }

      // Prepare the request body
      final body = <String, dynamic>{...payload, 'user_id': userId};

      // Replace base64 mod_image with the uploaded URL
      if (modImageUrl != null) {
        body['mod_image'] = modImageUrl;
        body['use_uploaded_url'] = true;
      }

      print('Adding vehicle mod...');

      final response = await http.post(
        Uri.parse('$_apiUrl/wp-json/app/v3/add-vehicle-mod'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode(body),
      );

      if (response.statusCode == 200) {
        return json.decode(response.body);
      }
      return null;
    } catch (e) {
      print('Error adding vehicle mod: $e');
      return null;
    }
  }

  /// Update vehicle modification with chunk-based image upload
  ///
  /// Parameters:
  /// - [payload]: Updated mod data
  /// - [modId]: Mod ID to update
  /// - [userId]: User ID
  /// - [onUploadProgress]: Optional callback for upload progress (current, total, percentage)
  static Future<Map<String, dynamic>?> updateVehicleMod(
    Map<String, dynamic> payload,
    String modId,
    String userId, {
    Function(int current, int total, double percentage)? onUploadProgress,
  }) async {
    try {
      // Extract mod image if present
      final modImage = payload['mod_image'];
      String? modImageValue;
      bool isNewUpload = false;

      // If mod image is provided, check what type it is
      if (modImage != null && modImage.isNotEmpty) {
        if (modImage.startsWith('data:image')) {
          // It's a new base64 image, upload it
          print('Uploading new mod image in chunks...');

          modImageValue = await ChunkUploadUtility.uploadAndGetUrl(
            base64Image: modImage,
            userId: int.parse(userId),
            type: 'mod',
            onProgress: onUploadProgress,
          );

          if (modImageValue == null) {
            throw Exception('Failed to upload mod image');
          }

          isNewUpload = true;
          print('Mod image uploaded successfully with ID: $modImageValue');
        } else {
          // It's an existing URL or ID, use it directly
          modImageValue = modImage;
          print('Using existing mod image: $modImageValue');
        }
      }

      // Prepare the request body
      final body = <String, dynamic>{
        ...payload,
        'mod_id': modId,
        'user_id': userId,
      };

      // Replace base64 mod_image with the media ID or keep existing value
      if (modImageValue != null) {
        body['mod_image'] = modImageValue;
      }

      if (isNewUpload) {
        body['use_uploaded_url'] = true;
      }

      print('Updating vehicle mod...');

      final response = await http.post(
        Uri.parse('$_apiUrl/wp-json/app/v3/update-vehicle-mod'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode(body),
      );

      final data = json.decode(response.body);
      if (response.statusCode == 200) {
        return data;
      }
      return null;
    } catch (e) {
      print('Error updating vehicle mod: $e');
      return null;
    }
  }

  static Future<Map<String, dynamic>?> deleteVehicleMod(
    String modId,
    String userId,
  ) async {
    try {
      final response = await http.post(
        Uri.parse('$_apiUrl/wp-json/app/v2/delete-vehicle-mod'),
        headers: {'Content-Type': 'application/json'},
        body: json.encode({'mod_id': modId, 'user_id': userId}),
      );

      if (response.statusCode == 200) {
        return json.decode(response.body);
      }
      return null;
    } catch (e) {
      print('Error deleting vehicle mod: $e');
      return null;
    }
  }

  static Future<Map<String, dynamic>?> getModById(String modId) async {
    try {
      final response = await http.get(
        Uri.parse('$_apiUrl/wp-json/app/v2/get-vehicle-mod?mod_id=$modId'),
        headers: {'Content-Type': 'application/json'},
      );

      if (response.statusCode == 200) {
        return json.decode(response.body);
      }
      return null;
    } catch (e) {
      print('Error getting mod: $e');
      return null;
    }
  }
}
