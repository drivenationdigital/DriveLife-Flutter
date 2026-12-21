import 'package:drivelife/api/recap_api.dart';
import 'package:drivelife/screens/recap/recap_share_card.dart';
import 'package:drivelife/screens/recap/recap_slides.dart';
import 'package:drivelife/screens/recap/recap_stats.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// The DriveLife Recap - a year, told as a story you tap through.
///
/// ── WHERE THE NUMBERS COME FROM ────────────────────────────────────
///
/// GET /app/v2/recap, in one request - see endpoints/recap.php. The
/// whole year arrives together or not at all, which is what lets the
/// story play through without a slide waiting on anything.
///
/// Passing [stats] skips the fetch. That is how the demo runs, and how
/// a test drives a particular year.
///
/// ── WHY A STORY AND NOT A PAGE ─────────────────────────────────────
///
/// The numbers are not the point. Anybody could list them on one
/// scrolling screen and it would be read once, by the person it is
/// about, and never shown to anybody. What makes a Wrapped work is
/// that it arrives one fact at a time, at a pace you do not control,
/// and ends by telling you who you are - so the last slide is the one
/// that gets screenshotted and the whole thing travels.
///
/// So: full bleed, no app furniture, progress bars at the top, and it
/// advances whether or not you touch it.
///
/// ── THE GESTURES ───────────────────────────────────────────────────
///
///   tap right third     next
///   tap left third      back
///   hold anywhere       pause, and keep paused until released
///   swipe down          leave
///
/// These are the Instagram/Snapchat set, deliberately. It is the one
/// interaction vocabulary that needs no instructions, because everybody
/// has already learnt it somewhere else.
class RecapScreen extends StatefulWidget {
  /// A year to tell instead of fetching one.
  ///
  /// Null is the ordinary path: ask the server. Supplying it is for
  /// the demo and for tests, and nothing else about this screen
  /// changes either way - the player only ever reads a finished
  /// [RecapStats].
  final RecapStats? stats;

  const RecapScreen({super.key, this.stats});

  @override
  State<RecapScreen> createState() => _RecapScreenState();
}

class _RecapScreenState extends State<RecapScreen>
    with SingleTickerProviderStateMixin {
  List<RecapSlide> _slides = const [];

  /// Held because the share card is built from the whole year, not
  /// from whichever slide happens to be on screen.
  RecapStats? _stats;

  RecapFailure? _failure;

  int _index = 0;

  /// Drives both the progress bar and the content's arrival.
  ///
  /// One controller for the whole screen rather than one per slide: a
  /// slide is rebuilt from a value, so there is nothing to dispose when
  /// it leaves and nothing to rewind when it comes back.
  ///
  /// Built with a placeholder duration and given the real one when the
  /// first slide exists. It cannot take its length from _slides any
  /// more, because the slides now arrive from a request.
  late final AnimationController _clock = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 5),
  )..addStatusListener(_onFinished);

  @override
  void initState() {
    super.initState();

    _load();
  }

  Future<void> _load() async {
    final supplied = widget.stats;

    // Handed a year already - the demo, or a test. No request, and no
    // loading state to flash past on the way to data that is already
    // here.
    if (supplied != null) {
      _start(supplied);

      return;
    }

    final result = await RecapAPI.mine();

    if (!mounted) return;

    if (!result.ok) {
      setState(() => _failure = result.failure);

      return;
    }

    _start(result.stats!);
  }

  void _start(RecapStats stats) {
    if (!mounted) return;

    setState(() {
      _stats = stats;
      _slides = recapSlides(stats, onShare: stats.worthSharing ? _share : null);
      _failure = null;
      _index = 0;
    });

    _clock
      ..stop()
      ..duration = Duration(seconds: _slides.first.seconds)
      ..reset()
      ..forward();
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  void _onFinished(AnimationStatus status) {
    if (status == AnimationStatus.completed && _slides.isNotEmpty) _go(1);
  }

  /// Moves by [step] slides, or leaves at the end.
  void _go(int step) {
    final next = _index + step;

    if (next < 0) {
      // Already at the start. Restart the slide rather than doing
      // nothing, which is what tells somebody the tap registered.
      _clock
        ..reset()
        ..forward();

      return;
    }

    if (next >= _slides.length) {
      if (mounted) Navigator.of(context).maybePop();

      return;
    }

    setState(() => _index = next);

    _clock
      ..stop()
      ..duration = Duration(seconds: _slides[next].seconds)
      ..reset()
      ..forward();
  }

  void _hold() {
    if (_clock.isAnimating) _clock.stop();
  }

  void _release() {
    if (!_clock.isAnimating && _clock.value < 1) _clock.forward();
  }

  @override
  Widget build(BuildContext context) {
    if (_failure != null) return _problem(_failure!);

    if (_slides.isEmpty) return _waiting();

    final slide = _slides[_index];
    final width = MediaQuery.sizeOf(context).width;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      // ── LIGHT ICONS, AND NOT JUST ONCE ───────────────────────────
      //
      // This was a setSystemUIOverlayStyle call in initState. On the
      // device the clock and battery stayed BLACK on a near-black
      // slide, unreadable, because an imperative call is a one-off
      // that anything rebuilding afterwards overwrites - and an app
      // this size rebuilds plenty.
      //
      // AnnotatedRegion is declarative: the style belongs to this
      // subtree, is reapplied on every frame it is mounted, and is
      // handed back when the recap closes.
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
      ),
      child: Scaffold(
        backgroundColor: const Color(0xFF08080A),
        body: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (details) =>
              _go(details.globalPosition.dx < width * 0.33 ? -1 : 1),
          onLongPressStart: (_) => _hold(),
          onLongPressEnd: (_) => _release(),
          // Down, not up: up is how you scroll and would fight the
          // content on a slide that ever grows taller than the screen.
          onVerticalDragEnd: (details) {
            if ((details.primaryVelocity ?? 0) > 260) {
              Navigator.of(context).pop();
            }
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 450),
            curve: Curves.easeOut,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: slide.colours,
              ),
            ),
            child: SafeArea(
              child: Column(
                children: [
                  _progress(),
                  _header(),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(26, 0, 26, 40),
                      // ── TYPE THIS BIG HAS TO BE ALLOWED TO SHRINK ──
                      //
                      // A 118pt number and a 54pt heading overflow a
                      // 320pt-wide phone by about 50 points. The widget
                      // test caught it; a device would have shown a
                      // yellow-and-black bar across somebody's year.
                      //
                      // Scaled rather than re-sized per breakpoint: the
                      // whole effect is the proportions between the
                      // label, the number and the lines under it, and
                      // breakpoints pull those apart one slide at a
                      // time. This keeps the design and makes it fit.
                      child: LayoutBuilder(
                        builder: (context, box) => FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              minHeight: box.maxHeight,
                              maxWidth: box.maxWidth,
                              minWidth: box.maxWidth,
                            ),
                            child: AnimatedBuilder(
                              animation: _clock,
                              builder: (context, _) =>
                                  // Keyed on the slide, so going back
                                  // rebuilds rather than reusing the
                                  // element tree and keeping the
                                  // previous slide's layout.
                                  KeyedSubtree(
                                    key: ValueKey(_index),
                                    child: slide.build(context, _clock.value),
                                  ),
                            ),
                          ),
                        ),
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

  /// Opens the share card, with the story held still behind it.
  ///
  /// ── WHY THE CLOCK STOPS ────────────────────────────────────────
  ///
  /// The last slide runs for eight seconds and the story pops itself
  /// at the end of it. Without this, opening the share sheet and
  /// pausing to look at the card would close the screen out from
  /// under it.
  ///
  /// It does not start again afterwards. Somebody who has just shared
  /// their recap has finished with it, and a countdown resuming
  /// underneath the share sheet they are still looking at is the app
  /// hurrying them along.
  Future<void> _share() async {
    final stats = _stats;

    if (stats == null) return;

    _clock.stop();

    await RecapShareSheet.show(context, stats);
  }

  /// While the year is being counted.
  ///
  /// Deliberately plain and deliberately dark: it is the same black
  /// the first slide opens on, so arriving is a fade rather than a
  /// change of scene.
  Widget _waiting() {
    return const Scaffold(
      backgroundColor: Color(0xFF08080A),
      body: Center(
        child: SizedBox(
          width: 26,
          height: 26,
          child: CircularProgressIndicator(
            strokeWidth: 2.4,
            valueColor: AlwaysStoppedAnimation(kRecapGold),
          ),
        ),
      ),
    );
  }

  /// When there is no year to show.
  ///
  /// ── WHY THREE MESSAGES AND NOT ONE ─────────────────────────────
  ///
  /// Because only one of them is worth a Try again button, and
  /// offering one on the other two trains people to tap it when it
  /// cannot help. A recap that is not deployed will not become
  /// deployed by being asked twice.
  Widget _problem(RecapFailure failure) {
    final (String line, bool retry) = switch (failure) {
      RecapFailure.signedOut => ('Sign in to see your recap.', false),
      RecapFailure.unavailable => (
        'Your recap is not ready yet. Check back soon.',
        false,
      ),
      RecapFailure.offline => ('Could not load your recap.', true),
    };

    return Scaffold(
      backgroundColor: const Color(0xFF08080A),
      body: SafeArea(
        child: Stack(
          children: [
            Positioned(
              top: 4,
              right: 6,
              child: IconButton(
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.close_rounded, color: Colors.white),
                tooltip: 'Close',
              ),
            ),
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 40),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      line,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        height: 1.4,
                      ),
                    ),
                    if (retry) ...[
                      const SizedBox(height: 20),
                      TextButton(
                        onPressed: () {
                          setState(() => _failure = null);
                          _load();
                        },
                        style: TextButton.styleFrom(
                          foregroundColor: kRecapGold,
                        ),
                        child: const Text(
                          'Try again',
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// One bar per slide, the current one filling.
  ///
  /// The whole run is visible at once on purpose: knowing there are
  /// three left is what stops somebody leaving at the fourth.
  Widget _progress() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      child: Row(
        children: [
          for (var i = 0; i < _slides.length; i++) ...[
            if (i > 0) const SizedBox(width: 4),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: SizedBox(
                  height: 3,
                  child: AnimatedBuilder(
                    animation: _clock,
                    builder: (context, _) => LinearProgressIndicator(
                      value: i < _index
                          ? 1
                          : i > _index
                          ? 0
                          : _clock.value,
                      backgroundColor: Colors.white24,
                      valueColor: const AlwaysStoppedAnimation(Colors.white),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 4, 10, 0),
      child: Row(
        children: [
          Text(
            'DRIVELIFE RECAP',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.8,
              color: Colors.white.withValues(alpha: 0.7),
            ),
          ),
          const Spacer(),
          IconButton(
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.close_rounded, color: Colors.white),
            tooltip: 'Close',
          ),
        ],
      ),
    );
  }
}
