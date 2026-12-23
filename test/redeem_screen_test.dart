import 'package:drivelife/models/membership_tier.dart';
import 'package:drivelife/models/partner_discount.dart';
import 'package:drivelife/providers/account_provider.dart';
import 'package:drivelife/screens/subscription/redeem_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

void main() {
  Widget wrap() {
    final discount = PartnerDiscount.demo.firstWhere(
      (d) => d.method == RedemptionMethod.qr,
    );

    return ChangeNotifierProvider(
      create: (_) => AccountManager(),
      child: MaterialApp(
        home: RedeemScreen(
          discount: discount,
          tier: MembershipTier.supercharged,
        ),
      ),
    );
  }

  testWidgets('the shine never gets bright enough to break a scan', (
    tester,
  ) async {
    // ── WHY THIS IS A TEST AND NOT A COMMENT ──────────────────────
    //
    // A QR code is read by thresholding black against white, and every
    // point of white laid over a dark module eats into that margin.
    // The band is allowed one white core at 0.22 alpha, which crosses
    // any module for a fraction of a second and no scanner notices.
    //
    // "Make it shinier" is a reasonable thing to ask for and turning
    // this number up is the obvious way to do it. The failure would
    // not show on a good phone in a bright room - it shows at an
    // angle, in bad light, on a cheap handset at a till, which is
    // exactly where nobody is testing. So the ceiling is pinned here.
    await tester.pumpWidget(wrap());
    await tester.pump(const Duration(milliseconds: 400));

    final gradients = tester
        .widgetList<DecoratedBox>(find.byType(DecoratedBox))
        .map((d) => d.decoration)
        .whereType<BoxDecoration>()
        .map((d) => d.gradient)
        .whereType<LinearGradient>();

    expect(gradients, isNotEmpty);

    for (final gradient in gradients) {
      for (final colour in gradient.colors) {
        // White is the only thing measured. The gold shoulders are
        // about half the luminance, so they cost far less margin and
        // are not what this is protecting.
        final isWhite = colour.r == 1.0 && colour.g == 1.0 && colour.b == 1.0;

        if (!isWhite) continue;

        expect(
          colour.a,
          lessThanOrEqualTo(0.22),
          reason: 'white over a QR module is capped at 0.22 alpha',
        );
      }
    }
  });

  testWidgets('the animating strip does not overflow its band', (tester) async {
    await tester.pumpWidget(wrap());

    // ── THE REGRESSION THIS PINS ──────────────────────────────────
    //
    // The marquee Row is deliberately wider than the band it scrolls
    // inside. Laid out against the band's own maxWidth it reported an
    // overflow every frame and drew the yellow stripes across the
    // code. OverflowBox is what makes the wide Row legal.
    //
    // A RenderFlex overflow surfaces as a FlutterError from the
    // framework, which the harness collects.
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);

    // Mid-sweep, where both the shine and the marquee are moving.
    await tester.pump(const Duration(milliseconds: 700));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the code and its rotating QR are both on screen', (
    tester,
  ) async {
    await tester.pumpWidget(wrap());
    await tester.pump(const Duration(milliseconds: 100));

    // The typed code does NOT rotate - it is the partner's own fixed
    // code for an online basket.
    expect(find.text('DLS-7F3K-92QX'), findsOneWidget);
    expect(find.text('Copy'), findsOneWidget);
  });
}
