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

/// The public web home for a shared link.
///
/// The same host the rest of the app shares to - see post_card.dart
/// and event_detail_screen.dart, which write /post/ and /event/ links
/// against it. It is the SEO site, and it has a page for every one of
/// those paths.
const String kDriveLifeShareBase = 'https://app.mydrivelife.com';

/// Where to send somebody for this video.
///
/// ── EVERY VIDEO IS SHARED AS A DRIVELIFE LINK ───────────────────────
///
/// Including the YouTube ones, which this used to hand straight to
/// youtu.be. The reasoning then was that their link works everywhere
/// and unfurls a preview, which is true and is not the whole story:
/// every share also gave away the view, the referral and the search
/// ranking to a channel we do not own. A share is the one moment
/// somebody is recommending us to a friend, and we were spending it on
/// somebody else's page.
///
/// What makes this defensible is that the page on the other end is not
/// a bare wrapper around their embed. It carries the full description
/// and the chapter list as crawlable text, VideoObject structured data
/// and a way into the app - see app/video/[id] in the SEO site. A
/// redirect to YouTube with our domain in front of it would deserve
/// the old comment's scepticism; this does not.
///
/// ── WHY THE ID AND NOT A SLUG ───────────────────────────────────────
///
/// Because [videoIdFrom] has to read it back out, and a title that
/// gets edited would break every link already sent. The page sets its
/// own canonical and its own title, which is what the ranking is
/// actually built on.
Uri videoShareUri(LongVideo video, {String siteBase = kDriveLifeShareBase}) {
  // Trailing slashes doubled up as `//video/` and some link scanners
  // treat that as a different path.
  final base = siteBase.endsWith('/')
      ? siteBase.substring(0, siteBase.length - 1)
      : siteBase;

  // ref=share, matching every other link the app sends. It is how a
  // visit that came from somebody's WhatsApp is told apart from one
  // that came from search, which is the only way to know whether any
  // of this worked.
  return Uri.parse('$base/video/${video.postId}?ref=share');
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
