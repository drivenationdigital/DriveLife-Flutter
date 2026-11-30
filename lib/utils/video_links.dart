/// The link a video is shared as, and the id read back out of one.
///
/// ── TWO HALVES OF ONE CONTRACT ──────────────────────────────────────
///
/// [videoShareUri] writes the link and [videoIdFrom] reads it. They
/// only work if they agree about the shape of it, so they live in the
/// same file and are tested against each other - a change to one that
/// forgets the other is the exact bug this arrangement is here to
/// prevent.
///
/// The same pairing already exists for galleries and vehicles, spread
/// across the deep-link helper and whichever screen happens to own the
/// share button. This is that pattern with the two ends in sight of
/// each other.
library;

import 'package:drivelife/models/long_video.dart';

/// Where to send somebody for this video.
///
/// ── A YOUTUBE VIDEO IS SHARED AS A YOUTUBE VIDEO ────────────────────
///
/// Not as a DriveLife link that happens to play one. The YouTube link
/// works for everybody: it opens in their app if they have it, in a
/// browser if they do not, and it carries a title and a thumbnail into
/// whatever they paste it in. A DriveLife link wrapping the same video
/// does none of that and gains nothing - we did not make the video and
/// the person receiving it has no reason to install an app to watch
/// it.
///
/// A DriveLife upload has nowhere else to be, so it gets our own link.
Uri videoShareUri(LongVideo video, {required String siteBase}) {
  if (video.isYoutube && video.youtubeId.isNotEmpty) {
    // youtu.be rather than the watch?v= form: shorter, and the one
    // YouTube itself produces from its own share button.
    return Uri.parse('https://youtu.be/${video.youtubeId}');
  }

  // Trailing slashes doubled up as `//video/` and some link scanners
  // treat that as a different path.
  final base = siteBase.endsWith('/')
      ? siteBase.substring(0, siteBase.length - 1)
      : siteBase;

  return Uri.parse('$base/video/${video.postId}');
}

/// The video id in a link, or null if it is not a video link.
///
/// Accepts both shapes the app uses elsewhere: `/video/123` and
/// `?dl-video=123`, matching galleries and vehicles so there is one
/// convention rather than three.
String? videoIdFrom(Uri uri) {
  final param = uri.queryParameters['dl-video'];

  if (param != null && param.trim().isNotEmpty) return param.trim();

  final segments = uri.pathSegments;

  if (segments.length != 2 || segments[0] != 'video') return null;

  // A path can carry trailing params when the link was built by hand
  // or mangled by a messaging app that appends its own tracking.
  final id = segments[1].split('&').first.trim();

  return id.isEmpty ? null : id;
}
