import 'dart:convert';

import 'package:drivelife/api/membership_api.dart';
import 'package:drivelife/models/membership_details.dart';
import 'package:drivelife/models/membership_tier.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// What the server is allowed to talk this app into.
///
/// Every one of these is a question about money: the answer decides
/// whether somebody walks into a partner and gets a discount. The rule
/// throughout is that an unclear answer grants nothing - the accident
/// is always upward, so there is no benefit of the doubt.
void main() {
  http.Client replies(String body, {int status = 200}) =>
      MockClient((_) async => http.Response(body, status));

  String payload(String tier) =>
      jsonEncode({'success': true, 'tier': tier, 'status': 'active'});

  Future<MembershipTier?> ask(http.Client client) async =>
      (await MembershipApi.fetchMembership(
        client: client,
        token: 'test-token',
      ))?.tier;

  group('what the server grants', () {
    test('plus', () async {
      expect(await ask(replies(payload('plus'))), MembershipTier.plus);
    });

    test('supercharged', () async {
      expect(
        await ask(replies(payload('supercharged'))),
        MembershipTier.supercharged,
      );
    });
  });

  group('what it does not', () {
    // The shortcut in fetchMembership: until the app reports purchases
    // with membership/link, the server has never been told about an
    // on-device subscription, so its 'none' is ignorance rather than a
    // denial. Null leaves the store's word standing; MembershipTier.none
    // would outrank it and flick a real member back to Free.
    test("'none' is nothing to say, not a denial", () async {
      expect(await ask(replies(payload('none'))), isNull);
    });

    test('a tier this build has never heard of grants nothing', () async {
      expect(await ask(replies(payload('platinum'))), isNull);
    });

    test('success:false grants nothing, whatever tier it names', () async {
      expect(
        await ask(
          replies(jsonEncode({'success': false, 'tier': 'supercharged'})),
        ),
        isNull,
      );
    });

    test('401 - a stale token is not a membership', () async {
      expect(await ask(replies(payload('plus'), status: 401)), isNull);
    });

    test('500 with a tier in the body still grants nothing', () async {
      expect(await ask(replies(payload('plus'), status: 500)), isNull);
    });

    test('a body that is not JSON', () async {
      expect(await ask(replies('<html>maintenance</html>')), isNull);
    });

    test('a body that is JSON but not an object', () async {
      expect(await ask(replies('["plus"]')), isNull);
    });

    test('an offline client', () async {
      expect(
        await ask(MockClient((_) async => throw http.ClientException('off'))),
        isNull,
      );
    });

    test('no token - a signed-out person is never a member', () async {
      expect(
        await MembershipApi.fetchMembership(
          client: replies(payload('supercharged')),
          token: '',
        ),
        isNull,
      );
    });
  });

  group('the facts on the card', () {
    // Noon UTC, so converting to local cannot roll the date over into
    // the day either side and make this fail in another timezone.
    MembershipDetails? parse([Map<String, dynamic> over = const {}]) =>
        MembershipDetails.fromJson({
          'success': true,
          'tier': 'plus',
          'status': 'active',
          'member_no': 4218,
          'joined_at': '2026-12-22T12:00:00Z',
          'expires_at': '2027-12-22T12:00:00Z',
          'will_renew': true,
          ...over,
        });

    test('the member number is padded and grouped', () {
      expect(parse()!.memberNoLabel, '004 218');
    });

    test('a long one is still grouped in threes', () {
      expect(parse({'member_no': 1234567})!.memberNoLabel, '1234 567');
    });

    test('no member number draws a dash, never a zero', () {
      // A row id is never 0, so a 0 is a server that did not send one -
      // and "Member no. 000 000" on the card a member shows people is
      // worse than an honest dash.
      expect(parse({'member_no': 0})!.memberNoLabel, '-');
      expect(parse({'member_no': null})!.memberNoLabel, '-');
    });

    test('joined reads as a month, renews as a day', () {
      expect(parse()!.joinedLabel, 'Dec 2026');
      expect(parse()!.renewsLabel, '22 Dec 2027');
    });

    test('a missing date is a dash, and does not take the others', () {
      final d = parse({'joined_at': null})!;

      expect(d.joinedLabel, '-');
      expect(d.renewsLabel, '22 Dec 2027');
      expect(d.memberNoLabel, '004 218');
    });

    test('cancelled says Expires, not Renews', () {
      // ── WHAT THIS GUARDS ──────────────────────────────────────
      //
      // The same date either side of a cancellation means opposite
      // things, and somebody who has just cancelled is exactly the
      // person who opens this card to see how long they have left.
      // "Renews 22 Dec 2027" there is a lie about money.
      expect(parse()!.renewsSubject, 'Renews');
      expect(parse({'will_renew': false})!.renewsSubject, 'Expires');
    });

    test('a tier that grants nothing has no facts either', () {
      expect(parse({'tier': 'none'}), isNull);
      expect(parse({'success': false}), isNull);
    });
  });

  test('asks the right endpoint, as the signed-in person', () async {
    late http.Request sent;

    await MembershipApi.fetchMembership(
      token: 'abc123',
      client: MockClient((request) async {
        sent = request;

        return http.Response(payload('plus'), 200);
      }),
    );

    expect(sent.method, 'GET');
    expect(sent.url.path, endsWith('/wp-json/app/v2/membership/me'));
    expect(sent.headers['Authorization'], 'Bearer abc123');
  });
}
