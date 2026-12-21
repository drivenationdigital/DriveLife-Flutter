import 'dart:io';
import 'dart:ui' as ui;

import 'package:drivelife/api/car_vote_api.dart';
import 'package:drivelife/screens/vote/car_vote_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

/// Screenshots of a photo season, for looking at.
///
/// Not assertions. Every layout claim worth making is in
/// car_vote_test.dart; this exists because a screen can pass every
/// assertion and still read wrong - a heading that says "PHOTO" over a
/// row of cars, a caption that runs into the owner's name, an empty
/// subtitle leaving a gap where a year used to be. The only way to see
/// that is to look.
///
///   flutter test test/photo_vote_shots.dart
///
/// Writes into build/shots/, then fails - google_fonts reaches for a
/// face it has not got the moment a frame is built inside runAsync,
/// and nothing clears an error raised there. The pictures are written
/// first and are what this is for. NOT named _test.dart deliberately:
/// `flutter test` would pick it up and the suite would be permanently
/// red over a font fetch.
/// The boundary each shot is taken from.
final _shot = GlobalKey();

void main() {
  // toImage() runs inside runAsync, where google_fonts will happily go
  // to the network for a face it has not got -- and in a test that is
  // a failed HTTP call, not a font. The shots are taken with the test
  // framework's own font either way; every glyph is a square em and
  // what is being looked at is the layout.
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  VoteSubject photo(int id, String name, {int? seed, String owner = 'Sam'}) {
    return VoteSubject(
      id: id,
      kind: 'post',
      postId: id * 10,
      mediaId: (id * 10) + 1,
      name: name,
      variant: '',
      year: '',
      photo: '',
      owner: owner,
      seed: seed,
    );
  }

  VoteSeason season({
    String status = 'running',
    bool entriesOpen = false,
    VoteEntry? mine,
    VoteSubject? winner,
  }) {
    return VoteSeason(
      id: 1,
      title: 'DriveLife Photo of the Year 2026',
      kind: 'post',
      status: status,
      size: 32,
      startsOn: '2026-12-10',
      entriesOpen: entriesOpen,
      entries: 61,
      accepted: 32,
      myEntry: mine,
      winner: winner,
    );
  }

  VoteMatchup matchup({
    int id = 1,
    int half = 1,
    VoteSubject? a,
    VoteSubject? b,
    String status = 'open',
    bool revealed = false,
    bool settled = false,
    int votesA = 0,
    int votesB = 0,
    int? winner,
  }) {
    return VoteMatchup(
      id: id,
      half: half,
      round: 2,
      slot: 1,
      voteDate: '2026-12-10',
      isFinal: false,
      status: status,
      entryA: a,
      entryB: b,
      entryAId: a?.id,
      entryBId: b?.id,
      opensAt: DateTime(2026, 12, 10, 8),
      closesAt: DateTime(2026, 12, 10, 20),
      revealed: revealed,
      isSettled: settled,
      votesA: votesA,
      votesB: votesB,
      winnerEntryId: winner,
    );
  }

  Future<void> shoot(
    WidgetTester tester,
    String name,
    Widget child, {
    Size size = const Size(390, 844),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      RepaintBoundary(
        key: _shot,
        child: MaterialApp(home: child),
      ),
    );
    await tester.pumpAndSettle();

    // Must be inside runAsync: toImage waits on the engine, and
    // outside it the test simply hangs.
    await tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(_shot),
      );

      final image = await boundary.toImage(pixelRatio: 2.0);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);

      final dir = Directory('build/shots')..createSync(recursive: true);

      File(
        '${dir.path}/$name.png',
      ).writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  }

  testWidgets('today, a photo season', (tester) async {
    await shoot(
      tester,
      'photo-today',
      CarVoteScreen(
        showRules: false,
        initialToday: VoteToday(
          season: season(),
          matchups: [
            matchup(
              id: 1,
              half: 1,
              a: photo(101, 'Golden hour at Goodwood', seed: 1, owner: 'Dana'),
              b: photo(102, 'Paddock at dawn', seed: 16, owner: 'Ines'),
            ),
            matchup(
              id: 2,
              half: 2,
              // A photograph with no caption: the server falls back to
              // the photographer's name, and this is what that looks
              // like beside one that has a long caption.
              a: photo(201, 'Mika Oyelaran', seed: 2, owner: 'Mika Oyelaran'),
              b: photo(
                202,
                'Wet tarmac on the Llanberis pass, just after six',
                seed: 15,
                owner: 'Tomas',
              ),
              status: 'closed',
              revealed: true,
              settled: true,
              votesA: 412,
              votesB: 289,
              winner: 201,
            ),
          ],
        ),
      ),
    );
  });

  testWidgets('entering a photo season', (tester) async {
    await shoot(
      tester,
      'photo-entries',
      CarVoteScreen(
        showRules: false,
        initialToday: VoteToday(
          season: season(status: 'entries', entriesOpen: true),
          matchups: const [],
        ),
      ),
    );
  });

  testWidgets('a photo season that has been won', (tester) async {
    await shoot(
      tester,
      'photo-winner',
      CarVoteScreen(
        showRules: false,
        initialToday: VoteToday(
          season: season(
            status: 'finished',
            winner: photo(101, 'Golden hour at Goodwood', owner: 'Dana Reed'),
          ),
          matchups: const [],
        ),
        initialStandings: [
          VoteStanding(
            label: 'Winner',
            subjects: [photo(101, 'Golden hour at Goodwood', owner: 'Dana')],
          ),
          VoteStanding(
            label: 'Runner-up',
            subjects: [photo(102, 'Paddock at dawn', owner: 'Ines')],
          ),
          VoteStanding(
            label: 'Last 4',
            subjects: [
              photo(103, 'Mika Oyelaran', seed: 3, owner: 'Mika Oyelaran'),
              photo(104, 'Wet tarmac on the pass', seed: 9, owner: 'Tomas'),
            ],
          ),
        ],
      ),
    );
  });

  testWidgets('the rules, in a photo season', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      RepaintBoundary(
        key: _shot,
        child: MaterialApp(
          home: CarVoteScreen(
            showRules: false,
            initialToday: VoteToday(
              season: season(),
              matchups: [
                matchup(
                  a: photo(101, 'Golden hour', seed: 1),
                  b: photo(102, 'Paddock', seed: 16),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.help_outline));
    await tester.pumpAndSettle();

    await tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(_shot),
      );

      final image = await boundary.toImage(pixelRatio: 2.0);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);

      final dir = Directory('build/shots')..createSync(recursive: true);

      File(
        '${dir.path}/photo-rules.png',
      ).writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  });
}
