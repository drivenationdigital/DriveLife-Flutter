import 'dart:io';
import 'dart:ui' as ui;

import 'package:drivelife/models/user_model.dart';
import 'package:drivelife/providers/theme_provider.dart';
import 'package:drivelife/providers/upload_post_provider.dart';
import 'package:drivelife/providers/user_provider.dart';
import 'package:drivelife/screens/garage/vehicle_detail_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:provider/provider.dart';

/// Screenshots of the vehicle page's action row, for looking at.
///
///   flutter test test/vehicle_page_shots.dart
///
/// Writes into build/shots/, then fails - google_fonts reaches for a
/// face it has not got the moment a frame is built inside runAsync, and
/// nothing clears an error raised there. The pictures are written
/// first and are what this is for. NOT named _test.dart deliberately:
/// `flutter test` would pick it up and the suite would be permanently
/// red over a font fetch.
///
/// The assertions live in vehicle_follow_row_test.dart. This is for
/// what no assertion catches - whether the heart and Follow balance
/// across the row, and whether "Following" still fits beside a
/// four-figure like count on a small phone.
final _shot = GlobalKey();

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  Map<String, dynamic> vehicle({int likes = 1284}) => {
    'id': 1,
    'make': 'Ford',
    'model': 'Mustang',
    'variant': 'Mach 1',
    'owner_id': 42,
    'owner': const {'username': 'driver', 'name': 'Driver'},
    'cover_photo': '',
    'gallery': const [],
    'likes': likes,
    'is_liked': false,
    'owned_since': '2019-03-01',
    'vehicle_bhp': 480,
    'vehicle_top_speed': 163,
  };

  /// A car somebody wants. primary_car '2' is what says so.
  Map<String, dynamic> dream() => {
    ...vehicle(likes: 84),
    'make': 'Bugatti',
    'model': 'Chiron',
    'variant': '',
    'vehicle_bhp': 1479,
    'vehicle_top_speed': 261,
    'vehicle_062': 2.4,
    'primary_car': '2',
    'owned_since': '',
  };

  User person(int id, {List<String> following = const []}) =>
      User.fromJson({'id': id, 'username': 'me', 'following': following});

  Future<void> shoot(
    WidgetTester tester,
    String name, {
    required User me,
    Map<String, dynamic>? car,
    Size size = const Size(390, 844),
    double textScale = 1.0,
    double scroll = 0,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final users = UserProvider()..updateUser(me);

    VehicleCache.clearAll();
    VehicleCache.put('1', car ?? vehicle());

    await tester.pumpWidget(
      RepaintBoundary(
        key: _shot,
        child: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: MultiProvider(
            providers: [
              ChangeNotifierProvider<ThemeProvider>(
                create: (_) => ThemeProvider(),
              ),
              ChangeNotifierProvider<UserProvider>.value(value: users),
              ChangeNotifierProvider<UploadPostProvider>(
                create: (_) => UploadPostProvider(),
              ),
            ],
            child: const MaterialApp(home: VehicleDetailScreen(garageId: '1')),
          ),
        ),
      ),
    );

    await tester.pump();
    await tester.pump();

    if (scroll > 0) {
      await tester.drag(find.byType(NestedScrollView), Offset(0, -scroll));
      await tester.pump();
    }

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

  testWidgets('a visitor who does not follow the owner', (tester) async {
    await shoot(tester, 'vehicle-visitor', me: person(7));
  });

  testWidgets('a visitor who already follows the owner', (tester) async {
    await shoot(tester, 'vehicle-following', me: person(7, following: ['42']));
  });

  testWidgets('the owner', (tester) async {
    await shoot(tester, 'vehicle-owner', me: person(42));
  });

  testWidgets('a visitor on a small phone, big text', (tester) async {
    await shoot(
      tester,
      'vehicle-visitor-320',
      me: person(7),
      size: const Size(320, 568),
      textScale: 1.3,
      // The hero fills a small screen on its own, so the row is below
      // the fold until this scrolls it up.
      scroll: 320,
    );
  });

  testWidgets('a visitor on a small phone, normal text', (tester) async {
    await shoot(
      tester,
      'vehicle-visitor-320-plain',
      me: person(7),
      size: const Size(320, 568),
      scroll: 320,
    );
  });

  testWidgets('the owner of a dream car', (tester) async {
    await shoot(tester, 'vehicle-dream-owner', me: person(42), car: dream());
  });

  testWidgets('a visitor on a dream car', (tester) async {
    await shoot(tester, 'vehicle-dream-visitor', me: person(7), car: dream());
  });

  testWidgets('a dream car on a small phone, big text', (tester) async {
    await shoot(
      tester,
      'vehicle-dream-320',
      me: person(42),
      car: dream(),
      size: const Size(320, 568),
      textScale: 1.3,
    );
  });

  testWidgets('a visitor on a car with 48k likes', (tester) async {
    await shoot(
      tester,
      'vehicle-visitor-48k',
      me: person(7),
      car: vehicle(likes: 48200),
    );
  });
}
