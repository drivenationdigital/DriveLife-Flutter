import 'dart:convert';

import 'package:drivelife/config/api_config.dart';
import 'package:drivelife/services/auth_service.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// One piece of paperwork kept against a vehicle.
///
/// Owner-only: the endpoints behind these refuse anybody else, and the
/// public vehicle payload does not carry them at all.
@immutable
class VehicleDocument {
  final int id;

  /// One of [DocumentCategories.all]. Anything the server sends that is
  /// not on that list is kept as it arrived and shown under Other, the
  /// same way an unrecognised upgrade area is.
  final String category;
  final String title;

  /// A signed link to the file in Cloudflare R2, made when this list
  /// was read and good for about an hour. Not an address to keep: hold
  /// it for a day and opening it fails, so a stale list is refetched
  /// rather than retried.
  final String url;

  /// PDF / JPG / PNG, for the tile. Decided by the server from the
  /// bytes, not from the name the file arrived under.
  final String fileType;
  final int fileSize;

  /// When the cover or the certificate runs out, where there is such a
  /// date. Null for a service invoice, which never expires.
  final DateTime? validUntil;
  final DateTime? createdAt;

  const VehicleDocument({
    required this.id,
    required this.category,
    required this.title,
    required this.url,
    this.fileType = '',
    this.fileSize = 0,
    this.validUntil,
    this.createdAt,
  });

  factory VehicleDocument.fromJson(Map<String, dynamic> row) {
    return VehicleDocument(
      id: int.tryParse('${row['id'] ?? ''}') ?? 0,
      category: '${row['category'] ?? 'other'}'.trim().toLowerCase(),
      title: '${row['title'] ?? ''}'.trim(),
      url: '${row['url'] ?? ''}'.trim(),
      fileType: '${row['file_type'] ?? ''}'.trim(),
      fileSize: int.tryParse('${row['file_size'] ?? 0}') ?? 0,
      validUntil: DateTime.tryParse('${row['valid_until'] ?? ''}'),
      createdAt: DateTime.tryParse('${row['created_at'] ?? ''}'),
    );
  }

  /// "412 KB", "2.1 MB", or nothing at all when the server did not say.
  ///
  /// Decimal units, because that is what a phone's own files app shows
  /// and the number next to it is a reassurance rather than a
  /// measurement.
  String get sizeLabel {
    if (fileSize <= 0) return '';
    if (fileSize < 1024) return '$fileSize B';

    final kb = fileSize / 1024;
    if (kb < 1000) return '${kb.round()} KB';

    return '${(kb / 1024).toStringAsFixed(1)} MB';
  }

  /// True once [validUntil] is in the past. Today counts as valid: a
  /// certificate that runs out today has not run out yet.
  bool get expired {
    final until = validUntil;
    if (until == null) return false;

    final now = DateTime.now();

    return DateTime(
      until.year,
      until.month,
      until.day,
    ).isBefore(DateTime(now.year, now.month, now.day));
  }
}

/// The kinds a document can be filed under.
///
/// The slugs match dl_garage_doc_categories() in garage-documents.php.
/// Changing one here without changing it there files every new document
/// under Other, which is why both lists carry the same comment.
abstract final class DocumentCategories {
  const DocumentCategories._();

  static const List<String> all = [
    'insurance',
    'mot',
    'service',
    'warranty',
    'finance',
    'breakdown',
    'receipt',
    'other',
  ];

  static const Map<String, String> _labels = {
    'insurance': 'Insurance',
    'mot': 'MOT',
    'service': 'Service',
    'warranty': 'Warranty',
    'finance': 'Finance',
    'breakdown': 'Breakdown',
    'receipt': 'Receipts',
    'other': 'Other',
  };

  /// What to call a stored category on screen.
  ///
  /// An unknown slug is title-cased rather than dropped: a document
  /// filed by a newer version of the app should still say what it is
  /// on an older one.
  static String label(String slug) {
    final key = slug.trim().toLowerCase();
    final known = _labels[key];

    if (known != null) return known;
    if (key.isEmpty) return 'Other';

    return key[0].toUpperCase() + key.substring(1);
  }
}

/// What a fetch came back with.
@immutable
class DocumentFeed {
  final List<VehicleDocument> documents;

  /// False while the server has the endpoints but not the table — the
  /// window between shipping this app and running the migration. The
  /// screen says so rather than showing an empty list that will not
  /// take an upload.
  final bool available;

  const DocumentFeed({required this.documents, required this.available});
}

/// A vehicle's paperwork.
abstract final class GarageDocumentsApi {
  static final AuthService _auth = AuthService();

  /// Why the last call failed, for the caller to put in a toast.
  static String? lastError;

  static Future<Map<String, String>> _headers() async {
    final headers = {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    };

    final token = await _auth.getToken();
    if (token != null && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }

    return headers;
  }

  static String get _base => '${ApiConfig.baseUrl}/wp-json/app/v2';

  /// Every document on a vehicle, newest first.
  ///
  /// Throws rather than returning an empty list on failure: an empty
  /// list is a real state this screen has to draw differently from a
  /// request that did not land.
  static Future<DocumentFeed> fetch(String garageId) async {
    final response = await http.get(
      Uri.parse('$_base/garage/documents?garage_id=$garageId'),
      headers: await _headers(),
    );

    if (response.statusCode != 200) {
      throw Exception('Server said ${response.statusCode}');
    }

    final body = jsonDecode(response.body);

    if (body is! Map || body['success'] != true) {
      throw Exception(
        body is Map ? '${body['message'] ?? 'refused'}' : 'unexpected response',
      );
    }

    return DocumentFeed(
      // Absent on a server that predates this: treated as available,
      // because the list it just sent is the proof.
      available: body['available'] != false,
      documents: _parse(body['documents']),
    );
  }

  /// Save a file against a vehicle.
  ///
  /// [bytes] go up base64 in the JSON body, the way this API already
  /// takes a profile photograph. Returns the list as the server now has
  /// it, or null — see [lastError].
  static Future<List<VehicleDocument>?> add({
    required String garageId,
    required Uint8List bytes,
    required String title,
    required String category,
    DateTime? validUntil,
  }) async {
    return _write(
      () async => http.post(
        Uri.parse('$_base/garage/document'),
        headers: await _headers(),
        body: jsonEncode({
          'garage_id': garageId,
          'title': title,
          'category': category,
          'valid_until': _day(validUntil),
          'file': base64Encode(bytes),
        }),
      ),
    );
  }

  /// Rename a document, refile it, or change when it runs out.
  ///
  /// A null [validUntil] clears the date. The file itself is never
  /// replaced: that is a new document and a delete.
  static Future<List<VehicleDocument>?> update({
    required int id,
    required String title,
    required String category,
    DateTime? validUntil,
  }) async {
    return _write(
      () async => http.put(
        Uri.parse('$_base/garage/document/$id'),
        headers: await _headers(),
        body: jsonEncode({
          'title': title,
          'category': category,
          'valid_until': _day(validUntil),
        }),
      ),
    );
  }

  static Future<List<VehicleDocument>?> remove(int id) async {
    return _write(
      () async => http.delete(
        Uri.parse('$_base/garage/document/$id'),
        headers: await _headers(),
      ),
    );
  }

  /// The three writes answer identically — success and the whole list —
  /// so they share one reader.
  static Future<List<VehicleDocument>?> _write(
    Future<http.Response> Function() send,
  ) async {
    try {
      final response = await send();

      if (response.statusCode != 200) {
        final body = jsonDecode(response.body);
        lastError = body is Map && body['message'] != null
            ? '${body['message']}'
            : 'server said ${response.statusCode}';
        return null;
      }

      final body = jsonDecode(response.body);

      if (body is! Map || body['success'] != true) {
        lastError = body is Map ? '${body['message'] ?? 'refused'}' : 'refused';
        return null;
      }

      lastError = null;

      return _parse(body['documents']);
    } catch (e) {
      debugPrint('[GarageDocuments] $e');
      lastError = '$e';
      return null;
    }
  }

  static List<VehicleDocument> _parse(dynamic rows) =>
      (rows as List? ?? const [])
          .map(
            (row) =>
                VehicleDocument.fromJson(Map<String, dynamic>.from(row as Map)),
          )
          .where((doc) => doc.id > 0 && doc.url.isNotEmpty)
          .toList();

  /// Y-m-d, which is what the endpoint matches on. An empty string
  /// clears the stored date; the two are different requests.
  static String _day(DateTime? date) => date == null
      ? ''
      : '${date.year.toString().padLeft(4, '0')}-'
            '${date.month.toString().padLeft(2, '0')}-'
            '${date.day.toString().padLeft(2, '0')}';
}
