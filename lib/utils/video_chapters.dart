/// One marked point in a video.
class VideoChapter {
  const VideoChapter({required this.startSeconds, required this.title});

  final int startSeconds;
  final String title;

  @override
  String toString() => '$startSeconds:$title';

  @override
  bool operator ==(Object other) =>
      other is VideoChapter &&
      other.startSeconds == startSeconds &&
      other.title == title;

  @override
  int get hashCode => Object.hash(startSeconds, title);
}

/// Timestamps at the START of a line, and whatever follows them.
///
/// Leading bullets and dashes are allowed because half of YouTube
/// writes "- 0:00 Intro", and the timestamp may be bracketed because
/// the other half writes "(0:00) Intro".
///
/// Both dashes, en and em. This is somebody else's prose rather than
/// ours, and a description typed on a Mac is full of em dashes - a
/// class that only knows the hyphen leaves them stuck to the front of
/// every title.
final RegExp _line = RegExp(
  r'^[\s\-–—•*]*[\(\[]?(\d{1,2}):([0-5]\d)(?::([0-5]\d))?[\)\]]?'
  r'[\s\-–—:|]*(.*)$',
);

/// The chapters a description describes, or nothing.
///
/// ── WHY THE TIMESTAMP HAS TO COME FIRST ─────────────────────────────
///
/// This reads only lines that BEGIN with a time, which is the rule
/// YouTube itself applies when it builds chapters from a description.
/// Plenty of people write "Intro - 0:00" instead and those are missed.
///
/// That is the intended trade. A car channel's description is full of
/// numbers that look like times - lap times, quarter miles, 0-60
/// figures, "1:23 around the Nordschleife" - and a parser loose enough
/// to catch trailing timestamps catches those too. A missing chapter
/// list is a feature nobody notices; a chapter list made of lap times
/// sends somebody to 1:23 of a video for no reason, and there is no
/// way for them to tell it is wrong except by being thrown around the
/// video.
///
/// ── THE OTHER GUARDS, AND WHAT EACH ONE IS FOR ──────────────────────
///
/// * At least two. One timestamp in a description is a reference to a
///   moment, not a table of contents.
/// * Strictly ascending. A real chapter list counts up. A list of
///   figures that happens to start each line does not, and the first
///   time it steps backwards the whole thing is rejected rather than
///   half-trusted.
/// * Inside the video. A 4:32 chapter in a three-minute video is a
///   number about something else.
/// * A title. A bare time with nothing after it marks nothing.
List<VideoChapter> parseChapters(String description, int durationSeconds) {
  if (description.isEmpty) return const [];

  final found = <VideoChapter>[];

  for (final raw in description.split('\n')) {
    final match = _line.firstMatch(raw.trim());

    if (match == null) continue;

    // Two groups of digits is m:ss; three is h:mm:ss. The hour slot is
    // the LAST group when it is there, so the parse has to know which
    // shape it got rather than reading positionally.
    final a = int.parse(match.group(1)!);
    final b = int.parse(match.group(2)!);
    final c = match.group(3);

    final seconds = c == null
        ? a * 60 + b
        : a * 3600 + b * 60 + int.parse(c);

    final title = match.group(4)!.trim();

    if (title.isEmpty) continue;

    found.add(VideoChapter(startSeconds: seconds, title: title));
  }

  if (found.length < 2) return const [];

  for (var i = 1; i < found.length; i++) {
    if (found[i].startSeconds <= found[i - 1].startSeconds) return const [];
  }

  // Only when the length is known. An unknown duration is zero here,
  // and rejecting every chapter list on a video still processing
  // would be answering a question nobody asked.
  if (durationSeconds > 0 && found.last.startSeconds >= durationSeconds) {
    return const [];
  }

  return List.unmodifiable(found);
}

/// Which chapter [seconds] is inside, or -1 before the first one.
///
/// A list that does not start at 0:00 is perfectly normal - people
/// write an intro paragraph and start the table at the first real
/// section - so the opening stretch belongs to no chapter rather than
/// to the first one.
int currentChapter(List<VideoChapter> chapters, int seconds) {
  var index = -1;

  for (var i = 0; i < chapters.length; i++) {
    if (chapters[i].startSeconds <= seconds) {
      index = i;
    } else {
      break;
    }
  }

  return index;
}
