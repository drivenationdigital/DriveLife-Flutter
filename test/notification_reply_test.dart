import 'dart:convert';

import 'package:drivelife/services/message_crypto.dart';
import 'package:drivelife/services/notification_reply.dart';
import 'package:drivelife/services/notification_target.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Replying to a chat notification without opening the app.
///
/// What is actually being defended here is not the happy path. It is the
/// two ways this feature can do real harm: sending somebody's words
/// under the wrong account, and quietly downgrading a sealed thread to
/// plaintext. Both are invisible from the shade, and both are a single
/// wrong comparison away.
void main() {
  const conversation = 'conv-abc-123';

  // 32 bytes, as base64. Not a real key.
  final testKey = base64Encode(List<int>.generate(32, (i) => i));

  /// A session that is signed in, valid for another hour.
  ReplySession live({String userId = '77'}) => ReplySession(
    token: 'tok',
    userId: userId,
    expiresAt:
        DateTime.now().add(const Duration(hours: 1)).millisecondsSinceEpoch ~/
        1000,
  );

  tearDown(MessageCrypto.clear);

  group('who a reply is allowed to be from', () {
    final now = DateTime.utc(2026, 1, 1, 12);
    final hour =
        now.add(const Duration(hours: 1)).millisecondsSinceEpoch ~/ 1000;

    test('no token means there is nothing to send with', () {
      expect(
        replyRefusal(
          session: ReplySession(userId: '77', expiresAt: hour),
          targetAccountId: '77',
          now: now,
        ),
        ReplyOutcome.noSession,
      );
    });

    test('a token with no user id cannot name a sender', () {
      expect(
        replyRefusal(
          session: ReplySession(token: 'tok', expiresAt: hour),
          targetAccountId: '77',
          now: now,
        ),
        ReplyOutcome.noSession,
      );
    });

    test('an expired token is no session at all', () {
      expect(
        replyRefusal(
          session: ReplySession(
            token: 'tok',
            userId: '77',
            expiresAt: now.millisecondsSinceEpoch ~/ 1000 - 1,
          ),
          targetAccountId: '77',
          now: now,
        ),
        ReplyOutcome.noSession,
      );
    });

    test('a token with thirty seconds left is already no good', () {
      // The request itself takes longer than that, and only the app can
      // renew it. Mirrors SupabaseTokenManager.restoreSession.
      expect(
        replyRefusal(
          session: ReplySession(
            token: 'tok',
            userId: '77',
            expiresAt: now.millisecondsSinceEpoch ~/ 1000 + 30,
          ),
          targetAccountId: '77',
          now: now,
        ),
        ReplyOutcome.noSession,
      );
    });

    test('the account it was sent to is the account signed in', () {
      expect(
        replyRefusal(
          session: ReplySession(token: 'tok', userId: '77', expiresAt: hour),
          targetAccountId: '77',
          now: now,
        ),
        isNull,
      );
    });

    test('ANOTHER signed-in account is refused, not sent as this one', () {
      expect(
        replyRefusal(
          session: ReplySession(token: 'tok', userId: '77', expiresAt: hour),
          targetAccountId: '91',
          now: now,
        ),
        ReplyOutcome.wrongAccount,
      );
    });

    test('a notification from before account_id existed still replies', () {
      for (final absent in <String?>[null, '', '   ']) {
        expect(
          replyRefusal(
            session: ReplySession(token: 'tok', userId: '77', expiresAt: hour),
            targetAccountId: absent,
            now: now,
          ),
          isNull,
          reason: 'account "$absent" should not block a reply',
        );
      }
    });
  });

  group('whether a thread can be sealed', () {
    test('a thread with nobody in it is not a green light', () {
      expect(
        everyoneAnnounced(participants: <String>{}, ready: <String>{'1'}),
        isFalse,
      );
    });

    test('everybody announced', () {
      expect(
        everyoneAnnounced(
          participants: <String>{'1', '2'},
          ready: <String>{'1', '2'},
        ),
        isTrue,
      );
    });

    test('one participant still on an old build means plaintext', () {
      expect(
        everyoneAnnounced(
          participants: <String>{'1', '2'},
          ready: <String>{'1'},
        ),
        isFalse,
      );
    });

    test('a stranger in the ready set cannot make up the numbers', () {
      // The count agrees and the answer is still no. This is why it is
      // containsAll and not a length comparison.
      expect(
        everyoneAnnounced(
          participants: <String>{'1', '2'},
          ready: <String>{'1', '9'},
        ),
        isFalse,
      );
    });
  });

  group('sending', () {
    test('nothing typed is not a message', () async {
      var called = false;

      final outcome = await NotificationReply.send(
        conversationId: conversation,
        accountId: '77',
        text: '   ',
        session: live(),
        client: MockClient((_) async {
          called = true;
          return http.Response('', 200);
        }),
      );

      expect(outcome, ReplyOutcome.empty);
      expect(called, isFalse, reason: 'nothing should have been sent');
    });

    test('a payload with no conversation has nowhere to go', () async {
      final outcome = await NotificationReply.send(
        conversationId: '',
        accountId: '77',
        text: 'hello',
        session: live(),
        client: MockClient((_) async => http.Response('', 200)),
      );

      expect(outcome, ReplyOutcome.empty);
    });

    test('the wrong account never reaches the network', () async {
      var called = false;

      final outcome = await NotificationReply.send(
        conversationId: conversation,
        accountId: '91',
        text: 'hello',
        session: live(userId: '77'),
        client: MockClient((_) async {
          called = true;
          return http.Response('', 201);
        }),
      );

      expect(outcome, ReplyOutcome.wrongAccount);
      expect(called, isFalse, reason: 'it would have sent as account 77');
    });

    test('a reply lands in the right thread, from the right sender', () async {
      Map<String, dynamic>? inserted;
      var bumped = false;

      final outcome = await NotificationReply.send(
        conversationId: conversation,
        accountId: '77',
        text: '  on my way  ',
        session: live(userId: '77'),
        loadKey: () async => false,
        client: MockClient((request) async {
          if (request.method == 'POST') {
            inserted = jsonDecode(request.body) as Map<String, dynamic>;
            expect(request.url.path, endsWith('/rest/v1/messages'));
            expect(request.headers['Authorization'], 'Bearer tok');
            return http.Response('', 201);
          }

          if (request.method == 'PATCH') {
            bumped = true;
            expect(request.url.queryParameters['id'], 'eq.$conversation');
            return http.Response('', 204);
          }

          return http.Response('[]', 200);
        }),
      );

      expect(outcome, ReplyOutcome.sent);
      expect(inserted!['conversation_id'], conversation);
      expect(inserted!['sender_id'], '77');
      expect(inserted!['content'], 'on my way', reason: 'trimmed');
      expect(bumped, isTrue, reason: 'the inbox orders on updated_at');
    });

    test('a thread where everyone can read is sealed, not sent in the '
        'clear', () async {
      MessageCrypto.install(keyId: 'k1', keyBase64: testKey);

      Map<String, dynamic>? inserted;

      final outcome = await NotificationReply.send(
        conversationId: conversation,
        accountId: '77',
        text: 'meet at the Ace',
        session: live(userId: '77'),
        client: MockClient((request) async {
          if (request.method == 'POST') {
            inserted = jsonDecode(request.body) as Map<String, dynamic>;
            return http.Response('', 201);
          }

          if (request.method == 'PATCH') return http.Response('', 204);

          if (request.url.path.endsWith('/conversations')) {
            return http.Response(
              jsonEncode([
                {
                  'participant_ids': [77, 91],
                },
              ]),
              200,
            );
          }

          return http.Response(
            jsonEncode([
              {'user_id': '77'},
              {'user_id': '91'},
            ]),
            200,
          );
        }),
      );

      expect(outcome, ReplyOutcome.sent);
      expect(MessageCrypto.isEnvelope(inserted!['content'] as String), isTrue);
      expect(inserted!['content'], isNot(contains('Ace')));

      // And it opens again in this thread and no other.
      expect(
        MessageCrypto.decryptText(
          inserted!['content'] as String,
          conversationId: conversation,
        ),
        'meet at the Ace',
      );
    });

    test(
      'one participant not ready means the reply goes as plaintext',
      () async {
        MessageCrypto.install(keyId: 'k1', keyBase64: testKey);

        Map<String, dynamic>? inserted;

        await NotificationReply.send(
          conversationId: conversation,
          accountId: '77',
          text: 'meet at the Ace',
          session: live(userId: '77'),
          client: MockClient((request) async {
            if (request.method == 'POST') {
              inserted = jsonDecode(request.body) as Map<String, dynamic>;
              return http.Response('', 201);
            }

            if (request.method == 'PATCH') return http.Response('', 204);

            if (request.url.path.endsWith('/conversations')) {
              return http.Response(
                jsonEncode([
                  {
                    'participant_ids': [77, 91],
                  },
                ]),
                200,
              );
            }

            // 91 has not announced.
            return http.Response(
              jsonEncode([
                {'user_id': '77'},
              ]),
              200,
            );
          }),
        );

        expect(inserted!['content'], 'meet at the Ace');
      },
    );

    test('a readiness lookup that fails sends plaintext rather than '
        'nothing', () async {
      MessageCrypto.install(keyId: 'k1', keyBase64: testKey);

      Map<String, dynamic>? inserted;

      final outcome = await NotificationReply.send(
        conversationId: conversation,
        accountId: '77',
        text: 'hello',
        session: live(userId: '77'),
        client: MockClient((request) async {
          if (request.method == 'POST') {
            inserted = jsonDecode(request.body) as Map<String, dynamic>;
            return http.Response('', 201);
          }

          if (request.method == 'PATCH') return http.Response('', 204);

          // The table is not there yet, which is exactly when plaintext
          // is the right answer.
          return http.Response('{"message":"no such table"}', 404);
        }),
      );

      expect(outcome, ReplyOutcome.sent);
      expect(inserted!['content'], 'hello');
    });

    test('a refused insert is reported, not swallowed', () async {
      final outcome = await NotificationReply.send(
        conversationId: conversation,
        accountId: '77',
        text: 'hello',
        session: live(userId: '77'),
        loadKey: () async => false,
        client: MockClient(
          (request) async => request.method == 'POST'
              ? http.Response('{"message":"RLS"}', 403)
              : http.Response('[]', 200),
        ),
      );

      expect(outcome, ReplyOutcome.failed);
    });

    test('an offline device is reported, not swallowed', () async {
      final outcome = await NotificationReply.send(
        conversationId: conversation,
        accountId: '77',
        text: 'hello',
        session: live(userId: '77'),
        loadKey: () async => false,
        client: MockClient((_) async => throw http.ClientException('offline')),
      );

      expect(outcome, ReplyOutcome.failed);
    });

    test(
      'a message that sent but did not bump the thread still sent',
      () async {
        // The row is already in. Failing the whole reply over the sort
        // order would invite the user to send it twice.
        final outcome = await NotificationReply.send(
          conversationId: conversation,
          accountId: '77',
          text: 'hello',
          session: live(userId: '77'),
          loadKey: () async => false,
          client: MockClient((request) async {
            if (request.method == 'POST') return http.Response('', 201);
            if (request.method == 'PATCH') {
              throw http.ClientException('conversation update refused');
            }
            return http.Response('[]', 200);
          }),
        );

        expect(outcome, ReplyOutcome.sent);
      },
    );

    test('a signed-out device does not try', () async {
      var called = false;

      final outcome = await NotificationReply.send(
        conversationId: conversation,
        accountId: '77',
        text: 'hello',
        session: ReplySession.none,
        client: MockClient((_) async {
          called = true;
          return http.Response('', 201);
        }),
      );

      expect(outcome, ReplyOutcome.noSession);
      expect(called, isFalse);
    });
  });

  group('the payload a reply arrives with', () {
    test('the conversation survives the round trip', () {
      const target = NotificationTarget(
        url: 'chat/99',
        accountId: '77',
        conversationId: conversation,
      );

      final back = NotificationTarget.fromPayload(target.encode());

      expect(back.conversationId, conversation);
      expect(back.accountId, '77');
      expect(back.url, 'chat/99');
    });

    test('it is read off the push the server already sends', () {
      final target = NotificationTarget.fromData(<String, dynamic>{
        'url': 'chat/99',
        'conversation_id': conversation,
      });

      expect(target.conversationId, conversation);
    });

    test('a notification that is not a chat carries no conversation', () {
      final target = NotificationTarget.fromData(<String, dynamic>{
        'url': 'post-view/1234',
      });

      expect(target.conversationId, isNull);
      expect(target.encode(), isNot(contains('conversation_id')));
    });
  });
}
