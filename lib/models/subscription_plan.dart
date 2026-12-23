import 'package:drivelife/models/membership_tier.dart';

/// What can be subscribed to, and what it costs.
///
/// ── WHY THE PRICES HERE ARE FALLBACKS ───────────────────────────────
///
/// Both stores require the price shown in the app to be the price the
/// store will actually charge — localised, tax-inclusive, and whatever
/// the store says it is today. A hardcoded "£5" shown to somebody in
/// Dublin being charged €6 is a rejection, not a rounding error.
///
/// So [fallbackPrice] is only for the moment before the store answers,
/// and for a build that cannot reach it at all. Anything the store
/// returns wins — see StorePlan.
enum SubscriptionPlan {
  /// £4.99 a month.
  monthly(
    productId: 'drivelife_plus_monthly',
    fallbackPrice: '£4.99',
    period: 'month',
    pence: 499,
    months: 1,
  ),

  /// £44.99 a year — three months free against paying monthly.
  ///
  /// Twelve months at £4.99 is £59.88, so £44.99 is about nine months'
  /// worth. Earlier copy here and in ios/DriveLife.storekit said two
  /// months, which undersold it; [savingLabel] computes the real figure
  /// from [pence], so the wording had to agree with the arithmetic
  /// rather than sit next to a badge contradicting it.
  yearly(
    productId: 'drivelife_plus_yearly',
    fallbackPrice: '£44.99',
    period: 'year',
    pence: 4499,
    months: 12,
  ),

  /// The higher tier. Level 1 in the group, against Plus at level 2.
  ///
  /// ── THE PRICE HERE IS STILL A GUESS ─────────────────────────────
  ///
  /// The product id was confirmed against App Store Connect on
  /// 24 November 2026 and is correct as written; it had only looked
  /// uncertain because the console truncated it to
  /// 'drivelife_supercharged_year…'.
  ///
  /// The price was not confirmed. £99.99 was invented to make the tier
  /// visible, and still needs the real figure from the console, HERE
  /// and in ios/DriveLife.storekit. It is only a fallback, so the store
  /// overrides it at runtime — but it is what a buyer sees for the
  /// moment before the store answers.
  ///
  /// YEARLY ONLY, as created. Worth noticing: somebody on Plus
  /// Monthly who wants this has to jump straight to an annual
  /// commitment, with no monthly step in between.
  superchargedYearly(
    productId: 'drivelife_supercharged_yearly',
    fallbackPrice: '£99.99',
    period: 'year',
    pence: 9999,
    months: 12,
    tier: MembershipTier.supercharged,
  );

  const SubscriptionPlan({
    required this.productId,
    required this.fallbackPrice,
    required this.period,
    required this.pence,
    required this.months,
    this.tier = MembershipTier.plus,
  });

  /// What buying this makes somebody.
  ///
  /// Defaulted to Plus because two of the three are Plus, and a new
  /// plan added without thinking about it belongs to the lower tier —
  /// the direction that gives nothing away by accident.
  final MembershipTier tier;

  /// The id as it is registered in App Store Connect and Play Console.
  ///
  /// The SAME string on both, deliberately. Neither store requires it,
  /// and keeping them apart would mean every lookup in the app had to
  /// know which platform it was on before it could ask a question.
  ///
  /// ── THESE ARE NOW FIXED FOREVER ─────────────────────────────────
  ///
  /// Created in App Store Connect on 24 November 2026, in the
  /// DriveLife Plus subscription group, both at level 2.
  ///
  /// A product id CANNOT be renamed once it exists, and cannot be
  /// reused even after the product is deleted. So these two strings
  /// are now a fact about the world rather than a choice in this file,
  /// and a typo here is a paywall that silently lists nothing.
  final String productId;

  /// Shown only until the store says otherwise. See the note above.
  final String fallbackPrice;

  /// "month" or "year", for "£5 / month".
  final String period;

  /// For working out the saving. Not for display — a price is a
  /// string from the store, not a number we do arithmetic on.
  final int pence;

  final int months;

  /// What a year of this costs, in pence.
  int get yearlyPence => (pence / months * 12).round();

  /// How much cheaper this is than paying monthly, as a percentage.
  ///
  /// Zero for the monthly plan itself, and for anything that is not
  /// actually cheaper — a "save 0%" badge is worse than no badge, and
  /// a negative one is a bug printed on the screen.
  int savingAgainst(SubscriptionPlan monthlyPlan) {
    final full = monthlyPlan.yearlyPence;

    if (full <= 0 || yearlyPence >= full) return 0;

    return ((full - yearlyPence) / full * 100).round();
  }

  /// "Save 25%", or null when there is nothing to shout about.
  String? savingLabel(SubscriptionPlan monthlyPlan) {
    final saving = savingAgainst(monthlyPlan);

    return saving <= 0 ? null : 'Save $saving%';
  }

  /// The plan a product id belongs to, or null.
  ///
  /// Null rather than a guess: a purchase the app cannot name is a
  /// purchase it must not act on, and both stores can hand back an id
  /// from an older build that no longer exists here.
  static SubscriptionPlan? forProduct(String productId) {
    for (final plan in SubscriptionPlan.values) {
      if (plan.productId == productId) return plan;
    }

    return null;
  }

  /// Every id, for the one call that asks the store about all of them.
  static List<String> get allProductIds =>
      SubscriptionPlan.values.map((p) => p.productId).toList();

  /// The monthly plan of a tier, or null when it has none.
  ///
  /// ── WHY THIS IS NOT JUST SubscriptionPlan.monthly ───────────────
  ///
  /// Because that one is PLUS monthly, and a saving is only a saving
  /// against the same tier's own monthly price. Comparing SuperCharged
  /// yearly to the Plus monthly rate says nothing true: the two are
  /// not the same thing bought over different terms, and the answer
  /// would be a percentage somebody could act on.
  ///
  /// SuperCharged has no monthly plan today, so this returns null for
  /// it and the card draws no badge — which is the honest answer, not
  /// a missing feature.
  static SubscriptionPlan? monthlyOf(MembershipTier tier) {
    for (final plan in SubscriptionPlan.values) {
      if (plan.tier == tier && plan.months == 1) return plan;
    }

    return null;
  }

  /// The plans that make somebody [tier], in the order to show them.
  ///
  /// The paywall sells one tier at a time: a screen offering three
  /// prices across two tiers asks somebody to make two decisions at
  /// once, and the usual answer to that is neither.
  static List<SubscriptionPlan> forTier(MembershipTier tier) =>
      SubscriptionPlan.values.where((p) => p.tier == tier).toList();
}

/// A plan as the STORE describes it.
///
/// The price is a string and stays a string: it arrives localised and
/// tax-inclusive ("£4.99", "€5,99", "¥800"), and parsing it into a
/// number to reformat it is how an app ends up showing a price nobody
/// is actually charged.
class StorePlan {
  final SubscriptionPlan plan;

  /// Exactly what the store said to show.
  final String price;

  /// The store's own title and blurb, where it has them. Unused by the
  /// screen today — it writes its own copy — but kept because a store
  /// listing is the one description that is guaranteed to match what
  /// is being sold.
  final String title;
  final String description;

  const StorePlan({
    required this.plan,
    required this.price,
    this.title = '',
    this.description = '',
  });

  /// What to show before the store has answered.
  factory StorePlan.fallback(SubscriptionPlan plan) =>
      StorePlan(plan: plan, price: plan.fallbackPrice);

  /// "£45 / year".
  String get priceLine => '$price / ${plan.period}';
}

/// Whether somebody is subscribed, and to what.
class SubscriptionStatus {
  final bool active;
  final SubscriptionPlan? plan;

  /// When it next renews, or ends. Null is ordinary — neither store
  /// promises this on every platform or every path.
  ///
  /// Which of the two it means depends on [willRenew], and that is the
  /// whole reason [willRenew] exists: the same date is "renews on" to
  /// one person and "ends on" to another.
  final DateTime? renewsAt;

  /// Whether the store will charge them again.
  ///
  /// ── THREE ANSWERS, AND NULL IS A REAL ONE ─────────────────────────
  ///
  /// true  - renewing, and the date above is the next charge.
  /// false - CANCELLED but still entitled until that date. Not the
  ///         same as lapsed, and the difference matters more than any
  ///         other distinction on this screen: this person has already
  ///         cancelled, so offering them "cancel" is stale, and the
  ///         thing they might want is a way back.
  /// null  - nobody could say. iOS below 15, a platform with no store,
  ///         a failed lookup. Draws the cautious wording rather than
  ///         guessing, because guessing is wrong half the time.
  ///
  /// Never used to decide entitlement. A cancelled subscription is
  /// still a paid one until it expires — see dl_membership_entitled on
  /// the server, which makes the same distinction.
  final bool? willRenew;

  /// The plan it will renew INTO, when that is not the one they have.
  ///
  /// ── WHY A DOWNGRADE IS INVISIBLE WITHOUT THIS ────────────────────
  ///
  /// Apple applies an UPGRADE immediately - the new plan starts, the
  /// old one is refunded pro rata, and the app sees a new transaction
  /// like any other purchase.
  ///
  /// A DOWNGRADE is deferred to the end of the paid period. Somebody
  /// who switched SuperCharged to Plus this morning still holds
  /// SuperCharged, still has every SuperCharged benefit, and nothing
  /// about their transaction has changed. The only trace of the
  /// decision is the store saying it will renew into a different
  /// product - which is this.
  ///
  /// Without it the app tells them SuperCharged renews in December,
  /// and in December they quietly become a Plus member instead.
  ///
  /// Null when nothing is pending, and on Android, where Play reports
  /// whether a subscription renews but not what into.
  final SubscriptionPlan? renewingTo;

  const SubscriptionStatus({
    this.active = false,
    this.plan,
    this.renewsAt,
    this.willRenew,
    this.renewingTo,
  });

  /// A plan change is waiting for the period to end.
  ///
  /// Distinct from [endingSoon]: this person is not leaving, they are
  /// moving. Telling them their membership is ending would be wrong.
  bool get changingPlan => active && renewingTo != null && renewingTo != plan;

  /// Cancelled, but still being paid for.
  ///
  /// The state the paywall was getting wrong: active, so it drew the
  /// member screen, and renewing as far as it knew, so it offered to
  /// cancel something already cancelled.
  bool get endingSoon => active && willRenew == false;

  /// Whether this status entitles them to anything RIGHT NOW.
  ///
  /// ── WHY [active] ALONE IS NOT THE ANSWER ──────────────────────────
  ///
  /// Because a store can report a transaction that is owned and over.
  /// StoreKit 1's restoreCompletedTransactions replays the whole
  /// history of an auto-renewable subscription group, lapsed terms
  /// included, and every one of those arrives as PurchaseStatus
  /// .restored - which this app records as active: true with an
  /// expiry already behind us.
  ///
  /// So somebody who subscribed for a month last year and let it go
  /// got their membership back on the next launch, for free, forever.
  ///
  /// The date means "next charge" while [willRenew] is true and "ends
  /// on" while it is false, but it is in the FUTURE in both of those
  /// cases. A date in the past can only mean lapsed, so one comparison
  /// covers both.
  ///
  /// Null is not lapsed. Android and StoreKit 1 never report an expiry
  /// at all, and treating "unknown" as "over" would take the
  /// membership off every Android member in the app.
  bool entitledAt(DateTime now) =>
      active && (renewsAt == null || renewsAt!.isAfter(now));

  /// [entitledAt] against the wall clock. The clock is a parameter
  /// there because a rule about dates that cannot be tested at a
  /// chosen date is a rule nobody can check.
  bool get entitled => entitledAt(DateTime.now());

  SubscriptionStatus copyWith({
    bool? willRenew,
    SubscriptionPlan? renewingTo,
  }) => SubscriptionStatus(
    active: active,
    plan: plan,
    renewsAt: renewsAt,
    willRenew: willRenew ?? this.willRenew,
    renewingTo: renewingTo ?? this.renewingTo,
  );

  static const SubscriptionStatus none = SubscriptionStatus();
}

/// How a purchase ended.
///
/// ── WHY CANCELLED IS NOT A FAILURE ──────────────────────────────────
///
/// Because somebody deciding not to buy something is not an error, and
/// showing them "Purchase failed" for changing their mind is both
/// wrong and faintly rude. It is the single most common outcome of a
/// paywall and it deserves its own case.
///
/// `pending` is real and easy to forget: Google Play supports deferred
/// payment methods where the purchase completes hours later, at a
/// shop. The app has to say "we will let you know" rather than either
/// granting access or calling it a failure.
enum PurchaseOutcome {
  success,
  cancelled,
  pending,
  alreadyOwned,
  failed;

  /// Whether this outcome means they now have it.
  bool get granted =>
      this == PurchaseOutcome.success || this == PurchaseOutcome.alreadyOwned;

  /// What to say. Null for the two that speak for themselves — the
  /// screen changes instead, and a message on top of that is noise.
  String? get message => switch (this) {
    PurchaseOutcome.success => null,
    PurchaseOutcome.cancelled => null,
    PurchaseOutcome.alreadyOwned => 'You are already subscribed.',
    PurchaseOutcome.pending =>
      'Payment pending. We will unlock it as soon as it clears.',
    PurchaseOutcome.failed => 'That did not go through. Nothing was charged.',
  };
}
