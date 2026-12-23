import 'dart:convert';

import 'package:drivelife/models/membership_tier.dart';
import 'package:drivelife/models/partner_discount.dart';
import 'package:http/http.dart' as http;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

/// GET app/v2/membership/offers, built from the demo roster.
///
/// Serialised from [PartnerDiscount.demo] rather than typed out, so the
/// fixture cannot drift from the roster the rest of the tests assert
/// against, and so a field added to the model without a wire name
/// shows up here first.
///
/// ── IT MIRRORS THE GATE, NOT JUST THE SHAPE ─────────────────────────
///
/// [forTier] is who is asking. `redemption` comes back holding exactly
/// that tier's code and no other, and nothing at all when it is null,
/// which is a signed-out caller. That is what membership-offers.php
/// does, and a fixture that handed over all three codes would let a
/// parser bug through that no real server would ever expose.
String memberOffersBody({MembershipTier? forTier}) {
  final offers = [
    for (final d in PartnerDiscount.demo)
      {
        'id': d.id,
        'business_id': d.businessId,
        'business_name': d.businessName,
        // '' not null, as PHP sends it - there is no null in post meta.
        'logo_url': d.logoUrl ?? '',
        'category': d.category,
        'offer': _tiers(d.offer),
        'summary': d.summary,
        'how_often': d.howOften,
        'about': d.about,
        'how_to_redeem': d.howToRedeem,
        'terms': d.terms,
        'method': d.method.name,
        'redemption': _granted(d, forTier),
        // Lower-cased because that is how the values sit in the ACF
        // choices and in the database: 'instore', not Dart's 'inStore'.
        'locations': [for (final l in d.locations) l.name.toLowerCase()],
        'featured': d.featured,
      },
  ];

  return jsonEncode({
    'success': true,
    'tier': forTier?.name ?? 'none',
    'offers': offers,
  });
}

/// A client that answers every request with [memberOffersBody].
///
/// [onCall] counts, for the tests that care whether a pull actually
/// went back to the server.
MockClient memberOffersClient({
  MembershipTier? forTier,
  void Function()? onCall,
}) {
  return MockClient((_) async {
    onCall?.call();

    return http.Response(memberOffersBody(forTier: forTier), 200);
  });
}

/// A tier-keyed map with the tiers that get nothing left out, which is
/// how the endpoint sends both of its tier maps.
Map<String, dynamic> _tiers(TierValue value) => {
  if (value.free != null) 'free': value.free,
  if (value.plus != null) 'plus': value.plus,
  if (value.supercharged != null) 'supercharged': value.supercharged,
};

/// The one code [forTier] is allowed, if the offer gives that tier
/// anything at all.
Map<String, dynamic> _granted(PartnerDiscount d, MembershipTier? forTier) {
  if (forTier == null) return const {};

  // The membership row calls a free account 'none'; these fields call
  // it 'free'. Same translation membership-offers.php makes.
  final key = forTier == MembershipTier.none ? 'free' : forTier.name;

  final code = _tiers(d.redemption)[key];
  final value = _tiers(d.offer)[key];

  return (code != null && value != null) ? {key: code} : const {};
}

/// Answer secure storage, for a test that reaches the membership API.
///
/// ── WHY EVERY SUCH TEST NEEDS THIS ──────────────────────────────────
///
/// MembershipApi reads the auth token before every request. With no
/// handler on the plugin's channel that read never completes, so the
/// request is never sent, the tab holds its skeleton up for ever, and
/// the symptom is `pumpAndSettle timed out` from the shimmer rather
/// than anything that points at storage. Call this from setUp.
void mockSecureStorage() {
  TestWidgetsFlutterBinding.ensureInitialized();

  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_storage, (call) async => null);

  addTearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_storage, null);
  });
}

const _storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
