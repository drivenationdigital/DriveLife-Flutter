import 'package:drivelife/utils/video_chapters.dart';
import 'package:flutter_test/flutter_test.dart';

/// Chapters read out of a YouTube description, and the ones that are
/// not chapters at all.
void main() {
  group('what counts as a chapter list', () {
    test('the ordinary shape', () {
      final chapters = parseChapters(
        '0:00 Intro\n'
        '1:30 The car\n'
        '12:05 Drag race',
        3600,
      );

      expect(chapters, [
        const VideoChapter(startSeconds: 0, title: 'Intro'),
        const VideoChapter(startSeconds: 90, title: 'The car'),
        const VideoChapter(startSeconds: 725, title: 'Drag race'),
      ]);
    });

    test('hours', () {
      final chapters = parseChapters(
        '0:00 Start\n'
        '1:02:33 Two thirds in',
        7200,
      );

      expect(chapters.last.startSeconds, 3753);
    });

    test('the decorations people actually use', () {
      // Bullets, dashes, brackets and a separator between the time
      // and the title. Every one of these is from a real description.
      final chapters = parseChapters(
        '- 0:00 - Intro\n'
        '• 2:00 — The drive\n'
        '(4:00) | Verdict',
        600,
      );

      expect(chapters.map((c) => c.title).toList(), [
        'Intro',
        'The drive',
        'Verdict',
      ]);
    });

    test('a heading above the list does not break it', () {
      final chapters = parseChapters(
        'Timestamps:\n'
        '0:00 Intro\n'
        '3:00 Launch\n'
        '\n'
        'Follow us on socials!',
        600,
      );

      expect(chapters.length, 2);
      expect(chapters.last.title, 'Launch');
    });

    test('a list that does not start at zero is still a list', () {
      // People write a paragraph first and start the table at the
      // first real section.
      final chapters = parseChapters('2:00 One\n4:00 Two', 600);

      expect(chapters.length, 2);
    });
  });

  group('what is NOT a chapter list', () {
    test('a single timestamp is a reference, not a table of contents', () {
      expect(parseChapters('Skip to 4:20 for the launch', 600), isEmpty);
      expect(parseChapters('4:20 The launch', 600), isEmpty);
    });

    test('lap times, which is why the timestamp has to come first', () {
      // The case this parser is deliberately strict for. A car
      // channel's description is full of numbers shaped like times.
      const description = 'Lap one - 1:58\n'
          'Lap two - 1:55\n'
          'Best lap - 1:52';

      expect(parseChapters(description, 3600), isEmpty);
    });

    test('times that do not count upwards', () {
      // A results table, not a chapter list. Rejected whole rather
      // than half-trusted.
      expect(parseChapters('5:00 Fastest\n2:00 Slowest', 3600), isEmpty);
    });

    test('a repeated time', () {
      expect(parseChapters('0:00 Intro\n0:00 Also intro', 600), isEmpty);
    });

    test('a chapter past the end of the video', () {
      // Somebody pasted the wrong description, or these are numbers
      // about something else entirely.
      expect(parseChapters('0:00 Intro\n9:00 Outro', 300), isEmpty);
    });

    test('bare times with nothing after them', () {
      expect(parseChapters('0:00\n2:00\n4:00', 600), isEmpty);
    });

    test('an empty description', () {
      expect(parseChapters('', 600), isEmpty);
    });

    test('an unknown duration cannot rule anything out', () {
      // A still-processing video reports no length, so the "inside
      // the video" check has nothing to test against and is skipped
      // rather than failing everything.
      expect(parseChapters('0:00 Intro\n9:00 Outro', 0).length, 2);
    });
  });

  group('where we are', () {
    final chapters = parseChapters('0:00 One\n2:00 Two\n4:00 Three', 600);

    test('inside a chapter', () {
      expect(currentChapter(chapters, 0), 0);
      expect(currentChapter(chapters, 119), 0);
      expect(currentChapter(chapters, 120), 1);
      expect(currentChapter(chapters, 999), 2);
    });

    test('before the first one is no chapter at all', () {
      final late = parseChapters('2:00 One\n4:00 Two', 600);

      expect(currentChapter(late, 30), -1);
    });

    test('no chapters is no chapter', () {
      expect(currentChapter(const [], 30), -1);
    });
  });
}
