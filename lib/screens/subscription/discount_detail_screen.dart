import 'package:drivelife/models/membership_tier.dart';
import 'package:drivelife/models/partner_discount.dart';
import 'package:drivelife/screens/subscription/plus_theme.dart';
import 'package:drivelife/screens/subscription/plus_widgets.dart';
import 'package:drivelife/screens/subscription/redeem_screen.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

/// One partner offer in full, with the button that hands it over.
///
/// ── THE BUTTON IS THE SCREEN ────────────────────────────────────────
///
/// Everything above it is there to get somebody to the point of using
/// the discount, so the action is pinned to the bottom rather than
/// sitting at the end of the scroll. Somebody standing at a till does
/// not want to find it.
///
/// What it DOES depends on [PartnerDiscount.method], and the three are
/// genuinely different: a QR opens a screen, a code goes to the
/// clipboard, a URL leaves the app. Same button, three verbs - which
/// is why the label says which one before it is pressed.
class DiscountDetailScreen extends StatefulWidget {
  final PartnerDiscount discount;
  final MembershipTier tier;
  final bool saved;
  final VoidCallback onToggleSaved;

  const DiscountDetailScreen({
    super.key,
    required this.discount,
    required this.tier,
    required this.saved,
    required this.onToggleSaved,
  });

  @override
  State<DiscountDetailScreen> createState() => _DiscountDetailScreenState();
}

class _DiscountDetailScreenState extends State<DiscountDetailScreen> {
  late bool _saved = widget.saved;
  bool _termsOpen = false;

  @override
  Widget build(BuildContext context) {
    final d = widget.discount;
    final offer = d.offer.forTier(widget.tier);

    return Scaffold(
      backgroundColor: PlusPalette.background,
      appBar: AppBar(
        backgroundColor: PlusPalette.background,
        foregroundColor: PlusPalette.text,
        elevation: 0,
        actions: [
          IconButton(
            tooltip: _saved ? 'Saved' : 'Save this offer',
            onPressed: () {
              setState(() => _saved = !_saved);
              widget.onToggleSaved();
            },
            icon: Icon(
              _saved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
              color: _saved ? PlusPalette.goldText : PlusPalette.text,
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: PartnerLogo(discount: d, height: 80),
                  ),
                  const SizedBox(height: 18),
                  _OfferCard(
                    discount: d,
                    offer: offer,
                    // A tier with no offer still reaches this screen
                    // from a deep link or a stale list, so the card
                    // has to have something to say.
                    tier: widget.tier,
                  ),
                  const SizedBox(height: 26),
                  _Section(title: 'How to redeem', body: d.howToRedeem),
                  const SizedBox(height: 22),
                  _Section(title: 'About ${d.businessName}', body: d.about),
                  const SizedBox(height: 22),
                  _Terms(
                    text: d.terms,
                    open: _termsOpen,
                    onToggle: () => setState(() => _termsOpen = !_termsOpen),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: PlusButton(
                label: _actionLabel(offer),
                icon: _actionIcon(),
                // No offer for this tier means nothing to hand over.
                // Disabled rather than hidden, so the screen does not
                // silently lose its reason for existing.
                onPressed: offer == null ? null : _redeem,
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _actionLabel(String? offer) => switch (widget.discount.method) {
    RedemptionMethod.qr =>
      offer == null ? 'Not available on ${widget.tier.label}' : 'Redeem $offer',
    RedemptionMethod.code => 'Copy discount code',
    RedemptionMethod.url => 'Open members-only page',
  };

  IconData _actionIcon() => switch (widget.discount.method) {
    RedemptionMethod.qr => Icons.qr_code_2_rounded,
    RedemptionMethod.code => Icons.content_copy_rounded,
    RedemptionMethod.url => Icons.open_in_new_rounded,
  };

  Future<void> _redeem() async {
    final value = widget.discount.redemption.forTier(widget.tier);

    if (value == null) return;

    switch (widget.discount.method) {
      case RedemptionMethod.qr:
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) =>
                RedeemScreen(discount: widget.discount, tier: widget.tier),
          ),
        );

      case RedemptionMethod.code:
        await Clipboard.setData(ClipboardData(text: value));

        if (!mounted) return;

        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Copied $value')));

      case RedemptionMethod.url:
        final uri = Uri.tryParse(value);

        // A malformed URL in the partner data must not throw on a
        // button press. Say so and stay put.
        final opened =
            uri != null &&
            await launchUrl(uri, mode: LaunchMode.externalApplication);

        if (!mounted || opened) return;

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open that link')),
        );
    }
  }
}

/// The gold plate: the offer, who it is for, and how often.
class _OfferCard extends StatelessWidget {
  final PartnerDiscount discount;
  final String? offer;
  final MembershipTier tier;

  const _OfferCard({
    required this.discount,
    required this.offer,
    required this.tier,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      decoration: BoxDecoration(
        gradient: PlusPalette.goldCard,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'MEMBER OFFER',
            style: DlType.body(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.6,
              color: PlusPalette.onGold,
            ),
          ),
          const SizedBox(height: 8),
          DlHeading(
            offer ?? 'Not on ${tier.label}',
            fontSize: 52,
            color: PlusPalette.onGold,
            height: 0.95,
            maxLines: 2,
          ),
          const SizedBox(height: 8),
          Text(
            offer == null
                ? 'This partner does not offer a '
                      '${tier.label} discount.'
                : 'Exclusive to DriveLife ${tier.label} members at '
                      '${discount.businessName}',
            style: DlType.body(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              height: 1.3,
              color: PlusPalette.onGold,
            ),
          ),
          const SizedBox(height: 16),
          Divider(height: 1, color: PlusPalette.onGold.withValues(alpha: 0.25)),
          const SizedBox(height: 14),
          _Fact('How often', discount.howOften),
          const SizedBox(height: 10),
          // The two tickboxes from the brief, as the one line a member
          // needs: where this can actually be used.
          _Fact('Where', discount.locations.map((l) => l.label).join(' · ')),
        ],
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  final String label;
  final String value;

  const _Fact(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: DlType.body(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: PlusPalette.onGold.withValues(alpha: 0.65),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: DlType.body(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: PlusPalette.onGold,
          ),
        ),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  final String title;
  final String body;

  const _Section({required this.title, required this.body});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        DlHeading(title, fontSize: 24, color: PlusPalette.text),
        const SizedBox(height: 8),
        Text(
          body,
          style: DlType.body(
            fontSize: 16,
            fontWeight: FontWeight.w500,
            height: 1.45,
            color: PlusPalette.subtext,
          ),
        ),
      ],
    );
  }
}

class _Terms extends StatelessWidget {
  final String text;
  final bool open;
  final VoidCallback onToggle;

  const _Terms({
    required this.text,
    required this.open,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: PlusPalette.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 14, 16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Terms',
                      style: DlType.body(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: PlusPalette.text,
                      ),
                    ),
                  ),
                  AnimatedRotation(
                    turns: open ? 0.5 : 0,
                    duration: const Duration(milliseconds: 160),
                    child: const Icon(
                      Icons.keyboard_arrow_down_rounded,
                      color: PlusPalette.text,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (open)
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  text,
                  style: DlType.body(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w500,
                    height: 1.45,
                    color: PlusPalette.subtext,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
