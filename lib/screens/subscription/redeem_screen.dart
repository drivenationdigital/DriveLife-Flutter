import 'dart:async';

import 'package:drivelife/models/membership_tier.dart';
import 'package:drivelife/models/partner_discount.dart';
import 'package:drivelife/providers/account_provider.dart';
import 'package:drivelife/screens/subscription/plus_theme.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';

/// The code a partner scans.
///
/// ── WHY IT ROTATES ──────────────────────────────────────────────────
///
/// A member discount that can be screenshotted and sent to a group
/// chat is not a member discount. The QR carries a value that changes
/// every [_rotation], and the screen says so - which is the part that
/// does the work, because the deterrent only functions if the person
/// at the till knows to look.
///
/// The typed code below it does NOT rotate: it is the partner's own
/// fixed code for online baskets, where there is nobody to check a
/// moving one.
///
/// shortcut: the rotating half is generated on the device from the
/// clock, so it proves nothing to a server. Replace with a signed
/// token from the membership endpoint before any partner is asked to
/// honour it.
class RedeemScreen extends StatefulWidget {
  final PartnerDiscount discount;
  final MembershipTier tier;

  const RedeemScreen({super.key, required this.discount, required this.tier});

  @override
  State<RedeemScreen> createState() => _RedeemScreenState();
}

class _RedeemScreenState extends State<RedeemScreen> {
  static const Duration _rotation = Duration(seconds: 30);

  Timer? _timer;
  late int _nonce =
      DateTime.now().millisecondsSinceEpoch ~/ _rotation.inMilliseconds;

  @override
  void initState() {
    super.initState();

    _timer = Timer.periodic(_rotation, (_) {
      if (mounted) setState(() => _nonce++);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final code = widget.discount.redemption.forTier(widget.tier) ?? '';
    final offer = widget.discount.offer.forTier(widget.tier) ?? '';

    final user = context.watch<AccountManager>().activeAccount?.user;

    final name = [
      user?.firstName ?? '',
      user?.lastName ?? '',
    ].where((p) => p.trim().isNotEmpty).join(' ').trim();

    return Scaffold(
      backgroundColor: PlusPalette.background,
      appBar: AppBar(
        backgroundColor: PlusPalette.background,
        foregroundColor: PlusPalette.text,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.close_rounded),
          onPressed: () => Navigator.pop(context),
        ),
        centerTitle: true,
        title: Text(
          'Your code',
          style: DlType.body(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            color: PlusPalette.text,
          ),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
          children: [
            Text(
              widget.discount.businessName,
              textAlign: TextAlign.center,
              style: DlType.body(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: PlusPalette.text,
              ),
            ),
            const SizedBox(height: 6),
            DlHeading(
              offer,
              fontSize: 42,
              color: PlusPalette.goldText,
              height: 1,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            Center(
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: PlusPalette.gold, width: 2),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x44AE9159),
                      blurRadius: 36,
                      offset: Offset(0, 6),
                    ),
                  ],
                ),
                child: _Shine(
                  child: QrImageView(
                    // The rotating half is what makes a screenshot stale.
                    data: '$code|${widget.tier.name}|$_nonce',
                    size: 232,
                    // White drawn by the container above, so the code
                    // itself keeps its quiet zone inside the padding.
                    backgroundColor: Colors.white,
                    eyeStyle: const QrEyeStyle(
                      eyeShape: QrEyeShape.square,
                      color: Colors.black,
                    ),
                    dataModuleStyle: const QrDataModuleStyle(
                      dataModuleShape: QrDataModuleShape.square,
                      color: Colors.black,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 20),
            _Marquee(
              text:
                  'DRIVELIFE ${widget.tier.label.toUpperCase()} · LIVE CODE'
                  '${name.isEmpty ? '' : ' · ${name.toUpperCase()}'}'
                  ' · MEMBER 004 218 · ',
            ),
            const SizedBox(height: 20),
            _OnlineCode(code: code),
            const SizedBox(height: 16),
            Text(
              'Show this screen at the till. Screenshots will not be '
              'accepted, as the code changes every '
              '${_rotation.inSeconds} seconds.',
              textAlign: TextAlign.center,
              style: DlType.body(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                height: 1.45,
                color: PlusPalette.subtext,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A band of light that rakes across the code, forever.
///
/// ── TWO JOBS, AND THE SECOND IS THE REAL ONE ────────────────────────
///
/// It looks like a live card, and it goes on looking like one in a
/// photograph of the screen - which is to say it does not. The strip
/// below says the code rotates; this is the part somebody at a till
/// notices without being told, because a still screenshot has no
/// moving highlight on it.
///
/// ── WHY IT IS THIS FAINT ────────────────────────────────────────────
///
/// A QR code is read by thresholding black against white, and every
/// point of white laid over a dark module eats into that margin. The
/// band peaks at 0.22 alpha and crosses any given module for a
/// fraction of a second, which no scanner notices - but it is the
/// reason this must not be "turned up" without testing a real scan at
/// an angle, in bad light, on a cheap phone.
class _Shine extends StatefulWidget {
  final Widget child;

  const _Shine({required this.child});

  @override
  State<_Shine> createState() => _ShineState();
}

class _ShineState extends State<_Shine> with SingleTickerProviderStateMixin {
  // Eager, for the reason spelled out on PlusScreen._tabs.
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();

    _controller = AnimationController(
      vsync: this,
      // The sweep itself is quick; most of this is the pause between
      // sweeps. A highlight crossing every second is a strobe, not a
      // sheen - see the curve below, which spends two thirds of the
      // cycle parked off the left edge. The pass got shorter (0.32 of
      // the cycle, from 0.4) and the rest longer, which is what makes
      // it read as a glint rather than a wipe.
      duration: const Duration(milliseconds: 2800),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            child: ClipRect(
              child: AnimatedBuilder(
                animation: _controller,
                builder: (context, _) {
                  // 0 to 1 over the first 40% of the cycle, then held
                  // off-screen for the rest. Interval does the waiting
                  // so there is no second controller or timer.
                  final t = const Interval(
                    0,
                    0.32,
                    curve: Curves.easeInOutCubic,
                  ).transform(_controller.value);

                  // Travels from fully off the left to fully off the
                  // right, measured in multiples of the box's width -
                  // which is what Alignment's -1..1 already means, so
                  // the band needs twice that range to clear both
                  // edges.
                  final x = -2.0 + t * 4.0;

                  // ── SHAPED, NOT BRIGHTER ──────────────────────
                  //
                  // The white core is still 0.22 and must stay there,
                  // for the scanning reason above. What makes this
                  // read as glass rather than as a grey wash is the
                  // SHAPE of the band: a narrow bright core with warm
                  // shoulders either side, which is how a specular
                  // highlight on a curved surface actually falls.
                  //
                  // The shoulders are the section's gold rather than
                  // more white. Gold is around half the luminance of
                  // white, so at 0.10 it lifts a black module by
                  // about 15/255 against the core's 56 - it buys the
                  // glint depth for almost none of the margin a
                  // scanner needs.
                  return DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        // Narrower than it was (0.45, from 0.6), so
                        // the pass reads as a glint crossing rather
                        // than a panel sliding over.
                        begin: Alignment(x - 0.45, -1),
                        end: Alignment(x + 0.45, 1),
                        colors: [
                          Colors.white.withValues(alpha: 0),
                          PlusPalette.goldText.withValues(alpha: 0.10),
                          Colors.white.withValues(alpha: 0.22),
                          PlusPalette.goldText.withValues(alpha: 0.10),
                          Colors.white.withValues(alpha: 0),
                        ],
                        stops: const [0.0, 0.38, 0.5, 0.62, 1.0],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The copy-the-code row, for an online basket.
class _OnlineCode extends StatelessWidget {
  final String code;

  const _OnlineCode({required this.code});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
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
                  'Shopping online? Use this code',
                  style: DlType.body(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: PlusPalette.subtext,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  code,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: DlType.body(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.6,
                    color: PlusPalette.text,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          OutlinedButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: code));

              if (!context.mounted) return;

              ScaffoldMessenger.of(
                context,
              ).showSnackBar(SnackBar(content: Text('Copied $code')));
            },
            style: OutlinedButton.styleFrom(
              foregroundColor: PlusPalette.goldText,
              side: const BorderSide(color: PlusPalette.gold),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(100),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            ),
            child: Text(
              'Copy',
              style: DlType.body(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: PlusPalette.goldText,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The strip that scrolls under the code.
///
/// Its job is to be impossible to fake in a screenshot: a still image
/// of a moving band of the member's own name is obviously a still
/// image. It is a deterrent that the person at the till reads, not a
/// check anything enforces.
class _Marquee extends StatefulWidget {
  final String text;

  const _Marquee({required this.text});

  @override
  State<_Marquee> createState() => _MarqueeState();
}

class _MarqueeState extends State<_Marquee>
    with SingleTickerProviderStateMixin {
  // Eager, for the reason spelled out on PlusScreen._tabs: a lazy
  // `late final` holding a vsync controller constructs itself in
  // dispose() if build never touched it, and looks up a TickerMode
  // ancestor that is no longer there.
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();

    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 12),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = DlType.body(
      fontSize: 13,
      fontWeight: FontWeight.w800,
      letterSpacing: 1.4,
      color: PlusPalette.goldText,
    );

    return Container(
      height: 38,
      decoration: const BoxDecoration(
        border: Border.symmetric(
          horizontal: BorderSide(color: PlusPalette.line),
        ),
      ),
      clipBehavior: Clip.hardEdge,
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Measured once per layout, not per frame: the width of the
          // string is what one full cycle has to travel, and measuring
          // it inside the animation would lay out text 60 times a
          // second.
          final painter = TextPainter(
            text: TextSpan(text: widget.text, style: style),
            textDirection: TextDirection.ltr,
          )..layout();

          final width = painter.width;

          // Enough copies to cover the band plus one to slide in.
          final copies = (constraints.maxWidth / width).ceil() + 1;

          return AnimatedBuilder(
            animation: _controller,
            builder: (context, child) => Transform.translate(
              offset: Offset(-_controller.value * width, 0),
              child: child,
            ),
            // ── WHY OverflowBox ────────────────────────────────
            //
            // The Row is deliberately WIDER than the band - that is
            // what there is to scroll. Laid out against the band's
            // own maxWidth it reported an overflow on every frame
            // and drew the yellow stripes over the code.
            //
            // OverflowBox hands it an unbounded width so its natural
            // size is allowed to be the real one. Nothing escapes:
            // the Container above clips, which is what the clip was
            // always for.
            child: OverflowBox(
              maxWidth: double.infinity,
              alignment: Alignment.centerLeft,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < copies + 1; i++)
                    Text(widget.text, style: style, maxLines: 1),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
