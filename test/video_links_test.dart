import 'package:drivelife/models/long_video.dart';
import 'package:drivelife/utils/video_links.dart';
import 'package:flutter_test/flutter_test.dart';

/// The link a video is shared as, and the id read back out of one.
void main() {
  const site = 'https://drivelife.test';

  group('what a video is shared as', () {
    test('a YouTube video is shared as a YouTube link', () {
      // Not wrapped in a DriveLife link. Theirs works everywhere,
      // unfurls a preview, and opens in the YouTube app; ours would
      // do none of that for a video we did not make.
      const video = LongVideo(
        postId: '900000001',
        title: 'Drag race',
        source: 'youtube',
        youtubeId: 'dQw4w9WgXcQ',
      );

      expect(
        videoShareUri(video, siteBase: site).toString(),
        'https://youtu.be/dQw4w9WgXcQ',
      );
    });

    test('a DriveLife upload is shared as a DriveLife link', () {
      const video = LongVideo(postId: '4321', title: 'Our film');

      expect(
        videoShareUri(video, siteBase: site).toString(),
        'https://drivelife.test/video/4321',
      );
    });

    test('a trailing slash on the site does not double up', () {
      // '//video/' is a different path to some link scanners, and an
      // ugly one to everybody else.
      const video = LongVideo(postId: '7', title: 'x');

      expect(
        videoShareUri(video, siteBase: 'https://drivelife.test/').toString(),
        'https://drivelife.test/video/7',
      );
    });

    test('a YouTube video with no id falls back to our own link', () {
      // The source says YouTube but nothing says which video. A link
      // to youtu.be/ with no id is a 404; ours at least resolves.
      const video = LongVideo(postId: '55', title: 'x', source: 'youtube');

      expect(
        videoShareUri(video, siteBase: site).toString(),
        'https://drivelife.test/video/55',
      );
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
