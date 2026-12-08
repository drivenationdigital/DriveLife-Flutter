import 'package:cached_network_image/cached_network_image.dart';
import 'package:drivelife/api/creators_api.dart';
import 'package:drivelife/api/videos_api.dart';
import 'package:drivelife/models/creator.dart';
import 'package:drivelife/models/long_video.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/screens/media/video_watch_screen.dart';
import 'package:drivelife/screens/watch/creator_screen.dart';
import 'package:drivelife/utils/image_decode.dart';
import 'package:drivelife/theme/dl_type.dart';
import 'package:flutter/material.dart';

/// Creators and their latest videos, on the home page.
///
/// ── WHY IT IS HERE AND NOT ONLY ON WATCH ────────────────────────────
///
/// The Watch tab is where somebody goes when they have decided to
/// watch something. Most people have not decided - they are reading
/// the home page. A row of faces they already follow, with what those
/// people put up this week underneath, is the thing that turns "I was
/// scrolling" into "I will watch that".
///
/// It sits under Upcoming events on purpose: what is on soon is the
/// more useful of the two at a glance, and this reads as the next
/// thing down rather than as competition for it.
///
/// ── WHY IT FETCHES ITS OWN DATA ─────────────────────────────────────
///
/// YourWeekPanel waits on a Future.wait before it draws anything, and
/// two more round trips in there would hold the garage and the events
/// behind videos. This owns its requests the way AppUpdateTile does,
/// and draws nothing at all until it has something - so the page above
/// it is never waiting on it.
///
/// ── AND WHY NOTHING, RATHER THAN A SKELETON ─────────────────────────
///
/// An installation with no creators is a real and likely state, and a
/// skeleton that resolves into an empty space is worse than a section
/// that was never there. The same reasoning as CreatorsAPI's own note
/// about not inventing sample creators.
class WatchStrip extends StatefulWidget {
  const WatchStrip({
    super.key,
    required this.theme,
    this.onSeeAll,
    this.refreshToken = 0,
    this.onReady,
    this.fetchCreators,
    this.fetchVideos,
  });

  /// Passed in rather than read from the context, which is how every
  /// other section of the home panel takes it.
  final ThemeProvider theme;

  /// Takes the reader to the Watch tab. The heading is not a link
  /// when this is null, rather than a link that does nothing.
  final VoidCallback? onSeeAll;

  /// Bumped by the panel around this one when it reloads, which is how
  /// a pull-to-refresh reaches in here.
  ///
  /// A number rather than a GlobalKey on the State: the panel then
  /// needs to know nothing about this widget beyond that it reloads
  /// when the number changes.
  final int refreshToken;

  /// Called with whether this strip has anything to show.
  ///
  /// The panel above puts the 28 points of space before this section,
  /// and it has to know not to when there is no section. Without it a
  /// member with no creators gets a gap where a heading would have
  /// been, which reads as something that failed to load.
  final ValueChanged<bool>? onReady;

  /// Where the two lists come from. Null everywhere but a test, which
  /// calls the real APIs.
  ///
  /// A seam rather than a dependency: the behaviour worth proving here
  /// is what this draws for a given pair of lists - including the
  /// empty pair, which has to draw nothing at all - and none of that
  /// should need a network.
  @visibleForTesting
  final Future<List<Creator>> Function()? fetchCreators;

  @visibleForTesting
  final Future<List<LongVideo>> Function()? fetchVideos;

  @override
  State<WatchStrip> createState() => _WatchStripState();
}

class _WatchStripState extends State<WatchStrip> {
  /// How many creators to ask for.
  ///
  /// Twelve is more than fits on any screen, which is the point - the
  /// row scrolls, and the first few are the ones this person follows
  /// because the server puts followed creators first.
  static const int _creatorLimit = 12;

  /// How many videos. Eight is a long sideways scroll already; past
  /// that the Watch tab is the better answer and the heading says so.
  static const int _videoLimit = 8;

  static const Color _gold = Color(0xFFAE9159);

  List<Creator> _creators = const [];
  List<LongVideo> _videos = const [];
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(WatchStrip oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.refreshToken != widget.refreshToken) _load();
  }

  Future<void> _load() async {
    // Together. They are two unrelated requests and in series this
    // section would appear in two stages, the faces then the videos.
    final results = await Future.wait([
      widget.fetchCreators?.call() ??
          CreatorsAPI.list(limit: _creatorLimit, home: true),
      widget.fetchVideos?.call() ??
          VideosAPI.list(
            limit: _videoLimit,
            home: true,
            podcast: false,
            // Shorts are portrait and letterbox into a 16:9 card as
            // mostly black. They live on the creator's own page, under
            // their own tab - the same call the Watch tab makes.
            shorts: false,
          ),
    ]);

    if (!mounted) return;

    setState(() {
      _creators = results[0] as List<Creator>;
      _videos = results[1] as List<LongVideo>;
      _loaded = true;
    });

    widget.onReady?.call(_creators.isNotEmpty || _videos.isNotEmpty);
  }

  @override
  Widget build(BuildContext context) {
    final dl = widget.theme;

    // Nothing yet, or nothing at all. Either way this section is not
    // on the page - see the note on the class.
    if (!_loaded || (_creators.isEmpty && _videos.isEmpty)) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: DlHeading(
                'Favourite creators',
                fontSize: 22,
                color: dl.textColor,
              ),
            ),
            if (widget.onSeeAll != null)
              GestureDetector(
                onTap: widget.onSeeAll,
                child: Text(
                  'Watch all',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: dl.primaryColor,
                  ),
                ),
              ),
          ],
        ),

        if (_creators.isNotEmpty) ...[const SizedBox(height: 14), _circles(dl)],

        if (_videos.isNotEmpty) ...[
          const SizedBox(height: 22),
          Text(
            'Latest videos',
            style: TextStyle(
              fontSize: 15.5,
              fontWeight: FontWeight.w800,
              color: dl.textColor,
            ),
          ),
          const SizedBox(height: 12),
          _videoRow(dl),
        ],
      ],
    );
  }

  /// The faces, as a sideways row.
  ///
  /// clipBehavior none so the gold ring on the last circle is not
  /// shaved by the scroll view's edge, which is the same reason the
  /// events row above does it.
  Widget _circles(ThemeProvider dl) {
    return SizedBox(
      // 68 for the circle, 7 for the gap, about 17 for one line of
      // 12.5pt text. Measured off the Watch tab's row, which had the
      // same number arrived at the same way.
      height: 94,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        padding: EdgeInsets.zero,
        itemCount: _creators.length,
        separatorBuilder: (_, _) => const SizedBox(width: 16),
        itemBuilder: (context, index) {
          final creator = _creators[index];

          return SizedBox(
            width: 72,
            child: GestureDetector(
              // The whole cell, not just the circle. The name
              // underneath is what people aim for at this size.
              behavior: HitTestBehavior.opaque,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => CreatorScreen(creator: creator),
                ),
              ),
              child: Column(
                children: [
                  Container(
                    width: 68,
                    height: 68,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.fromBorderSide(
                        BorderSide(color: _gold, width: 2),
                      ),
                    ),
                    padding: const EdgeInsets.all(2.5),
                    child: _Avatar(
                      name: creator.name,
                      avatarUrl: creator.avatarUrl,
                      // Keyed on the ROW id rather than the linked
                      // account: most creators have no account, so
                      // userId is 0 for them and every one of those
                      // circles would come out the same colour.
                      colour: _colourFor(creator.id),
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    creator.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: dl.textColor,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _videoRow(ThemeProvider dl) {
    return SizedBox(
      height: 172,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        padding: EdgeInsets.zero,
        itemCount: _videos.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, index) => _videoCard(dl, _videos[index]),
      ),
    );
  }

  Widget _videoCard(ThemeProvider dl, LongVideo video) {
    return GestureDetector(
      onTap: () => Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => VideoWatchScreen(video: video))),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: SizedBox(
          width: 272,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (video.thumbnailUrl.isEmpty)
                Container(color: Colors.grey.shade300)
              else
                CachedNetworkImage(
                  imageUrl: video.thumbnailUrl,
                  fit: BoxFit.cover,
                  // 272 logical points wide, so decoding at the full
                  // screen width would be most of a megabyte a card
                  // for pixels nothing can draw.
                  memCacheWidth: decodeWidthFor(context, logicalWidth: 272),
                  fadeInDuration: const Duration(milliseconds: 120),
                  placeholder: (_, _) => Container(color: Colors.grey.shade300),
                  errorWidget: (_, _, _) =>
                      Container(color: Colors.grey.shade300),
                ),

              // The gradient is what makes white text legible over a
              // photograph that could be any colour at all.
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.center,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Color(0xCC000000)],
                  ),
                ),
                child: SizedBox.expand(),
              ),

              if (video.isYoutube)
                const Positioned(left: 10, top: 10, child: _YouTubeMark()),

              Positioned(
                left: 12,
                right: 12,
                bottom: 12,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      video.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        height: 1.25,
                      ),
                    ),
                    if (video.authorName.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        video.authorName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// A colour for somebody with no picture.
  ///
  /// Picked from their id so it never changes between visits - a
  /// circle that is brown today and green tomorrow reads as a
  /// different person. Same palette and same arithmetic as the Watch
  /// tab, so one creator is one colour wherever they appear.
  static Color _colourFor(int id) {
    const palette = [
      Color(0xFF8D6E63),
      Color(0xFFAD4F5B),
      Color(0xFF556B55),
      Color(0xFF7E5A8C),
      Color(0xFF3F6A8A),
      Color(0xFFB07A3C),
    ];

    return palette[id.abs() % palette.length];
  }
}

/// A creator's picture, or their initials when there is none.
class _Avatar extends StatelessWidget {
  const _Avatar({
    required this.name,
    required this.avatarUrl,
    required this.colour,
  });

  final String name;
  final String avatarUrl;
  final Color colour;

  /// Up to two initials. A channel called "Mat Watson Cars" reads
  /// better as MW than as MWC, and far better than as M.
  String get _initials {
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .toList();

    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first.characters.first.toUpperCase();

    return (parts.first.characters.first + parts[1].characters.first)
        .toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      decoration: BoxDecoration(color: colour, shape: BoxShape.circle),
      alignment: Alignment.center,
      child: Text(
        _initials,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 18,
          fontWeight: FontWeight.w800,
        ),
      ),
    );

    if (avatarUrl.isEmpty) return fallback;

    return ClipOval(
      child: CachedNetworkImage(
        imageUrl: avatarUrl,
        fit: BoxFit.cover,
        // A 63pt circle. Decoding a channel banner at source size for
        // twelve of these is how a row of faces costs more memory than
        // the photographs above it.
        memCacheWidth: decodeWidthFor(context, logicalWidth: 68, min: 64),
        fadeInDuration: Duration.zero,
        placeholder: (_, _) => fallback,
        errorWidget: (_, _, _) => fallback,
      ),
    );
  }
}

/// The YouTube wordmark corner, so a video's source is readable
/// without opening it.
class _YouTubeMark extends StatelessWidget {
  const _YouTubeMark();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xCC000000),
        borderRadius: BorderRadius.circular(5),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.play_arrow_rounded, size: 14, color: Color(0xFFFF0000)),
          SizedBox(width: 3),
          Text(
            'YouTube',
            style: TextStyle(
              color: Colors.white,
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}
