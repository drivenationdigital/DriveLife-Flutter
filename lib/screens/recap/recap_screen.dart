import 'package:drivelife/screens/recap/recap_slides.dart';
import 'package:drivelife/screens/recap/recap_stats.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// The DriveLife Recap - a year, told as a story you tap through.
///
/// ── WHAT THIS IS, AND WHAT IT IS NOT ───────────────────────────────
///
/// A demo. The numbers come from [RecapStats.demo] and no request is
/// made. Everything about the EXPERIENCE is real - the timing, the
/// stagger, the gestures - because that is the part nobody can judge
/// from a description, and the part that decides whether this is worth
/// building properly.
///
/// Swapping the demo data for a fetch is one line in [RecapScreen];
/// see the note on the constructor.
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
  /// The year to tell. Null uses the demo data.
  ///
  /// When this is wired up, this becomes a fetch in [initState] with a
  /// loading state in front of it - and nothing else here changes,
  /// because the player only ever reads a finished [RecapStats].
  final RecapStats? stats;

  const RecapScreen({super.key, this.stats});

  @override
  State<RecapScreen> createState() => _RecapScreenState();
}

class _RecapScreenState extends State<RecapScreen>
    with SingleTickerProviderStateMixin {
  late final RecapStats _stats = widget.stats ?? RecapStats.demo();
  late final List<RecapSlide> _slides = recapSlides(_stats);

  int _index = 0;

  /// Drives both the progress bar and the content's arrival.
  ///
  /// One controller for the whole screen rather than one per slide: a
  /// slide is rebuilt from a value, so there is nothing to dispose when
  /// it leaves and nothing to rewind when it comes back.
  late final AnimationController _clock = AnimationController(
    vsync: this,
    duration: Duration(seconds: _slides.first.seconds),
  )..addStatusListener(_onFinished);

  @override
  void initState() {
    super.initState();

    _clock.forward();
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  void _onFinished(AnimationStatus status) {
    if (status == AnimationStatus.completed) _go(1);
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
