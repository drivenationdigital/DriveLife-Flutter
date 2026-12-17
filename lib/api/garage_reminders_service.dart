import 'dart:convert';
import 'package:drivelife/config/api_config.dart';
import 'package:drivelife/services/auth_service.dart';
import 'package:http/http.dart' as http;

class ReminderApiService {
  static final AuthService _authService = AuthService();

  // ── Headers ───────────────────────────────────────────────────────────────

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

  // ── Fetch reminders for a garage ──────────────────────────────────────────

  /// The reminders, and the car they belong to.
  ///
  /// The vehicle comes back with them because this screen is reachable
  /// from a push notification as well as from the vehicle page, and in
  /// that case nothing has handed it a make and model to put at the top.
  /// An older server does not send it; [ReminderFeed.vehicle] is then
  /// null and the header simply leaves the line out.
  static Future<ReminderFeed> fetchFeed(String garageId) async {
    try {
      final headers = await _getHeaders();

      final response = await http.get(
        Uri.parse(
          '${ApiConfig.baseUrl}/wp-json/app/v2/garage/reminders?garage_id=$garageId',
        ),
        headers: headers,
      );

      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        if (data['success'] == true) {
          final raw = data['vehicle'];

          return ReminderFeed(
            reminders: List<Map<String, dynamic>>.from(data['reminders'] ?? []),
            vehicle: raw is Map
                ? ReminderVehicle(
                    name: (raw['name'] ?? '').toString(),
                    registration: (raw['registration'] ?? '').toString(),
                  )
                : null,
          );
        }
        throw Exception(data['message'] ?? 'Failed to load reminders');
      }

      throw Exception('Server error: ${response.statusCode}');
    } catch (e) {
      print('Error fetching reminders: $e');
      rethrow;
    }
  }

  /// Just the rows, for callers that do not want the vehicle.
  static Future<List<Map<String, dynamic>>> fetchReminders(
    String garageId,
  ) async => (await fetchFeed(garageId)).reminders;

  // ── Is it still outstanding? ──────────────────────────────────────────────

  /// False once the owner has ticked it off.
  ///
  /// Lives here rather than in the reminders screen because three
  /// places read these rows - that screen, the badge on the vehicle
  /// page and Your Week - and a reminder that is done has to disappear
  /// from all three. completed_at is absent entirely on a server that
  /// has not had the migration, which is the same answer as null:
  /// nothing can have been marked done there.
  static bool isOutstanding(Map<String, dynamic> reminder) {
    final done = reminder['completed_at'];
    return done == null || done.toString().isEmpty;
  }

  // ── Mark one done ─────────────────────────────────────────────────────────

  /// Tick a reminder off.
  ///
  /// What happens next is the server's decision, not ours: a repeating
  /// reminder moves on a year and stays in the list, a one-off is put
  /// away. The returned flag says which happened so the screen can say
  /// so rather than guess.
  ///
  /// Returns null when the server has not had the migration yet, so the
  /// caller can tell "not available" apart from "it failed".
  static Future<bool?> markDone(String reminderId) async {
    final headers = await _getHeaders();

    final response = await http.post(
      Uri.parse(
        '${ApiConfig.baseUrl}/wp-json/app/v2/garage/reminder/$reminderId/done',
      ),
      headers: headers,
    );

    if (response.statusCode != 200) {
      throw Exception('Server error: ${response.statusCode}');
    }

    final data = json.decode(response.body);

    if (data['success'] == true) return data['repeated'] == true;

    final message = (data['message'] ?? '').toString();
    if (message.contains('not available')) return null;

    throw Exception(message.isEmpty ? 'Failed to update reminder' : message);
  }

  // ── Add reminder ──────────────────────────────────────────────────────────

  static Future<Map<String, dynamic>> addReminder(
    Map<String, dynamic> payload,
    String userId,
  ) async {
    try {
      final headers = await _getHeaders();

      final response = await http.post(
        Uri.parse('${ApiConfig.baseUrl}/wp-json/app/v2/garage/reminder'),
        headers: headers,
        body: json.encode({...payload, 'user_id': userId}),
      );

      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        if (data['success'] == true) return data;
        throw Exception(data['message'] ?? 'Failed to add reminder');
      }

      throw Exception('Server error: ${response.statusCode}');
    } catch (e) {
      print('Error adding reminder: $e');
      rethrow;
    }
  }

  // ── Update reminder ───────────────────────────────────────────────────────

  static Future<Map<String, dynamic>> updateReminder(
    Map<String, dynamic> payload,
    String reminderId,
    String userId,
  ) async {
    try {
      final headers = await _getHeaders();

      final response = await http.put(
        Uri.parse(
          '${ApiConfig.baseUrl}/wp-json/app/v2/garage/reminder/$reminderId',
        ),
        headers: headers,
        body: json.encode({...payload, 'user_id': userId}),
      );

      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        if (data['success'] == true) return data;
        throw Exception(data['message'] ?? 'Failed to update reminder');
      }

      throw Exception('Server error: ${response.statusCode}');
    } catch (e) {
      print('Error updating reminder: $e');
      rethrow;
    }
  }

  // ── Delete reminder ───────────────────────────────────────────────────────

  static Future<Map<String, dynamic>> deleteReminder(
    String reminderId,
    String userId,
  ) async {
    try {
      final headers = await _getHeaders();

      final response = await http.delete(
        Uri.parse(
          '${ApiConfig.baseUrl}/wp-json/app/v2/garage/reminder/$reminderId',
        ),
        headers: headers,
        body: json.encode({'user_id': userId}),
      );

      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        if (data['success'] == true) return data;
        throw Exception(data['message'] ?? 'Failed to delete reminder');
      }

      throw Exception('Server error: ${response.statusCode}');
    } catch (e) {
      print('Error deleting reminder: $e');
      rethrow;
    }
  }

  // ── Fill the MOT and tax dates in from DVLA records ──────────────

  /// Ask the server to read this vehicle's MOT and tax dates from the
  /// DVLA and make the two reminders.
  ///
  /// Returns the server's own sentence either way, so the screen has
  /// something to show whether it worked, the plate is not British, or
  /// the lookup is not switched on. Only throws when the request
  /// itself fails -- a refusal with a reason comes back as
  /// `(ok: false, message: ...)`, because every one of those is for
  /// the owner to read rather than for the app to handle.
  static Future<({bool ok, String message, List<dynamic> reminders})>
  fillFromDvla(String garageId) async {
    try {
      final headers = await _getHeaders();

      final response = await http.post(
        Uri.parse('${ApiConfig.baseUrl}/wp-json/app/v2/garage/reminders/dvla'),
        headers: headers,
        body: json.encode({'garage_id': garageId}),
      );

      final data = json.decode(response.body);

      return (
        ok: response.statusCode == 200 && data['success'] == true,
        message: '${data['message'] ?? 'Could not reach DVLA'}',
        reminders: (data['reminders'] as List<dynamic>?) ?? const [],
      );
    } catch (e) {
      print('Error filling reminders from DVLA: $e');
      return (
        ok: false,
        message: 'Could not reach DVLA. Try again shortly.',
        reminders: const [],
      );
    }
  }
}

/// A vehicle, only as much of it as the reminders header shows.
class ReminderVehicle {
  final String name;
  final String registration;

  const ReminderVehicle({required this.name, required this.registration});

  bool get isEmpty => name.isEmpty && registration.isEmpty;
}

/// Everything one fetch of the reminders screen needs.
class ReminderFeed {
  final List<Map<String, dynamic>> reminders;
  final ReminderVehicle? vehicle;

  const ReminderFeed({required this.reminders, this.vehicle});
}
