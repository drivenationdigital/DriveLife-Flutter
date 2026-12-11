import 'dart:io';
import 'dart:ui' as ui;

import 'package:drivelife/screens/garage/mods/add_mods_screen.dart';
import 'package:drivelife/screens/garage/mods/upgrades_screen.dart';
import 'package:drivelife/screens/garage/mods/upgrade_detail_screen.dart';
import 'package:drivelife/widgets/garage/vehicle_upgrades_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';

/// Screenshots of the upgrades screens, for looking at.
///
///   flutter test test/upgrades_shots.dart
///
/// Writes into build/shots/, then fails - google_fonts reaches for a
/// face it has not got the moment a frame is built inside runAsync, and
/// nothing clears an error raised there. The pictures are written
/// first and are what this is for. NOT named _test.dart deliberately:
/// `flutter test` would pick it up and the suite would be permanently
/// red over a font fetch.
///
/// The assertions worth making live in upgrades_screen_test.dart,
/// upgrade_form_test.dart and vehicle_upgrades_tab_test.dart. This is
/// for the things no assertion catches - sixteen segments of a stock
/// bar turning into a grey smear, or a seventeen-row dropdown running
/// off the bottom of a small phone.
final _shot = GlobalKey();

void main() {
  setUpAll(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  Map<String, dynamic> mod(
    String type,
    String title, {
    String description = '',
    String? fitted,
    int? bhp,
    int factory = 0,
  }) {
    return {
      'id': title.hashCode,
      'mod_type': type,
      'title': title,
      'description': description,
      'product_link': '',
      'image': '',
      'bhp_gain': bhp,
      'fitted_at': fitted,
      'is_factory': factory,
      'created_at': '2025-02-01 10:00:00',
    };
  }

  final mods = <dynamic>[
    mod('Engine', 'X-Force Long Tube Headers', bhp: 12, fitted: '2025-02-10'),
    mod(
      'Tuning & ECU',
      'Stage 1 Remap',
      description: 'By Motorsport and Performance',
      bhp: 15,
      fitted: '2025-02-20',
    ),
    mod('Intake & cooling', 'Airtec front mount', fitted: '2025-01-05'),
    mod('Suspension', 'Steeda Dual Rated Springs', fitted: '2024-06-04'),
    mod('Exhaust', 'Steeda H-Pipe', fitted: '2024-03-01'),
    mod('Bodywork & aero', 'OEM Handling Pack', factory: 1),
    mod('Safety & track', 'Harness bar', fitted: '2024-09-01'),
  ];

  Future<void> shoot(
    WidgetTester tester,
    String name,
    Widget child, {
    Size size = const Size(390, 844),
    double textScale = 1.0,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      RepaintBoundary(
        key: _shot,
        child: MaterialApp(
          // copyWith rather than a bare MediaQueryData, which has a
          // height of zero - the upgrade page sizes its photograph
          // from the screen.
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(textScale)),
              child: child,
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();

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

  testWidgets('one upgrade, full screen', (tester) async {
    await shoot(
      tester,
      'upgrade-detail',
      UpgradeDetailScreen(
        garageId: '1',
        isOwner: false,
        vehicleName: 'Ford Mustang Mach 1',
        ownerHandle: 'drivelife',
        onOpenVehicle: () {},
        mod: Map<String, dynamic>.from(
          mod(
            'Engine',
            'X-Force Long Tube Headers',
            description:
                'Stainless long tube headers, fitted at the same time as '
                'the remap. Sharper on cold start and it pulls much harder '
                'from the mid-range up.',
            bhp: 12,
            fitted: '2025-02-10',
          ),
        ),
      ),
    );
  });

  testWidgets('one upgrade, as its owner on a small phone', (tester) async {
    await shoot(
      tester,
      'upgrade-detail-320',
      UpgradeDetailScreen(
        garageId: '1',
        isOwner: true,
        vehicleName: 'Ford Mustang Mach 1',
        ownerHandle: 'drivelife',
        mod: Map<String, dynamic>.from(
          mod(
            'Drivetrain & transmission',
            'Milltek Non-Resonated Cat-Back',
            description: 'Fitted at the same time as the remap.',
            fitted: '2025-02-10',
          ),
        ),
      ),
      size: const Size(320, 568),
    );
  });

  testWidgets('the vehicle page upgrades tab', (tester) async {
    await shoot(
      tester,
      'upgrades-tab',
      Scaffold(
        body: VehicleUpgradesTab(
          garageId: '1',
          mods: mods,
          isOwner: true,
          onModsChanged: () {},
        ),
      ),
    );
  });

  testWidgets('the tab on a small phone, big text', (tester) async {
    await shoot(
      tester,
      'upgrades-tab-320',
      Scaffold(
        body: VehicleUpgradesTab(
          garageId: '1',
          mods: mods,
          isOwner: true,
          onModsChanged: () {},
        ),
      ),
      size: const Size(320, 568),
      textScale: 1.4,
    );
  });

  testWidgets('the build sheet, with sixteen areas', (tester) async {
    await shoot(
      tester,
      'build-sheet-16',
      UpgradesScreen(
        garageId: '1',
        mods: mods,
        isOwner: true,
        vehicleName: 'Ford Mustang Mach 1',
        vehicleBhp: '480',
        onModsChanged: () async {},
      ),
    );
  });

  testWidgets('the build sheet on a small phone', (tester) async {
    await shoot(
      tester,
      'build-sheet-16-320',
      UpgradesScreen(
        garageId: '1',
        mods: mods,
        isOwner: true,
        vehicleName: 'Ford Mustang Mach 1',
        vehicleBhp: '480',
        onModsChanged: () async {},
      ),
      size: const Size(320, 568),
    );
  });

  testWidgets('the still stock tiles, on a tall viewport', (tester) async {
    await shoot(
      tester,
      'still-stock-16',
      UpgradesScreen(
        garageId: '1',
        // One upgrade, so the fifteen tiles below it are in frame.
        mods: <dynamic>[mods.first],
        isOwner: true,
        vehicleName: 'Ford Mustang Mach 1',
        vehicleBhp: '480',
        onModsChanged: () async {},
      ),
      size: const Size(390, 1500),
    );
  });

  testWidgets('the still stock tiles on a small phone', (tester) async {
    await shoot(
      tester,
      'still-stock-16-320',
      UpgradesScreen(
        garageId: '1',
        mods: <dynamic>[mods.first],
        isOwner: true,
        vehicleName: 'Ford Mustang Mach 1',
        vehicleBhp: '480',
        onModsChanged: () async {},
      ),
      size: const Size(320, 1500),
    );
  });

  testWidgets('the area dropdown, open', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      RepaintBoundary(
        key: _shot,
        child: const MaterialApp(home: AddModificationScreen(garageId: '1')),
      ),
    );

    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();

    await tester.runAsync(() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(_shot),
      );

      final image = await boundary.toImage(pixelRatio: 2.0);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);

      final dir = Directory('build/shots')..createSync(recursive: true);

      File(
        '${dir.path}/area-dropdown.png',
      ).writeAsBytesSync(bytes!.buffer.asUint8List());
    });
  });
}
