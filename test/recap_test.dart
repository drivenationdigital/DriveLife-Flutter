import 'package:drivelife/screens/recap/recap_screen.dart';
import 'package:drivelife/screens/recap/recap_slides.dart';
import 'package:drivelife/screens/recap/recap_stats.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the recap says about a thin year.
///
/// The demo year is a good one, and a good year is the easy case. These
/// are about the other kind: somebody who joined in November, posted
/// twice and has never opened the daily game. The recap has to read as
/// a gift for them too, and the only way it can is by leaving things
/// out rather than reporting zeros.
void main() {
  RecapStats thin({
    int vehicles = 0,
    int roads = 0,
    int posts = 0,
    int events = 0,
    int guesses = 0,
    int videos = 0,
    int points = 0,
    int correct = 0,
    int minutes = 0,
  }) => RecapStats(
    year: 2026,
    firstName: 'Sam',
    vehiclesOwned: vehicles,
    vehiclesAdded: 0,
    topVehicle: '',
    topVehicleLikes: 0,
    roadsDriven: roads,
    milesLogged: 0,
    favouriteRoad: '',
    postsShared: posts,
    likesReceived: 0,
    photosTagged: 0,
    eventsAttended: events,
    favouriteEvent: '',
    guessesPlayed: guesses,
    guessesCorrect: correct,
    bestStreak: 0,
    videosWatched: videos,
    watchMinutes: minutes,
    topCreator: '',
    pointsEarned: points,
    rank: null,
    country: 'UK',
    topPercent: 0,
    character: 'The New Arrival',
    characterLine: 'You only just got here. Plenty of road left.',
  );

  group('which slides a year earns', () {
    test('an empty year still opens and still closes', () {
      // Two slides, not none. The opening and the character line are
      // about the person rather than their numbers, so they survive a
      // year with nothing in it - and a recap that refuses to open is
      // a notification that leads nowhere.
      expect(recapSlides(thin()).length, 2);
    });

    test('a section with nothing in it is left out, not shown as zero', () {
      final slides = recapSlides(thin(posts: 12));

      // Opening, posts, character. Not nine slides, seven of which say
      // "0" at somebody who joined last month.
      expect(slides.length, 3);
    });

    test('a full year gets the lot', () {
      expect(recapSlides(RecapStats.demo()).length, 9);
    });

    test('each slide has a colour pair and a duration worth reading', () {
      for (final slide in recapSlides(RecapStats.demo())) {
        expect(slide.colours.length, 2);
        expect(slide.seconds, greaterThanOrEqualTo(4));
      }
    });
  });

  group('the numbers as a person would say them', () {
    test('accuracy is a whole percent', () {
      final stats = thin(guesses: 211, correct: 97);

      expect(stats.guessAccuracy, 46);
    });

    test('no guesses is not a division by zero', () {
      // 0/0 is NaN, and NaN formatted into a sentence reads as "NaN%".
      expect(thin().guessAccuracy, 0);
    });

    test('a long watch year is whole hours', () {
      expect(thin(minutes: 1960).watchHours, '33');
    });

    test('a short one keeps a decimal, so it is not rounded to nothing', () {
      // 90 minutes is "1.5 hours". As a whole number it is "2", which
      // overstates it, or "1", which undersells a slide whose entire
      // job is to make the year sound like it happened.
      expect(thin(minutes: 90).watchHours, '1.5');
    });
  });

  group('it actually draws', () {
    // The real risk on a story screen is type: a 118pt number and a
    // 54pt heading on the narrowest phone still in the wild. An
    // overflow here is a yellow-and-black bar across somebody's year.
    testWidgets('every slide fits a small phone', (tester) async {
      tester.view.physicalSize = const Size(640, 1136);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(const MaterialApp(home: RecapScreen()));
      await tester.pump();

      final slides = recapSlides(RecapStats.demo()).length;

      for (var i = 0; i < slides; i++) {
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull, reason: 'slide $i threw');

        // Tap the right side to advance, as a reader would.
        await tester.tapAt(const Offset(280, 400));
        await tester.pump();
      }
    });
  });
}
