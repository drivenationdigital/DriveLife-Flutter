import 'dart:async';

import 'package:drivelife/models/membership_benefits.dart';
import 'package:drivelife/models/membership_tier.dart';
import 'package:drivelife/providers/membership_config_provider.dart';
import 'package:drivelife/screens/subscription/plus_theme.dart';
import 'package:drivelife/screens/subscription/plus_widgets.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// What the membership includes, as a checklist of things already on.
///
/// ── WHY THE COPY IS NOT WRITTEN HERE ────────────────────────────────
///
/// It comes from the server, through [MembershipConfigProvider] - the
/// same copy the paywall sells from, so the list somebody read before
/// paying and the list they see after paying cannot drift apart. One
/// source, two screens, and neither needs a build to change.
///
/// [MembershipBenefits] is still underneath it as the floor: the words
/// compiled into this build, used until the server has been reached
/// once. See MembershipConfig.
///
/// AND WHY THIS ONE WAITS WHERE THE PAYWALL DOES NOT
///
/// The paywall must never stop selling, so it draws bundled copy on
/// the first frame and corrects itself when the server answers. This
/// screen is the opposite case: it is a statement of what somebody has
/// already paid for, and bundled copy can be a build or two out of
/// date. On the one occasion the app has no answer at all - a first
/// launch, nothing cached, network still in flight - it shows a
/// skeleton for the moment that takes rather than asserting something
/// it is not sure of.
///
/// That is only ever that one occasion. A failed fetch leaves
/// [MembershipConfigProvider.loading] false, so the bundled copy draws
/// rather than a skeleton spinning for good.
class PlusPerksTab extends StatefulWidget {
  final MembershipTier tier;

  const PlusPerksTab({super.key, required this.tier});

  @override
  State<PlusPerksTab> createState() => _PlusPerksTabState();
}

class _PlusPerksTabState extends State<PlusPerksTab> {
  @override
  void initState() {
    super.initState();

    // Opening this tab is somebody asking what they are paying for, so
    // it is worth a look at the server. refresh() keeps its own hourly
    // freshness check and returns at once while that holds, so an
    // ordinary open costs nothing.
    unawaited(context.read<MembershipConfigProvider>().refresh(force: true));
  }

  @override
  Widget build(BuildContext context) {
    final config = context.watch<MembershipConfigProvider>();

    // 'bundled' means neither the cache nor the server has answered
    // yet. With a fetch still running, that is the one genuine
    // nothing-to-show state; without one it is the fallback, and the
    // fallback is real copy.
    if (config.source == 'bundled' && config.loading) {
      return const PlusPerksSkeleton();
    }

    final benefits = config.config.benefitsFor(widget.tier);

    return PlusRefresh(
      // Forced, because refresh() throttles itself to an hour and a
      // pull that quietly did nothing is worse than no pull at all.
      onRefresh: () =>
          context.read<MembershipConfigProvider>().refresh(force: true),
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(16, 18, 16, plusTabBottomInset(context)),
        // One more than the benefits: index 0 is the heading, so the
        // list scrolls as one piece rather than a fixed title with a
        // short scroller under it.
        itemCount: benefits.length + 1,
        separatorBuilder: (_, index) => SizedBox(height: index == 0 ? 14 : 10),
        itemBuilder: (context, index) {
          if (index == 0) {
            return Text(
              'Included with your membership',
              style: DlType.body(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: PlusPalette.subtext,
              ),
            );
          }

          return _PerkRow(benefit: benefits[index - 1]);
        },
      ),
    );
  }
}

class _PerkRow extends StatelessWidget {
  final MembershipBenefit benefit;

  const _PerkRow({required this.benefit});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: PlusPalette.card,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 46,
            height: 46,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: PlusPalette.chip,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(benefit.icon, size: 22, color: PlusPalette.goldText),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  benefit.title,
                  style: DlType.body(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: PlusPalette.text,
                  ),
                ),
                // Only when there is one. A benefit that explains
                // itself in its title gets no second line - see the
                // note on MembershipBenefit.detail.
                if (benefit.detail.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    benefit.detail,
                    style: DlType.body(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      height: 1.35,
                      color: PlusPalette.subtext,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.check_rounded,
                size: 17,
                color: PlusPalette.goldText,
              ),
              const SizedBox(width: 4),
              Text(
                'Active',
                style: DlType.body(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: PlusPalette.goldText,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
