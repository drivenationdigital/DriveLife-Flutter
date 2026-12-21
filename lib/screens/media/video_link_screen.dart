import 'package:drivelife/api/videos_api.dart';
import 'package:drivelife/models/long_video.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/screens/media/video_watch_screen.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// A video opened from a shared link.
///
/// ── WHY A SCREEN AND NOT A FETCH IN THE LINK HANDLER ────────────────
///
/// Everywhere else in the app a video is opened from a list, which
/// already holds the whole record - so [VideoWatchScreen] takes a
/// [LongVideo] and starts playing immediately. A link holds an id and
/// nothing else.
///
/// The fetch could happen in the deep-link handler instead, but that
/// runs before anything is on screen: somebody tapping a link would
/// get a motionless app for as long as the request took, with no way
/// to tell whether it was working. Here the wait is visible and
/// cancellable - they can back out of it.
class VideoLinkScreen extends StatefulWidget {
  const VideoLinkScreen({super.key, required this.postId});

  final String postId;

  @override
  State<VideoLinkScreen> createState() => _VideoLinkScreenState();
}

class _VideoLinkScreenState extends State<VideoLinkScreen> {
  LongVideo? _video;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    // limit: 1 as well as a single id. The id does the filtering; the
    // limit is there so a server that does not understand `ids` -
    // anything older than this feature - returns one video rather
    // than ten, and the mismatch is caught below instead of silently
    // opening somebody else's.
    final videos = await VideosAPI.list(limit: 1, ids: [widget.postId]);

    if (!mounted) return;

    setState(() {
      _video = videos.where((v) => v.postId == widget.postId).firstOrNull;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Provider.of<ThemeProvider>(context);

    // Straight through once it is known. pushReplacement rather than
    // push, so Back goes where they came from rather than to a
    // spinner that would immediately send them forward again.
    final video = _video;

    if (video != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;

        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => VideoWatchScreen(video: video)),
        );
      });
    }

    return Scaffold(
      backgroundColor: theme.backgroundColor,
      appBar: AppBar(
        backgroundColor: theme.backgroundColor,
        surfaceTintColor: theme.backgroundColor,
        foregroundColor: theme.textColor,
        elevation: 0,
        leading: IconButton(
          onPressed: () => Navigator.of(context).maybePop(),
          // Matches the watch screen this is about to become -
          // see the note on its _header.
          icon: Icon(Icons.adaptive.arrow_back_rounded),
          iconSize: 24,
          tooltip: 'Back',
        ),
      ),
      body: Center(
        child: _loading || video != null
            ? const CircularProgressIndicator()
            : Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.videocam_off_rounded,
                      size: 40,
                      color: theme.subtextColor,
                    ),
                    const SizedBox(height: 14),
                    Text(
                      // Deliberately not "something went wrong". A
                      // shared link outlives the thing it points at,
                      // and the usual reason this screen is empty is
                      // that the video was taken down - which is not
                      // an error and not worth offering a retry for.
                      'This video is no longer available.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: theme.subtextColor,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}
