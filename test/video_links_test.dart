import 'package:drivelife/models/long_video.dart';
import 'package:drivelife/utils/video_links.dart';
import 'package:flutter_test/flutter_test.dart';

/// The link a video is shared as, and the id read back out of one.
void main() {
  const site = 'https://drivelife.test';

  group('what a video is shared as', () {
    test('a YouTube video is shared as a DriveLife link', () {
      // It used to be handed straight to youtu.be. That gave away the
      // view, the referral and the ranking on every share - which is
      // the one moment somebody is recommending us to a friend.
      const video = LongVideo(
        postId: '900000001',
        title: 'Drag race',
        source: 'youtube',
        youtubeId: 'dQw4w9WgXcQ',
      );

      expect(
        videoShareUri(video, siteBase: site).toString(),
        'https://drivelife.test/video/900000001?ref=share',
      );
    });

    test('a DriveLife upload is shared the same way', () {
      // One shape for both. The page on the other end works out which
      // it is; the link does not have to.
      const video = LongVideo(postId: '4321', title: 'Our film');

      expect(
        videoShareUri(video, siteBase: site).toString(),
        'https://drivelife.test/video/4321?ref=share',
      );
    });

    test('a trailing slash on the site does not double up', () {
      // '//video/' is a different path to some link scanners, and an
      // ugly one to everybody else.
      const video = LongVideo(postId: '7', title: 'x');

      expect(
        videoShareUri(video, siteBase: 'https://drivelife.test/').toString(),
        'https://drivelife.test/video/7?ref=share',
      );
    });

    test('the default host is the public site, not the API', () {
      // It used to be given ApiConfig.baseUrl, which is the WordPress
      // host - so the link pointed at a domain with no page on it.
      const video = LongVideo(postId: '42', title: 'x');

      expect(
        videoShareUri(video).toString(),
        'https://app.mydrivelife.com/video/42?ref=share',
      );
    });

    test('ref=share does not stop the id being read back', () {
      // The round trip is the whole contract between these two, and
      // adding a query parameter is exactly the kind of change that
      // quietly breaks it.
      const video = LongVideo(postId: '900000001', title: 'x');

      expect(videoIdFrom(videoShareUri(video)), '900000001');
    });
  });

  group('reading a video link back', () {
    test('the path form', () {
      expect(videoIdFrom(Uri.parse('https://drivelife.test/video/4321')), '4321');
    });

    test('the query form', () {
      expect(
        videoIdFrom(Uri.parse('https://drivelife.test/?dl-video=4321')),
        '4321',
      );
    });

    test('a link built by hand, with params stuck on the end', () {
      expect(
        videoIdFrom(Uri.parse('https://drivelife.test/video/4321&utm=x')),
        '4321',
      );
    });

    test('somebody else\'s link is not a video link', () {
      expect(
        videoIdFrom(Uri.parse('https://drivelife.test/gallery/4321')),
        isNull,
      );
      expect(videoIdFrom(Uri.parse('https://drivelife.test/')), isNull);
      expect(
        videoIdFrom(Uri.parse('https://drivelife.test/video')),
        isNull,
        reason: 'no id is not a video link',
      );
      expect(
        videoIdFrom(Uri.parse('https://drivelife.test/video/')),
        isNull,
        reason: 'an empty id is not an id',
      );
    });
  });

  test('a shared DriveLife link reads back as the video it was made '
      'from', () {
    // The whole reason both functions are in one file. A change to
    // either shape that forgets the other fails here rather than in
    // somebody\'s messages.
    const video = LongVideo(postId: '98765', title: 'Round trip');

    final link = videoShareUri(video, siteBase: site);

    expect(videoIdFrom(link), video.postId);
  });
}
