import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:drivelife/api/membership_api.dart';
import 'package:drivelife/models/membership_tier.dart';
import 'package:drivelife/models/partner_discount.dart';
import 'package:drivelife/screens/subscription/discount_detail_screen.dart';
import 'package:drivelife/screens/subscription/plus_theme.dart';
import 'package:drivelife/screens/subscription/plus_widgets.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:drivelife/utils/image_decode.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

/// Partner offers, filtered by category.
///
/// ── FILTERED BY TIER FIRST, AND SILENTLY ────────────────────────────
///
/// A Plus member never sees a SuperCharged-only offer here. Not greyed
/// out, not with a padlock: absent. A discounts page that is half
/// things you cannot have is a worse page than a shorter honest one,
/// and the place to sell the upgrade is the paywall, where the whole
/// comparison is laid out.
class PlusDiscountsTab extends StatefulWidget {
  final MembershipTier tier;

  /// Which offers are bookmarked. Owned by [PlusScreen] rather than by
  /// this tab, because the detail screen's bookmark button has to write
  /// to the same set and this tab is rebuilt out from under it.
  final Set<String> saved;

  final void Function(String id) onToggleSaved;

  /// Injected by the widget tests. Not @visibleForTesting: it is
  /// forwarded to MembershipApi, and that annotation forbids passing
  /// one on.
  final http.Client? client;

  const PlusDiscountsTab({
    super.key,
    required this.tier,
    required this.saved,
    required this.onToggleSaved,
    this.client,
  });

  @override
  State<PlusDiscountsTab> createState() => _PlusDiscountsTabState();
}

class _PlusDiscountsTabState extends State<PlusDiscountsTab> {
  String _category = 'All';

  List<PartnerDiscount> _offers = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final offers = await MembershipApi.fetchOffers(client: widget.client);

    if (!mounted) return;

    setState(() {
      // Null is a failure, not an empty directory. Without this a pull
      // with no signal would replace a good list with "no offers yet".
      if (offers != null) _offers = offers;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _offers.isEmpty) {
      return const PlusOffersSkeleton();
    }

    final available = _offers.where((d) => d.availableTo(widget.tier)).toList();

    final featured = available.where((d) => d.featured).firstOrNull;

    final categories = PartnerDiscount.categoriesOf(available);

    // ── THE FEATURED OFFER IS IN THE LIST TOO ──────────────────────
    //
    // It used to be hoisted out of the grid under All, on the reasoning
    // that the same offer twice on one screen reads as a bug. In
    // practice it reads as a missing offer: the banner is a promotion,
    // the grid is the directory, and somebody scanning the list for a
    // partner they know does not find them there. With one offer on,
    // All was a banner over an empty page.
    //
    // So the banner promotes it and the grid still lists it.
    final shown = available.where((d) {
      if (_category == 'All') return true;
      if (_category == 'Saved') return widget.saved.contains(d.id);
      return d.category == _category;
    }).toList();

    final onBanner = featured != null && _category == 'All';

    return PlusRefresh(
      onRefresh: _load,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (onBanner)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: _FeaturedBanner(
                  discount: featured,
                  tier: widget.tier,
                  onTap: () => _open(featured),
                ),
              ),
            ),
          SliverToBoxAdapter(
            child: SizedBox(
              height: 70,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
                itemCount: categories.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (context, i) => PlusPill(
                  label: categories[i],
                  selected: categories[i] == _category,
                  onTap: () => setState(() => _category = categories[i]),
                ),
              ),
            ),
          ),
          if (shown.isEmpty && !onBanner)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _Empty(
                message: _category == 'Saved'
                    ? 'Nothing saved yet. Tap the bookmark on an offer to '
                          'keep it here.'
                    : 'No offers in this category yet.',
              ),
            )
          else
            SliverPadding(
              // 16, not 4: the pill row ends flush with its own box, so
              // this is the entire gap between a pill and the card
              // under it. At 4 they read as one block - and the banner
              // above the pills gets 24, which made the tight side
              // look like a mistake rather than a choice.
              padding: EdgeInsets.fromLTRB(
                16,
                16,
                16,
                plusTabBottomInset(context),
              ),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  // ── A HEIGHT, NOT A RATIO ─────────────────────────
                  //
                  // childAspectRatio ties the cell's HEIGHT to the
                  // screen's WIDTH, and the card's content does not
                  // care how wide the screen is: a 92pt logo panel and
                  // four lines of text need the same room on every
                  // phone. At 0.72 the cells came out 26pt short on a
                  // 320pt screen and the text overflowed.
                  //
                  // Measured against the tallest card in the set - two
                  // lines of summary under the longest partner name.
                  mainAxisExtent: 236,
                ),
                delegate: SliverChildBuilderDelegate(
                  (context, i) => _DiscountCard(
                    discount: shown[i],
                    tier: widget.tier,
                    onTap: () => _open(shown[i]),
                  ),
                  childCount: shown.length,
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _open(PartnerDiscount discount) => Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => DiscountDetailScreen(
        discount: discount,
        tier: widget.tier,
        saved: widget.saved.contains(discount.id),
        onToggleSaved: () {
          widget.onToggleSaved(discount.id);
          // This tab is listening to nothing - the set lives above it -
          // so a bookmark set from the detail screen would not reach
          // the Saved filter until something else rebuilt this.
          if (mounted) setState(() {});
        },
      ),
    ),
  );
}

/// The one offer the section is leading with.
/// One radius for the clip, the border and the tap ripple. Three
/// literals drifting apart is how the ripple ends up a different shape
/// from the card.
const BorderRadius _radius = BorderRadius.all(Radius.circular(16));

class _FeaturedBanner extends StatelessWidget {
  final PartnerDiscount discount;
  final MembershipTier tier;
  final VoidCallback onTap;

  const _FeaturedBanner({
    required this.discount,
    required this.tier,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      borderRadius: _radius,
      child: InkWell(
        onTap: onTap,
        borderRadius: _radius,
        child: ClipRRect(
          borderRadius: _radius,
          child: Container(
            // foregroundDecoration, NOT decoration: the border is
            // painted ON TOP of the children, after the ClipRRect
            // above has already cut them to the same curve.
            //
            // As a background decoration it painted UNDER the grey
            // lower half, which then met the curve from beneath and
            // squared off the bottom corners.
            //
            // 1.5, not 1. A hairline gold edge on black all but
            // disappears on a phone, and this border is the only thing
            // marking the card as the featured one.
            foregroundDecoration: BoxDecoration(
              borderRadius: _radius,
              border: Border.all(color: PlusPalette.gold, width: 1.5),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 16, 18),
                  child: Row(
                    children: [
                      // The partner's logo when there is one, their name
                      // when there is not. The banner used to ignore
                      // logoUrl entirely, so a partner who HAD supplied
                      // artwork still showed as plain text here.
                      // ── THE LOGO NEEDS A LIGHT GROUND ──────────
                      //
                      // Partner artwork is overwhelmingly dark marks on
                      // transparency, drawn for a white page. Straight
                      // onto this banner's black it loaded fine and was
                      // invisible, which read as a missing image - and
                      // the same logo looked right in the grid card and
                      // on the detail screen, because both of those put
                      // it on PartnerLogo's grey panel.
                      //
                      // So: the same panel, as a tile that hugs the
                      // artwork rather than filling the row.
                      Flexible(
                        child: discount.logoUrl == null
                            ? Text(
                                discount.businessName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: DlType.body(
                                  fontSize: 23,
                                  fontWeight: FontWeight.w800,
                                  color: PlusPalette.text,
                                ),
                              )
                            : Align(
                                alignment: Alignment.centerLeft,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: ColoredBox(
                                    color: const Color(0xFFF2F2F2),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 8,
                                      ),
                                      child: CachedNetworkImage(
                                        imageUrl: discount.logoUrl!,
                                        height: 30,
                                        fit: BoxFit.contain,
                                        memCacheWidth: decodeWidthFor(context),
                                        errorWidget: (_, _, _) => Text(
                                          discount.businessName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: DlType.body(
                                            fontSize: 23,
                                            fontWeight: FontWeight.w800,
                                            color: PlusPalette.onGold,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                      ),
                      const SizedBox(width: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          // The lighter gold. This pill is the one
                          // thing on the banner's black half besides
                          // the logo, and the deep gold sank into it.
                          color: PlusPalette.goldText,
                          borderRadius: BorderRadius.circular(100),
                        ),
                        child: Text(
                          'FEATURED',
                          style: DlType.body(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.8,
                            color: PlusPalette.onGold,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  width: double.infinity,
                  color: PlusPalette.card,
                  padding: const EdgeInsets.fromLTRB(20, 20, 14, 20),
                  child: Row(
                    children: [
                      // Flexible + scaleDown, because the figure is
                      // unconstrained text in a Row and a long one
                      // ("£120 off") overflowed the card on a narrow
                      // phone. It stays 38 wherever there is room and
                      // shrinks only where there is not, which is right
                      // for a headline number - ellipsising "15% OFF"
                      // would be worse than making it smaller.
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: DlHeading(
                            discount.offer.forTier(tier) ?? '',
                            fontSize: 38,
                            color: PlusPalette.goldText,
                            height: 1,
                          ),
                        ),
                      ),
                      const SizedBox(width: 18),
                      Expanded(
                        child: Text(
                          discount.summary,
                          // Allowed to wrap. At this size the summary
                          // takes two lines on a normal phone, which is
                          // what gives the lower half its height.
                          style: DlType.body(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            height: 1.25,
                            color: PlusPalette.text,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      const Icon(
                        Icons.chevron_right_rounded,
                        color: PlusPalette.subtext,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DiscountCard extends StatelessWidget {
  final PartnerDiscount discount;
  final MembershipTier tier;
  final VoidCallback onTap;

  const _DiscountCard({
    required this.discount,
    required this.tier,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: PlusPalette.card,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PartnerLogo(discount: discount, height: 92),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    DlHeading(
                      discount.offer.forTier(tier) ?? '',
                      fontSize: 25,
                      color: PlusPalette.goldText,
                      height: 1,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      discount.businessName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: DlType.body(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: PlusPalette.text,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      discount.summary,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: DlType.body(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        height: 1.25,
                        color: PlusPalette.subtext,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      discount.category.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: DlType.body(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.9,
                        // The deeper gold, not the headline one. In the
                        // design this label sits back behind the figure
                        // above it; at goldText the two competed and the
                        // card had no clear first thing to read.
                        color: PlusPalette.gold,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  final String message;

  const _Empty({required this.message});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(40, 60, 40, 60),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(
            Icons.local_offer_outlined,
            size: 34,
            color: PlusPalette.subtext,
          ),
          const SizedBox(height: 12),
          Text(
            message,
            textAlign: TextAlign.center,
            style: DlType.body(
              fontSize: 14.5,
              fontWeight: FontWeight.w500,
              height: 1.4,
              color: PlusPalette.subtext,
            ),
          ),
        ],
      ),
    );
  }
}
