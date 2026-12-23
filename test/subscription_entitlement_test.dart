import 'package:drivelife/models/membership_tier.dart';
import 'package:drivelife/models/subscription_plan.dart';
import 'package:drivelife/providers/membership_provider.dart';
import 'package:flutter_test/flutter_test.dart';

/// Entitlement is "do they have it RIGHT NOW", which is not the same
/// question as "did the store hand us a transaction".
void main() {
  final now = DateTime.utc(2027, 6, 1, 12);

  SubscriptionStatus owned({DateTime? until, bool? willRenew}) =>
      SubscriptionStatus(
        active: true,
        plan: SubscriptionPlan.monthly,
        renewsAt: until,
        willRenew: willRenew,
      );

  group('a transaction that is owned and over', () {
    test('does not entitle anybody', () {
      // ── THE BUG THIS PINS ──────────────────────────────────────
      //
      // StoreKit 1 replays the whole history of a subscription group
      // on restore, lapsed terms included, each as PurchaseStatus
      // .restored -> active: true with an expiry in the past.
      //
      // Entitlement read `active` alone, so somebody who subscribed
      // for one month last year got it back free on every launch.
      final lapsed = owned(
        until: now.subtract(const Duration(days: 1)),
        willRenew: false,
      );

      expect(lapsed.entitledAt(now), isFalse);
    });

    test('and the provider does not grant a tier for it', () {
      final membership = MembershipProvider()
        ..applyStoreStatus(
          SubscriptionStatus(
            active: true,
            plan: SubscriptionPlan.monthly,
            renewsAt: DateTime.now().subtract(const Duration(days: 30)),
          ),
        );

      expect(membership.tier, MembershipTier.none);
      expect(membership.isMember, isFalse);
    });
  });

  group('a live subscription', () {
    test('entitles while the date is ahead', () {
      expect(
        owned(until: now.add(const Duration(days: 1))).entitledAt(now),
        isTrue,
      );
    });

    test('CANCELLED still entitles until it expires', () {
      // The distinction the whole willRenew field exists for. Somebody
      // who cancelled this morning has paid for the rest of the month
      // and must keep every benefit until it runs out.
      final cancelled = owned(
        until: now.add(const Duration(days: 10)),
        willRenew: false,
      );

      expect(cancelled.entitledAt(now), isTrue);
      expect(cancelled.endingSoon, isTrue);
    });

    test('an unknown expiry is not treated as lapsed', () {
      // Android and StoreKit 1 never report one. Reading null as
      // "over" would take the membership off every Android member in
      // the app at once.
      expect(owned().entitledAt(now), isTrue);
    });

    test('the exact instant of expiry is over, not still on', () {
      expect(owned(until: now).entitledAt(now), isFalse);
    });
  });

  test('an inactive status never entitles, whatever the date says', () {
    expect(
      SubscriptionStatus(
        plan: SubscriptionPlan.monthly,
        renewsAt: now.add(const Duration(days: 365)),
      ).entitledAt(now),
      isFalse,
    );

    expect(SubscriptionStatus.none.entitledAt(now), isFalse);
  });
}
