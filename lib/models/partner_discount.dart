import 'package:drivelife/models/membership_tier.dart';

/// How a discount is handed over at the till or the checkout.
///
/// One of three, never a mix: a partner either scans something, takes a
/// typed code, or sends you to a URL of their own. The screen that
/// redeems changes shape entirely between them, which is why this is an
/// enum rather than three nullable fields.
enum RedemptionMethod {
  /// A code we generate and they scan. The only one that needs the
  /// member on screen - see RedeemScreen.
  qr,

  /// A fixed discount code they already have in their own system.
  code,

  /// A members-only link. Usually a pre-filled basket or a landing page
  /// with the discount already applied.
  url,
}

/// Where a discount can be used.
///
/// A set, not an either/or: most partners are both, and the ones that
/// are not need saying so on the card BEFORE somebody drives to a shop
/// that only honours it online.
enum RedemptionLocation {
  online(label: 'Online'),
  inStore(label: 'In store');

  const RedemptionLocation({required this.label});

  final String label;
}

/// A trimmed string, or null for anything that amounts to nothing.
///
/// Null and '' are not the same here - one draws no row, the other
/// draws an empty one - so a blank that reaches us from the wire has
/// to become null rather than survive as a string.
String? _text(Object? value) {
  if (value == null) return null;

  final text = '$value'.trim();

  return text.isEmpty ? null : text;
}

Map<String, dynamic> _map(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : const {};

/// An enum value whose name matches [raw], ignoring case.
///
/// Case-insensitive on purpose: the wire spells the in-store location
/// `instore` because that is what reads sensibly in the ACF admin and
/// in the database, while Dart spells it `inStore`. Comparing folded
/// means neither side has to carry the other's spelling, and a future
/// choice added in ACF matches whichever way it is cased.
T? _byName<T>(List<T> values, Object? raw, String Function(T) name) {
  if (raw == null) return null;

  final wanted = '$raw'.trim().toLowerCase();

  for (final value in values) {
    if (name(value).toLowerCase() == wanted) return value;
  }

  return null;
}

/// Three values, one per tier.
///
/// Every discount is worth something different depending on what you
/// pay us - that is the whole point of the tiers - so the offer text
/// AND the redemption value are both three-valued.
///
/// [free] is nullable because plenty of partners give non-members
/// nothing at all, and an empty string is not the same as "no offer":
/// one draws a blank row, the other draws no row.
class TierValue {
  final String? free;
  final String? plus;
  final String? supercharged;

  const TierValue({this.free, this.plus, this.supercharged});

  /// The same value whatever you pay. For partners who do not tier.
  const TierValue.flat(String value)
    : free = value,
      plus = value,
      supercharged = value;

  /// Nothing for free accounts, one value for both paid tiers.
  const TierValue.membersOnly(String value)
    : free = null,
      plus = value,
      supercharged = value;

  /// One tier-keyed map from the server, e.g. `{"plus": "20% off"}`.
  ///
  /// An absent key is null, and that is the whole contract: the server
  /// leaves out a tier the offer says nothing to, and - for the
  /// redemption map - leaves out every tier's code but the caller's
  /// own. So a map with one key in it is the normal case, not a
  /// truncated answer.
  factory TierValue.fromJson(Map<String, dynamic> json) => TierValue(
    free: _text(json['free']),
    plus: _text(json['plus']),
    supercharged: _text(json['supercharged']),
  );

  /// Whether this reaches anybody at all.
  bool get isEmpty => free == null && plus == null && supercharged == null;

  /// What [tier] gets, or null if this offer does not reach them.
  String? forTier(MembershipTier tier) => switch (tier) {
    MembershipTier.none => free,
    MembershipTier.plus => plus,
    MembershipTier.supercharged => supercharged,
  };
}

/// One partner offer.
///
/// Comes from GET app/v2/membership/offers, which reads the
/// `member_offers` post type - see [fromJson]. The ACF fields there are
/// named after these: offer_value_plus, offer_code_plus, offer_method,
/// offer_locations, and so on, one for one.
///
/// ── THE CODES ARE NOT ALL HERE, ON PURPOSE ──────────────────────────
///
/// [offer] arrives filled in for all three tiers, because that is the
/// sales pitch. [redemption] arrives holding ONE tier - the caller's
/// own - and holds nothing at all when nobody is signed in. The server
/// decides which, from the membership row it keeps, so this app cannot
/// ask for a tier it has not paid for. Read it through
/// [TierValue.forTier] with the viewer's tier and that is the only
/// value there ever was.
class PartnerDiscount {
  final String id;

  /// The ACF business profile this belongs to. Every discount has one -
  /// a discount with no business behind it has nobody to honour it.
  final String businessId;

  final String businessName;

  /// The partner's logo. Null draws the name instead, which is the
  /// honest fallback while the artwork is being collected.
  final String? logoUrl;

  /// "Detailing", "Tyres", "Insurance". A free-text label rather than
  /// an enum: the brief's list of starting categories was cut off, and
  /// an enum that has to be edited in Dart every time marketing adds a
  /// category is the wrong shape for something ACF will own.
  final String category;

  /// "15% off". The headline, per tier.
  final TierValue offer;

  /// The line under the headline on the card.
  final String summary;

  /// How often it can be used. "Every time you shop", "Once per member".
  final String howOften;

  /// The partner's own description, for the detail screen.
  final String about;

  /// What the member actually has to do. Written per partner because
  /// "show this at the till" and "paste at checkout" are different
  /// instructions and getting it wrong wastes somebody's trip.
  final String howToRedeem;

  final String terms;

  final RedemptionMethod method;

  /// The code, the URL, or the payload the QR carries - per tier.
  ///
  /// Three values for the same reason [offer] is: a Plus member and a
  /// SuperCharged member redeeming the same partner get different
  /// discounts, so they cannot share a code.
  final TierValue redemption;

  final Set<RedemptionLocation> locations;

  /// Drawn as the big banner at the top of the Discounts tab. At most
  /// one should be true; the tab takes the first it finds.
  final bool featured;

  const PartnerDiscount({
    required this.id,
    required this.businessId,
    required this.businessName,
    required this.category,
    required this.offer,
    required this.summary,
    required this.howOften,
    required this.about,
    required this.howToRedeem,
    required this.terms,
    required this.method,
    required this.redemption,
    required this.locations,
    this.logoUrl,
    this.featured = false,
  });

  /// One row from GET app/v2/membership/offers, or null to drop it.
  ///
  /// Null rather than a throw, and per row rather than per response:
  /// one partner missing its business name should cost that card, not
  /// the whole tab.
  ///
  /// Dropped when the card could not be acted on - no business, no
  /// value for any tier, a redemption method this build has no screen
  /// for, or nowhere to use it. The server drops these too; this is
  /// the same rule on the near side of the wire, for the build that
  /// meets a server newer than itself.
  static PartnerDiscount? fromJson(Map<String, dynamic> json) {
    final id = _text(json['id']);
    final businessId = _text(json['business_id']);
    final businessName = _text(json['business_name']);

    if (id == null || businessId == null || businessName == null) return null;

    final offer = TierValue.fromJson(_map(json['offer']));

    if (offer.isEmpty) return null;

    final method = _byName(
      RedemptionMethod.values,
      json['method'],
      (m) => m.name,
    );

    if (method == null) return null;

    final locations = <RedemptionLocation>{};

    for (final raw in (json['locations'] as List? ?? const [])) {
      final match = _byName(RedemptionLocation.values, raw, (l) => l.name);

      if (match != null) locations.add(match);
    }

    if (locations.isEmpty) return null;

    return PartnerDiscount(
      id: id,
      businessId: businessId,
      businessName: businessName,
      logoUrl: _text(json['logo_url']),
      category: _text(json['category']) ?? 'Offers',
      offer: offer,
      summary: _text(json['summary']) ?? '',
      howOften: _text(json['how_often']) ?? '',
      about: _text(json['about']) ?? '',
      howToRedeem: _text(json['how_to_redeem']) ?? '',
      terms: _text(json['terms']) ?? '',
      method: method,
      redemption: TierValue.fromJson(_map(json['redemption'])),
      locations: locations,
      featured: json['featured'] == true,
    );
  }

  /// Whether [tier] gets anything here at all.
  bool availableTo(MembershipTier tier) => offer.forTier(tier) != null;

  /// Fixtures, for the tests and for driving the UI by hand.
  ///
  /// No screen reads this any more - PlusDiscountsTab fetches - but it
  /// is the set the widget and model tests are written against, and it
  /// is still the quickest way to see a card with every field filled
  /// in. Keep it in step with what the endpoint sends.
  static const List<PartnerDiscount> demo = [
    PartnerDiscount(
      id: 'motul',
      businessId: 'biz-motul',
      businessName: 'Club Motul',
      category: 'Oils',
      featured: true,
      offer: TierValue(free: null, plus: '15% off', supercharged: '20% off'),
      summary: 'Member-only discount',
      howOften: 'Every time you shop',
      about:
          'Partner description goes here: two or three sentences on who '
          'they are and what members can spend the discount on.',
      howToRedeem:
          'Tap Redeem to get your live QR code, then show it at the till '
          'or copy the code to use online. The discount comes off your '
          'total straight away.',
      terms:
          'Cannot be used with any other offer. Excludes sale items and '
          'gift cards. DriveLife may withdraw this offer at any time.',
      method: RedemptionMethod.qr,
      redemption: TierValue(
        free: null,
        plus: 'DLP-7F3K-92QX',
        supercharged: 'DLS-7F3K-92QX',
      ),
      locations: {RedemptionLocation.online, RedemptionLocation.inStore},
    ),
    PartnerDiscount(
      id: 'detailing',
      businessId: 'biz-detailing',
      businessName: 'Detailing partner',
      category: 'Detailing',
      offer: TierValue(
        free: '5% off',
        plus: '20% off',
        supercharged: '25% off',
      ),
      summary: 'Car care kits',
      howOften: 'Once a month',
      about:
          'Partner description goes here: two or three sentences on who '
          'they are and what members can spend the discount on.',
      howToRedeem: 'Paste the code at checkout.',
      terms: 'One use per member per calendar month. Online orders only.',
      method: RedemptionMethod.code,
      redemption: TierValue(
        free: 'DL-WASH-05',
        plus: 'DL-WASH-20',
        supercharged: 'DL-WASH-25',
      ),
      locations: {RedemptionLocation.online},
    ),
    PartnerDiscount(
      id: 'tyres',
      businessId: 'biz-tyres',
      businessName: 'Tyre partner',
      category: 'Tyres',
      offer: TierValue(free: null, plus: '£25 off', supercharged: '£40 off'),
      summary: 'A set of four tyres',
      howOften: 'Once per member',
      about:
          'Partner description goes here: two or three sentences on who '
          'they are and what members can spend the discount on.',
      howToRedeem: 'Show your QR code when you book the fitting.',
      terms: 'On a set of four only. Fitting centres in the UK mainland.',
      method: RedemptionMethod.qr,
      redemption: TierValue(
        free: null,
        plus: 'DLP-2M8T-41RV',
        supercharged: 'DLS-2M8T-41RV',
      ),
      locations: {RedemptionLocation.inStore},
    ),
    PartnerDiscount(
      id: 'insurance',
      businessId: 'biz-insurance',
      businessName: 'Insurance partner',
      category: 'Insurance',
      offer: TierValue.membersOnly('10% off'),
      summary: 'Your first year',
      howOften: 'Once per member',
      about:
          'Partner description goes here: two or three sentences on who '
          'they are and what members can spend the discount on.',
      howToRedeem: 'Open the members-only quote page and finish the quote.',
      terms: 'New policies only. Subject to underwriting.',
      method: RedemptionMethod.url,
      redemption: TierValue.membersOnly(
        'https://example.com/drivelife-members',
      ),
      locations: {RedemptionLocation.online},
    ),
    PartnerDiscount(
      id: 'track',
      businessId: 'biz-track',
      businessName: 'Track day partner',
      category: 'Track days',
      offer: TierValue(free: null, plus: '10% off', supercharged: '15% off'),
      summary: 'Open pit lane days',
      howOften: 'Every booking',
      about:
          'Partner description goes here: two or three sentences on who '
          'they are and what members can spend the discount on.',
      howToRedeem: 'Paste the code when you book.',
      terms: 'Excludes exclusive hire and instruction.',
      method: RedemptionMethod.code,
      redemption: TierValue(
        free: null,
        plus: 'DLP-TRACK10',
        supercharged: 'DLS-TRACK15',
      ),
      locations: {RedemptionLocation.online},
    ),
    PartnerDiscount(
      id: 'parts',
      businessId: 'biz-parts',
      businessName: 'Parts partner',
      category: 'Parts',
      offer: TierValue(
        free: '5% off',
        plus: '12% off',
        supercharged: '18% off',
      ),
      summary: 'Servicing and performance parts',
      howOften: 'Every time you shop',
      about:
          'Partner description goes here: two or three sentences on who '
          'they are and what members can spend the discount on.',
      howToRedeem: 'Show your QR code at the counter, or copy it online.',
      terms: 'Excludes tyres and oil. Cannot be used with any other offer.',
      method: RedemptionMethod.qr,
      redemption: TierValue(
        free: 'DLF-9QW1-30AB',
        plus: 'DLP-9QW1-30AB',
        supercharged: 'DLS-9QW1-30AB',
      ),
      locations: {RedemptionLocation.online, RedemptionLocation.inStore},
    ),
  ];

  /// Every category present in [list], in the order they first appear,
  /// with "All" and "Saved" in front. The filter row is built from the
  /// data so a new partner category cannot be invisible.
  static List<String> categoriesOf(List<PartnerDiscount> list) => [
    'All',
    'Saved',
    ...{for (final d in list) d.category},
  ];
}
