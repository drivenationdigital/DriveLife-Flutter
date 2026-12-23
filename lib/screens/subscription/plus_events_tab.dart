import 'dart:async';

import 'package:drivelife/api/membership_api.dart';
import 'package:drivelife/models/membership_tier.dart';
import 'package:drivelife/models/plus_event.dart';
import 'package:drivelife/routes.dart';
import 'package:drivelife/screens/subscription/plus_theme.dart';
import 'package:drivelife/screens/subscription/plus_widgets.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:drivelife/utils/image_decode.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

/// Events with something in them for a member.
///
/// The list comes from `GET app/v2/membership/events`, which selects on
/// the two ACF fields on an event: `drivelife_member_exclusive` and
/// `member_discount`.
class PlusEventsTab extends StatefulWidget {
  final MembershipTier tier;

  /// Test seam, as in [MembershipApi]. The house pattern - see
  /// notification_reply.dart.
  @visibleForTesting
  final http.Client? client;

  const PlusEventsTab({super.key, required this.tier, this.client});

  @override
  State<PlusEventsTab> createState() => _PlusEventsTabState();
}

class _PlusEventsTabState extends State<PlusEventsTab> {
  bool _mine = false;
  bool _discountedOnly = false;

  List<PlusEvent> _events = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final events = await MembershipApi.fetchEvents(client: widget.client);

    if (!mounted) return;

    setState(() {
      // Null is a failure, not an empty diary. This is what stops a
      // pull with no signal replacing a good list with "no events on"
      // - the list that was there stays there.
      if (events != null) _events = events;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading && _events.isEmpty) {
      return const PlusEventsSkeleton();
    }

    // Somebody who has not joined is shown what Plus would get them,
    // because this screen is the pitch as much as the diary. A member
    // sees their own tier's number.
    final viewing = widget.tier.isMember ? widget.tier : MembershipTier.plus;

    // One flag covers both halves of "mine": the attendance table
    // holds people who tapped going AND people whose ticket the sync
    // put there. See dl_attend_sync_tickets().
    final booked = _events.where((e) => e.going).toList();

    var shown = _mine ? booked : _events;

    // Only ever applied to the full list. "My events, but only the
    // discounted ones" is a filter on three rows, and the toggle is
    // hidden on that tab for the same reason.
    if (!_mine && _discountedOnly) {
      shown = shown.where((e) => e.offersSomethingTo(viewing)).toList();
    }

    final discountedCount = _events
        .where((e) => e.offersSomethingTo(viewing))
        .length;

    return PlusRefresh(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(16, 16, 16, plusTabBottomInset(context)),
        children: [
          Row(
            children: [
              Expanded(
                child: PlusPill(
                  label: 'All Events',
                  count: '${_events.length}',
                  selected: !_mine,
                  selectedColor: Colors.white,
                  large: true,
                  onTap: () => setState(() => _mine = false),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: PlusPill(
                  label: 'My Events',
                  count: '${booked.length}',
                  selected: _mine,
                  selectedColor: Colors.white,
                  large: true,
                  onTap: () => setState(() => _mine = true),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (!_mine) ...[
            _DiscountToggle(
              value: _discountedOnly,
              count: discountedCount,
              tier: widget.tier,
              onChanged: (v) => setState(() => _discountedOnly = v),
            ),
            const SizedBox(height: 12),
          ],
          for (final event in shown) ...[
            _EventRow(event: event, mine: _mine, tier: viewing),
            const SizedBox(height: 12),
          ],
          if (shown.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 48),
              child: Text(
                _mine
                    ? 'No tickets yet. Anything you book shows up here.'
                    : 'No events with a member price right now.',
                textAlign: TextAlign.center,
                style: DlType.body(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w500,
                  height: 1.4,
                  color: PlusPalette.subtext,
                ),
              ),
            ),
          if (_mine) ...[
            const SizedBox(height: 4),
            PlusButton(
              label: 'Find more events',
              outlined: true,
              onPressed: () => setState(() => _mine = false),
            ),
          ],
        ],
      ),
    );
  }
}

class _DiscountToggle extends StatelessWidget {
  final bool value;
  final int count;
  final MembershipTier tier;
  final ValueChanged<bool> onChanged;

  const _DiscountToggle({
    required this.value,
    required this.count,
    required this.tier,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
      decoration: BoxDecoration(
        color: PlusPalette.card,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Member discounts only',
                  style: DlType.body(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                    color: PlusPalette.text,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '$count ${count == 1 ? 'event' : 'events'} with a '
                  'DriveLife ${tier.label} price',
                  style: DlType.body(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: PlusPalette.subtext,
                  ),
                ),
              ],
            ),
          ),
          Switch(
            value: value,
            onChanged: onChanged,
            activeThumbColor: Colors.white,
            activeTrackColor: PlusPalette.gold,
            inactiveThumbColor: Colors.white,
            inactiveTrackColor: PlusPalette.chip,
            trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
          ),
        ],
      ),
    );
  }
}

class _EventRow extends StatelessWidget {
  final PlusEvent event;

  /// On My Events the offer is replaced by the ticket you already
  /// hold. Showing a member price beside a ticket you have bought is
  /// an advert for something you cannot buy again.
  final bool mine;

  /// Whose discount to show. The viewer's tier, or Plus for somebody
  /// who has not joined - see the build above.
  final MembershipTier tier;

  const _EventRow({
    required this.event,
    required this.mine,
    required this.tier,
  });

  void _open(BuildContext context) {
    // EventDetailScreen reads only id and site off the map and
    // refetches the rest, and the server row carries both - so this
    // passes the real row rather than a stub.
    Navigator.pushNamed(
      context,
      AppRoutes.eventDetail,
      arguments: {'event': event.raw},
    );
  }

  @override
  Widget build(BuildContext context) {
    final highlight = event.offersSomethingTo(tier) && !mine;
    final saving = event.savingFor(tier);
    final exclusive = event.exclusiveLabel;
    final away = event.away;

    // The border lives on the OUTER box, which does not clip. A single
    // Container that both draws a border and clips its child paints
    // the child over the border where the two meet - which is why the
    // top and left edges were coming out short.
    //
    // The Material inside is the card's background AND the surface the
    // tap ripple is drawn on. An InkWell outside an opaque box has
    // nowhere to draw, so the tap would look like nothing happened.
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: highlight ? PlusPalette.gold : Colors.transparent,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(13),
        child: Material(
          color: PlusPalette.card,
          child: InkWell(
            onTap: () => _open(context),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 108pt wide and stretched to the row's height, so
                  // the decode is capped to the box rather than the
                  // full Cloudflare original.
                  if (event.image.isEmpty)
                    Container(width: 108, color: PlusPalette.chip)
                  else
                    Image.network(
                      event.image,
                      width: 108,
                      fit: BoxFit.cover,
                      cacheWidth: decodeWidthAt(context, 108),
                      // An event whose cover has gone must not take
                      // the row down with it: the block reads as
                      // "no photo".
                      errorBuilder: (_, _, _) =>
                          Container(width: 108, color: PlusPalette.chip),
                    ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (mine) ...[
                            const _Tag(
                              icon: Icons.check_rounded,
                              label: "You're going",
                            ),
                            const SizedBox(height: 8),
                          ] else if (exclusive != null) ...[
                            // Exclusivity outranks a percentage: a
                            // discount on an event you cannot attend
                            // is the wrong thing to lead with.
                            _Tag(icon: Icons.lock_rounded, label: exclusive),
                            const SizedBox(height: 8),
                          ] else if (saving != null) ...[
                            _Tag(icon: Icons.star_rounded, label: saving),
                            const SizedBox(height: 8),
                          ],
                          Text(
                            event.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: DlType.body(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: PlusPalette.text,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            event.when,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: DlType.body(
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: PlusPalette.subtext,
                            ),
                          ),
                          // Plenty of events have no address on them
                          // yet, and an empty line leaves a gap that
                          // reads as a rendering fault.
                          if (event.venue.isNotEmpty)
                            Text(
                              event.venue,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: DlType.body(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w500,
                                color: PlusPalette.subtext,
                              ),
                            ),
                          // Its own line. Sharing one with the venue
                          // meant a long venue name ellipsised the
                          // distance away entirely, which is the one
                          // part of the line that is never longer
                          // than six characters.
                          if (away != null)
                            Text(
                              away,
                              maxLines: 1,
                              style: DlType.body(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w500,
                                color: PlusPalette.subtext,
                              ),
                            ),
                          // An exclusive event can also carry a
                          // discount. The tag said who gets in; this
                          // says what it costs them.
                          if (!mine && exclusive != null && saving != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(
                                saving,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: DlType.body(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: PlusPalette.goldText,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  final IconData icon;
  final String label;

  const _Tag({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: PlusPalette.chip,
        borderRadius: BorderRadius.circular(100),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: PlusPalette.goldText),
          const SizedBox(width: 5),
          // Flexible, because the pill sits in a column barely 150pt
          // wide beside the event thumbnail, and "Members save 20%"
          // is longer than that on a small phone. One line always -
          // a pill that wraps stops being a pill - so it ellipsises
          // in the corner case rather than striping the row.
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: DlType.body(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: PlusPalette.text,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
