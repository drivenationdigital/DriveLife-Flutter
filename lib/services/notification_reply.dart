import 'dart:convert';

import 'package:drivelife/screens/chat/SupabaseClasses.dart' show AppConfig;
import 'package:drivelife/services/message_crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// What happened to a reply typed into a notification.
enum ReplyOutcome {
  /// It is in the messages table.
  sent,

  /// Nothing was typed, so there is nothing to send.
  empty,

  /// No usable Supabase session on this device — signed out, or the
  /// cached token has expired and only the app can renew it.
  noSession,

  /// The notification belongs to an account that is not the one whose
  /// session is cached. See [replyRefusal].
  wrongAccount,

  /// It was tried and the server refused, or the device is offline.
  failed,
}

/// What the device has cached about the Supabase session, as
/// [SupabaseTokenManager] wrote it.
///
/// A value type so the decision below can be tested without a device:
/// in a background isolate these three strings are the only thing
/// standing between a typed reply and the wrong person's conversation.
@immutable
class ReplySession {
  final String? token;

  /// The WordPress user id the token was minted for.
  final String? userId;

  /// Seconds since the epoch, as the token endpoint reports it.
  final int expiresAt;

  const ReplySession({this.token, this.userId, this.expiresAt = 0});

  static const ReplySession none = ReplySession();
}

/// Why this reply must not be sent, or null when it may be.
///
/// ── WHY THE ACCOUNT CHECK IS NOT OPTIONAL ─────────────────────────
///
/// Notifications for every signed-in account land on the same device,
/// but there is only ever ONE cached Supabase token — the active
/// account's. A background isolate has no AccountManager and cannot
/// switch, so replying to a notification addressed to the other account
/// would insert the message under the active account's id: your words,
/// in their thread, over their name.
///
/// So a reply is only sent when the notification's account is the one
/// the cached session belongs to. Anything else opens the app instead,
/// where switching accounts is something the user can see happening.
///
/// A notification with no account_id is from before the server started
/// sending one, or from a single-account install. Those are let through
/// — there is nothing to disagree with.
ReplyOutcome? replyRefusal({
  required ReplySession session,
  required String? targetAccountId,
  required DateTime now,
}) {
  final token = session.token ?? '';
  final mine = session.userId ?? '';

  if (token.isEmpty || mine.isEmpty) return ReplyOutcome.noSession;

  // The same minute of slack SupabaseTokenManager.restoreSession uses: a
  // token about to expire mid-request is already no good.
  final seconds = now.millisecondsSinceEpoch / 1000;
  if (seconds > session.expiresAt - 60) return ReplyOutcome.noSession;

  final target = targetAccountId?.trim() ?? '';
  if (target.isEmpty || target == mine) return null;

  return ReplyOutcome.wrongAccount;
}

/// Whether a thread can be sealed: every participant has said they can
/// open an envelope.
///
/// containsAll rather than comparing counts, for the reason
/// ChatReadiness gives — the query can return a duplicate, or somebody
/// who is not in this thread, and either would make the counts agree
/// while the answer was wrong.
bool everyoneAnnounced({
  required Set<String> participants,
  required Set<String> ready,
}) {
  if (participants.isEmpty) return false;

  return ready.containsAll(participants);
}

/// Replying to a chat notification without opening the app.
///
/// ── WHY THIS DOES NOT USE ANY OF THE CHAT CLASSES ─────────────────
///
/// Everything here runs in a background isolate that the notification
/// action starts: a fresh Dart heap with no providers, no AccountManager
/// and no Supabase. ChatRepository.sendMessage needs
/// `Supabase.initialize`, which sets up session recovery and deep-link
/// listening — platform work that has no business running to deliver one
/// sentence, and that would leave the isolate holding a second auth
/// session beside the app's.
///
/// So the two writes are made straight to PostgREST with the cached
/// token. The only chat code reached from here is [MessageCrypto], which
/// is pure Dart.
class NotificationReply {
  const NotificationReply._();

  /// Whether the reply field appears at all.
  ///
  /// SHELVED 2026-12-08. The field draws, but a reply typed into it does
  /// not arrive -- untraced as yet, and the suspects are all in the part
  /// no test can reach: the stored callback handle, the plugin
  /// registrant in the action isolate, or the cached token not being
  /// readable from there.
  ///
  /// Off rather than reverted, because the two things worth keeping are
  /// the account guard and the readiness check in this file, and they
  /// are what a second attempt would otherwise have to rediscover. With
  /// this false the notification has no Reply button, so nobody can tap
  /// something that does nothing.
  static const bool enabled = false;

  /// The action id, sent back in the notification response.
  static const String actionId = 'chat_reply';

  /// The iOS category a chat notification has to name for the reply
  /// field to appear. Android needs no equivalent.
  static const String iosCategory = 'chat_message';

  static const String _keyIdSlot = 'dl_chat_key_id';
  static const String _keySlot = 'dl_chat_key';

  static const Duration _timeout = Duration(seconds: 8);

  /// The reply button, for a chat notification's Android details.
  ///
  /// showsUserInterface is false, which is what sends the tap to the
  /// background isolate rather than opening the app — the whole point.
  ///
  /// cancelNotification is left at its default of true: the shade entry
  /// goes when you press send. The alternative was leaving it there and
  /// rewriting it with the reply underneath, WhatsApp's behaviour, which
  /// needs the sender's name, avatar and original words carried in the
  /// payload and redrawn from the isolate. Worth doing; not worth doing
  /// first.
  static List<AndroidNotificationAction>? androidActions() => !enabled
      ? null
      : const <AndroidNotificationAction>[
          AndroidNotificationAction(
            actionId,
            'Reply',
            inputs: <AndroidNotificationActionInput>[
              AndroidNotificationActionInput(label: 'Reply'),
            ],
            // Android's own suggestions, the same ones it offers in
            // Messages. They cost nothing and are generated on device.
            allowGeneratedReplies: true,
            showsUserInterface: false,
          ),
        ];

  /// The iOS category, for the initialisation settings.
  ///
  /// DarwinNotificationAction.text with no options means a background
  /// action: iOS collects the text and hands it over without bringing
  /// the app forward, which is the behaviour this whole file assumes.
  static DarwinNotificationCategory iosCategoryDefinition() =>
      DarwinNotificationCategory(
        iosCategory,
        actions: <DarwinNotificationAction>[
          if (enabled)
            DarwinNotificationAction.text(
              actionId,
              'Reply',
              buttonTitle: 'Send',
              placeholder: 'Message',
            ),
        ],
      );

  /// Sends what was typed.
  ///
  /// Never throws. Every failure is a [ReplyOutcome] the caller can show
  /// the user, because a reply that silently evaporated is worse than
  /// one that says it did not send.
  static Future<ReplyOutcome> send({
    required String conversationId,
    required String? accountId,
    required String text,
    @visibleForTesting ReplySession? session,
    @visibleForTesting http.Client? client,
    @visibleForTesting Future<bool> Function()? loadKey,
    @visibleForTesting DateTime? now,
  }) async {
    final body = text.trim();

    if (body.isEmpty || conversationId.trim().isEmpty) {
      return ReplyOutcome.empty;
    }

    final live = session ?? await readSession();

    final refusal = replyRefusal(
      session: live,
      targetAccountId: accountId,
      now: now ?? DateTime.now(),
    );

    if (refusal != null) return refusal;

    final http.Client transport = client ?? http.Client();

    try {
      final sealing = await _sealable(
        transport: transport,
        session: live,
        conversationId: conversationId,
        loadKey: loadKey ?? _loadKeyFromCache,
      );

      // Sealed only when the key loaded AND every participant can open
      // an envelope — the same two conditions ChatRepository.sendMessage
      // applies, and for the same reason. Either missing means
      // plaintext, which every client wrote before encryption existed.
      final stored = sealing
          ? (MessageCrypto.encrypt(body, conversationId: conversationId) ??
                body)
          : body;

      final inserted = await transport
          .post(
            _rest('messages'),
            headers: _headers(live, json: true),
            body: jsonEncode(<String, dynamic>{
              'conversation_id': conversationId,
              'sender_id': live.userId,
              'content': stored,
            }),
          )
          .timeout(_timeout);

      if (inserted.statusCode < 200 || inserted.statusCode >= 300) {
        debugPrint(
          '[Reply] insert refused ${inserted.statusCode}: ${inserted.body}',
        );

        return ReplyOutcome.failed;
      }

      // The inbox orders on this. A reply that does not bump it arrives
      // in the thread but leaves the conversation sitting where it was,
      // which reads as the message having gone nowhere.
      //
      // Deliberately not fatal: the message is already in. Failing the
      // whole reply over the sort order would invite the user to send it
      // twice.
      try {
        await transport
            .patch(
              _rest('conversations', <String, String>{
                'id': 'eq.$conversationId',
              }),
              headers: _headers(live, json: true),
              body: jsonEncode(<String, dynamic>{
                'updated_at': DateTime.now().toUtc().toIso8601String(),
              }),
            )
            .timeout(_timeout);
      } catch (e) {
        debugPrint('[Reply] sent, but could not bump the conversation: $e');
      }

      return ReplyOutcome.sent;
    } catch (e) {
      debugPrint('[Reply] could not send: $e');

      return ReplyOutcome.failed;
    } finally {
      if (client == null) transport.close();
    }
  }

  /// The cached session, as SupabaseTokenManager left it.
  ///
  /// Read straight from SharedPreferences rather than through that class
  /// so nothing here touches `SupabaseConfig.client`, which does not
  /// exist in this isolate.
  static Future<ReplySession> readSession() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      return ReplySession(
        token: prefs.getString('supabase_token'),
        userId: prefs.getString('supabase_user_id'),
        expiresAt: prefs.getInt('supabase_token_expires_at') ?? 0,
      );
    } catch (e) {
      debugPrint('[Reply] no session to read: $e');

      return ReplySession.none;
    }
  }

  /// Whether this reply should be sealed, and loads the key if so.
  ///
  /// False on any doubt, exactly as ChatReadiness does it: a missing
  /// row, a thread that cannot be read, a table that is not there, a
  /// timeout. Every one of those means plaintext, which is what the app
  /// sent before encryption existed.
  static Future<bool> _sealable({
    required http.Client transport,
    required ReplySession session,
    required String conversationId,
    required Future<bool> Function() loadKey,
  }) async {
    try {
      if (!await loadKey()) return false;

      final conversation = await transport
          .get(
            _rest('conversations', <String, String>{
              'id': 'eq.$conversationId',
              'select': 'participant_ids',
            }),
            headers: _headers(session),
          )
          .timeout(_timeout);

      if (conversation.statusCode != 200) return false;

      final rows = jsonDecode(conversation.body);
      if (rows is! List || rows.isEmpty) return false;

      final participants = <String>{
        ...List<dynamic>.from(
          (rows.first as Map<String, dynamic>)['participant_ids']
                  as List<dynamic>? ??
              const <dynamic>[],
        ).map((dynamic id) => '$id'),
      }..removeWhere((String id) => id.isEmpty);

      if (participants.isEmpty) return false;

      final announced = await transport
          .get(
            _rest('chat_crypto_readiness', <String, String>{
              'user_id': 'in.(${participants.join(',')})',
              'can_read': 'is.true',
              'select': 'user_id',
            }),
            headers: _headers(session),
          )
          .timeout(_timeout);

      if (announced.statusCode != 200) return false;

      final readyRows = jsonDecode(announced.body);
      if (readyRows is! List) return false;

      final ready = <String>{
        ...readyRows.map(
          (dynamic row) => '${(row as Map<String, dynamic>)['user_id']}',
        ),
      };

      return everyoneAnnounced(participants: participants, ready: ready);
    } catch (e) {
      debugPrint('[Reply] readiness lookup failed, sending plaintext: $e');

      return false;
    }
  }

  /// Installs the cached chat key into [MessageCrypto].
  ///
  /// Cache only. ChatKeyAPI would also refresh from WordPress, which
  /// means a second network round trip and the WordPress JWT out of
  /// secure storage, to deliver one sentence. A device that has never
  /// opened chat has no cached key, and that reply goes as plaintext —
  /// the same thing that happens to a message sent from the app before
  /// the key arrives.
  static Future<bool> _loadKeyFromCache() async {
    if (MessageCrypto.ready) return true;

    try {
      const storage = FlutterSecureStorage();

      final id = await storage.read(key: _keyIdSlot);
      final key = await storage.read(key: _keySlot);

      if (id == null || key == null) return false;

      return MessageCrypto.install(keyId: id, keyBase64: key);
    } catch (e) {
      debugPrint('[Reply] no cached chat key: $e');

      return false;
    }
  }

  static Uri _rest(String table, [Map<String, String>? query]) => Uri.parse(
    '${AppConfig.supabaseUrl}/rest/v1/$table',
  ).replace(queryParameters: query);

  static Map<String, String> _headers(
    ReplySession session, {
    bool json = false,
  }) => <String, String>{
    'apikey': AppConfig.supabaseAnonKey,
    'Authorization': 'Bearer ${session.token}',
    if (json) 'Content-Type': 'application/json',
    if (json) 'Prefer': 'return=minimal',
  };
}
