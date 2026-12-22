/// The recap as a picture you can post.
///
/// ── WHY THIS EXISTS AT ALL ──────────────────────────────────────────
///
/// Because a Wrapped that cannot leave the app is a report. The whole
/// reason anybody builds one of these is the last slide ending up on
/// somebody's story, where it is seen by people who do not have the
/// app — and a share that sends a sentence and a link asks them to
/// take it on trust that there was something worth seeing.
///
/// The Share your recap button used to do nothing at all. This is what
/// it was always meant to do.
///
/// ── AND WHY IT IS DRAWN RATHER THAN SCREENSHOTTED ───────────────────
///
/// A screenshot of the story carries a progress bar, a close button, a
/// status bar and whatever the phone does to its corners. It is also
/// mid-animation half the time, because the content arrives over the
/// first half of every slide.
///
/// This is laid out once, at one fixed size, independent of the device
/// it is made on — so the card a five-year-old Android makes and the
/// card an iPhone makes are the same card. Same reasoning as
/// VehicleShareSheet, which this follows deliberately.
library;

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:drivelife/screens/recap/recap_slides.dart';
import 'package:drivelife/screens/recap/recap_stats.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// The card's drawn width in logical pixels.
///
/// Captured at [_pixelRatio] so the file is 1080 across - the width
/// Instagram, WhatsApp and Messages all treat as full resolution.
const double _cardWidth = 540;

/// 9:16, which is the shape of a story. A square card gets letterboxed
/// with grey bars down both sides by the one place this is most likely
/// to be posted.
const double _cardHeight = 960;

const double _pixelRatio = 2;

const Color _ink = Color(0xFF0B0B0B);

/// Shows the card, then offers to send it.
///
/// The preview is not decoration. This card carries somebody's year on
/// it, including how they rank against other people, and a share sheet
/// that fires straight into the OS gives them no idea what they just
/// put in front of their friends. Seeing it first is what makes
/// sharing it a decision.
class RecapShareSheet {
  static Future<void> show(BuildContext context, RecapStats stats) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _RecapShareSheet(stats: stats),
    );
  }
}

class _RecapShareSheet extends StatefulWidget {
  const _RecapShareSheet({required this.stats});

  final RecapStats stats;

  @override
  State<_RecapShareSheet> createState() => _RecapShareSheetState();
}

class _RecapShareSheetState extends State<_RecapShareSheet> {
  final GlobalKey _cardKey = GlobalKey();

  bool _busy = false;

  Future<void> _share() async {
    if (_busy) return;

    setState(() => _busy = true);

    try {
      final bytes = await _capture();

      if (bytes == null) {
        _say('Could not make the image.');

        return;
      }

      final dir = await getTemporaryDirectory();

      // Named per year rather than per moment, so sharing twice
      // replaces one temporary file instead of leaving a trail of them
      // in the cache directory.
      final file = File('${dir.path}/drivelife_recap_${widget.stats.year}.png');

      await file.writeAsBytes(bytes, flush: true);

      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(file.path, mimeType: 'image/png')],
          text: 'My ${widget.stats.year} on DriveLife.',
          subject: 'My ${widget.stats.year} on DriveLife',
        ),
      );

      if (mounted) Navigator.of(context).maybePop();
    } catch (e) {
      debugPrint('[RecapShare] failed: $e');

      _say('Could not make the image.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<Uint8List?> _capture() async {
    // The card is off-screen in an Offstage and has to have been laid
    // out and painted before it can be turned into an image.
    await WidgetsBinding.instance.endOfFrame;

    if (!mounted) return null;

    final object = _cardKey.currentContext?.findRenderObject();

    if (object is! RenderRepaintBoundary) return null;

    final image = await object.toImage(pixelRatio: _pixelRatio);

    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);

      return data?.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  void _say(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 14, 20, bottom > 0 ? 8 : 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 42,
              height: 4,
              decoration: BoxDecoration(
                color: const Color(0xFFDDDDDD),
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            const SizedBox(height: 16),

            // ── THE PREVIEW AND THE CAPTURE ARE THE SAME WIDGET ────
            //
            // Scaled down to fit the sheet rather than rebuilt
            // smaller. Two copies would be two things to keep in step,
            // and the one that gets shared would be the one nobody
            // ever looked at.
            Flexible(
              child: FittedBox(
                child: RepaintBoundary(
                  key: _cardKey,
                  child: _RecapCard(stats: widget.stats),
                ),
              ),
            ),

            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              height: 52,
              child: FilledButton.icon(
                onPressed: _busy ? null : _share,
                style: FilledButton.styleFrom(
                  backgroundColor: kRecapGold,
                  foregroundColor: Colors.white,
                  shape: const StadiumBorder(),
                ),
                icon: _busy
                    ? const SizedBox(
                        width: 17,
                        height: 17,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor: AlwaysStoppedAnimation(Colors.white),
                        ),
                      )
                    : const Icon(Icons.ios_share_rounded, size: 19),
                label: const Text(
                  'Share',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The card itself.
class _RecapCard extends StatelessWidget {
  const _RecapCard({required this.stats});

  final RecapStats stats;

  @override
  Widget build(BuildContext context) {
    // ── IT IS A SUMMARY, NOT THE LAST SLIDE ─────────────────────────
    //
    // The first version of this card was the closing slide with a few
    // numbers added underneath: the character name enormous, the
    // statistics as a footnote. That is a quote, not a recap - it
    // tells somebody what we decided to call you and almost nothing
    // about the year that earned it.
    //
    // So the numbers lead and the name follows. Six of them, in two
    // columns: enough to read as a year's worth, few enough to take in
    // during the second and a half somebody spends swiping past it.
    //
    // Which six is decided by the YEAR - see RecapStats.highlights -
    // rather than fixed here, because a card that hard-codes miles and
    // posts shows blanks to somebody who does neither.
    final facts = stats.highlights.take(6).toList();

    // Two named things under the numbers. Not five: this is the part
    // that turns a column of figures into somebody's year, and it
    // stops working the moment it becomes a list.
    final names = stats.highlightNames.take(2).toList();

    return Container(
      width: _cardWidth,
      height: _cardHeight,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF3A2E14), _ink],
        ),
      ),
      padding: const EdgeInsets.fromLTRB(40, 48, 40, 38),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Text(
                  'DRIVELIFE RECAP',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 2.2,
                    color: Colors.white.withValues(alpha: 0.6),
                  ),
                ),
              ),
              DlHeading(
                '${stats.year}',
                fontSize: 46,
                height: 0.9,
                color: kRecapGold,
              ),
            ],
          ),

          const SizedBox(height: 26),

          // ── THE NUMBERS, IN TWO COLUMNS ──────────────────────────
          //
          // Laid out as explicit rows of two rather than a GridView:
          // this is captured off-screen with no scroll view around it,
          // and a grid that wants a bounded height is the one widget
          // guaranteed to throw in that situation.
          for (var i = 0; i < facts.length; i += 2) ...[
            if (i > 0) const SizedBox(height: 26),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _fact(facts[i])),
                const SizedBox(width: 18),
                Expanded(
                  child: i + 1 < facts.length
                      ? _fact(facts[i + 1])
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ],

          const Spacer(),

          if (names.isNotEmpty) ...[
            Container(height: 1, color: Colors.white24),
            const SizedBox(height: 18),
            for (final name in names) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 128,
                      child: Text(
                        name.label,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: kRecapGold,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        name.value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),
          ],

          // The name the year earned, as a footer rather than a
          // headline. It is the thing people screenshot, and it means
          // more arriving after the evidence than before it.
          if (stats.character.isNotEmpty)
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: DlHeading(
                stats.character,
                fontSize: 40,
                height: 1,
                color: Colors.white,
              ),
            ),

          const SizedBox(height: 14),

          Text(
            'mydrivelife.com',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
              color: Colors.white.withValues(alpha: 0.45),
            ),
          ),
        ],
      ),
    );
  }
}

/// One number and what it counts.
Widget _fact(({String value, String label}) fact) {
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: DlHeading(
          fact.value,
          fontSize: 54,
          height: 1,
          color: Colors.white,
        ),
      ),
      const SizedBox(height: 2),
      Text(
        fact.label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          color: kRecapGold,
        ),
      ),
    ],
  );
}
