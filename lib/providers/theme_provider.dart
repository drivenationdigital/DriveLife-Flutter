import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Light, dark, or whatever the phone is set to.
///
/// ── THREE CHOICES, NOT TWO ──────────────────────────────────────────
///
/// A plain on/off switch makes somebody who has set their phone to go
/// dark at sunset do it again here, and then live with this app being
/// the only one that does not follow. [system] is the default for
/// exactly that reason.
enum AppThemeMode { system, light, dark }

class ThemeProvider extends ChangeNotifier {
  static const _storage = FlutterSecureStorage();
  static const _themeKey = 'theme_mode';
  static const PRIMARY_COLOR_CODE = 0xFFAE9159;

  AppThemeMode _mode = AppThemeMode.system;

  /// What the platform is currently asking for.
  ///
  /// Read from the window rather than from a BuildContext, because
  /// this is consulted by colour getters that are called from places
  /// with no context to hand.
  Brightness _platform =
      SchedulerBinding.instance.platformDispatcher.platformBrightness;

  ThemeProvider() {
    _loadTheme();

    // The phone can switch under us - at sunset, or because somebody
    // changed it in Control Centre while the app was open. Without
    // this, "system" would only be read at launch.
    SchedulerBinding.instance.platformDispatcher.onPlatformBrightnessChanged =
        () {
          final now = SchedulerBinding
              .instance
              .platformDispatcher
              .platformBrightness;

          if (now == _platform) return;

          _platform = now;

          if (_mode == AppThemeMode.system) notifyListeners();
        };
  }

  AppThemeMode get mode => _mode;

  /// The one question every colour below asks.
  bool get isDarkMode => switch (_mode) {
    AppThemeMode.dark => true,
    AppThemeMode.light => false,
    AppThemeMode.system => _platform == Brightness.dark,
  };

  /// What to show in settings.
  String get modeLabel => switch (_mode) {
    AppThemeMode.system => 'Match device',
    AppThemeMode.light => 'Light',
    AppThemeMode.dark => 'Dark',
  };

  Future<void> _loadTheme() async {
    final saved = await _storage.read(key: _themeKey);

    _mode = switch (saved) {
      'dark' => AppThemeMode.dark,
      'light' => AppThemeMode.light,
      // Anything else, including null and the old values, falls to
      // system. An unreadable preference is not a reason to override
      // what the phone asked for.
      _ => AppThemeMode.system,
    };

    notifyListeners();
  }

  Future<void> setMode(AppThemeMode mode) async {
    if (_mode == mode) return;

    _mode = mode;

    notifyListeners();

    await _storage.write(key: _themeKey, value: mode.name);
  }

  /// Kept for the call sites that just want the other one.
  Future<void> toggleTheme() =>
      setMode(isDarkMode ? AppThemeMode.light : AppThemeMode.dark);

  /// The brand gold.
  static const Color _gold = Color(PRIMARY_COLOR_CODE);

  /// Where the purple comes from.
  ///
  /// ThemeData.light() and .dark() ship Material 3's default scheme,
  /// whose primary is #6750A4 — a purple nobody chose. Every widget
  /// that is not individually coloured takes it: FilledButton,
  /// TextButton, Checkbox, Switch, a TextField's cursor, focus ring and
  /// selection handles, Chip, the lot.
  ///
  /// Most of this app's screens set their own colours, which is why it
  /// has not been obvious — but the chat screens lean on stock widgets,
  /// so that is where the purple showed up. Setting the scheme fixes it
  /// everywhere at once rather than one FilledButton at a time.
  ///
  /// fromSeed for the supporting roles — containers, outlines, the
  /// right text colour to sit on each — then primary pinned to the
  /// exact brand gold, because a seeded palette shifts it for contrast
  /// and the brand colour is not negotiable.
  ColorScheme _scheme(Brightness brightness) {
    final seeded = ColorScheme.fromSeed(
      seedColor: _gold,
      brightness: brightness,
    );

    return seeded.copyWith(
      primary: _gold,
      // White on gold. The seeded answer is a very dark brown, and at
      // this lightness the difference is invisible while the name is
      // misleading.
      onPrimary: Colors.white,
      // Errors stay red. A seeded error colour drifts toward the seed,
      // and a destructive action that is slightly gold is a
      // destructive action nobody reads as one.
      error: const Color(0xFFD93025),
    );
  }

  ThemeData get themeData {
    if (isDarkMode) {
      return ThemeData.dark().copyWith(
        colorScheme: _scheme(Brightness.dark),
        scaffoldBackgroundColor: backgroundColor,
        canvasColor: backgroundColor,
        dividerColor: dividerColor,
        appBarTheme: AppBarTheme(
          backgroundColor: backgroundColor,
          foregroundColor: textColor,
          surfaceTintColor: backgroundColor,
          elevation: 0,
        ),
        // Sheets, dialogs and menus all read these rather than the
        // scaffold, so without them a dark app opens white panels.
        bottomSheetTheme: BottomSheetThemeData(
          backgroundColor: backgroundColor,
          surfaceTintColor: backgroundColor,
        ),
        dialogTheme: DialogThemeData(
          backgroundColor: cardColor,
          surfaceTintColor: cardColor,
        ),
        popupMenuTheme: PopupMenuThemeData(
          color: cardColor,
          surfaceTintColor: cardColor,
        ),
        cardTheme: CardThemeData(
          color: cardColor,
          surfaceTintColor: cardColor,
        ),
        bottomNavigationBarTheme: BottomNavigationBarThemeData(
          backgroundColor: surfaceColor,
          selectedItemColor: const Color(PRIMARY_COLOR_CODE),
          unselectedItemColor: Colors.grey,
        ),
        // Spinners default to the Material primary, which is the stock blue —
        // set once here so every loading state in the app is brand gold
        // instead of each screen colouring its own.
        progressIndicatorTheme: const ProgressIndicatorThemeData(
          color: Color(PRIMARY_COLOR_CODE),
          circularTrackColor: Colors.transparent,
        ),
      );
    }

    return ThemeData.light().copyWith(
      colorScheme: _scheme(Brightness.light),
      scaffoldBackgroundColor: backgroundColor,
      canvasColor: backgroundColor,
      dividerColor: dividerColor,
      appBarTheme: AppBarTheme(
        backgroundColor: backgroundColor,
        foregroundColor: textColor,
        surfaceTintColor: backgroundColor,
        elevation: 0,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: backgroundColor,
        surfaceTintColor: backgroundColor,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: backgroundColor,
        surfaceTintColor: backgroundColor,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: backgroundColor,
        surfaceTintColor: backgroundColor,
      ),
      cardTheme: CardThemeData(
        color: cardColor,
        surfaceTintColor: cardColor,
      ),
      bottomNavigationBarTheme: BottomNavigationBarThemeData(
        backgroundColor: backgroundColor,
        selectedItemColor: Colors.black,
        unselectedItemColor: Colors.grey,
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: Color(PRIMARY_COLOR_CODE),
        circularTrackColor: Colors.transparent,
      ),
    );
  }

  // ── The palette every custom widget reads ──────────────────────────
  //
  // Named for what they are FOR, not for what colour they are. A
  // screen asking for `cardColor` keeps working when the dark value
  // changes; one asking for `Colors.grey.shade50` does not, which is
  // the whole reason there are 1,200 of those to replace.

  /// The page itself.
  Color get backgroundColor =>
      isDarkMode ? const Color(0xFF121212) : Colors.white;

  /// A panel sitting on the page: a card, a tile, a sheet.
  Color get cardColor =>
      isDarkMode ? const Color(0xFF1E1E1E) : Colors.grey.shade50;

  /// A bar or a surface that should read as slightly raised.
  Color get surfaceColor =>
      isDarkMode ? const Color(0xFF1E1E1E) : Colors.white;

  /// The fill behind a text field or a search box.
  Color get inputFillColor =>
      isDarkMode ? const Color(0xFF242424) : const Color(0xFFF4F4F4);

  /// A loading placeholder.
  Color get skeletonColor =>
      isDarkMode ? const Color(0xFF2A2A2A) : const Color(0xFFEDEDED);

  Color get textColor => isDarkMode ? Colors.white : Colors.black;

  /// Text sitting on an INVERTED surface - white text on a dark chip
  /// in light mode, black on a light chip in dark mode.
  Color get textColorSecondary => isDarkMode ? Colors.black : Colors.white;

  Color get subtextColor => isDarkMode ? Colors.grey : Colors.grey.shade600;

  Color get dividerColor =>
      isDarkMode ? Colors.grey.shade800 : Colors.grey.shade200;

  /// Icons that are not doing anything special.
  Color get iconColor =>
      isDarkMode ? Colors.grey.shade300 : Colors.grey.shade700;

  Color get primaryColor => const Color(PRIMARY_COLOR_CODE);

  /// The near-black the brand uses for solid surfaces.
  ///
  /// Deliberately the SAME in both modes. It is a brand surface, like
  /// the gold, not a background - inverting it would make the dark
  /// chips in light mode turn white.
  Color get secondaryColor => const Color(0xFF1A1A1A);

  Color get secondaryCardColor => const Color(0xFF1A1A1A);

  /// Text and icons sitting ON [secondaryColor] or [primaryColor].
  ///
  /// ── WHY NOT textColorSecondary ──────────────────────────────────
  ///
  /// Because that one means "on a surface that INVERTS with the
  /// theme", and these two surfaces do not invert - they are brand
  /// colours and stay put. Using it here meant the profile's social
  /// buttons drew black icons on a near-black chip in dark mode and
  /// vanished.
  ///
  /// Always white, because both surfaces are always dark.
  Color get onBrandColor => Colors.white;
}
