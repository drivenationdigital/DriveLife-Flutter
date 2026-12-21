import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Which noise the countdown is making.
enum TriviaSound { tick, tickUrgent, lock, timeout }

/// The sounds and the buzzes of the trivia countdown.
///
/// ── WHY THIS IS NOT audio_service ──────────────────────────────────
///
/// That package is already in the app and is the wrong one. It exists
/// for background media: it claims an audio session, puts controls on
/// the lock screen and shows a notification. Doing that for a 55ms tick
/// would park a media player in somebody's notification shade because
/// they looked at a quiz.
///
/// ── HOW IT BEHAVES AROUND OTHER AUDIO ──────────────────────────────
///
/// Like a game, not like a player:
///
///   * iOS `ambient` - obeys the hardware silent switch, and mixes
///     rather than interrupting. Somebody playing a podcast keeps the
///     podcast. Somebody with the switch flipped hears nothing, which
///     is what the switch is for and is most of why there is no
///     elaborate settings screen here.
///   * Android `game` usage with no audio focus request - the same
///     bargain. It rides the media volume, so turning that down
///     silences it.
///
/// ── AND WHY EVERY SOUND IS ITS OWN PLAYER ──────────────────────────
///
/// A countdown fires a tick a second and then a lock on top of the
/// last one. Sharing a player means the second sound cuts the first
/// off mid-note, which is audible as a click. Four players is four
/// cheap objects, loaded once.
class TriviaSounds {
  TriviaSounds._();

  static final TriviaSounds instance = TriviaSounds._();

  static const String _mutedKey = 'trivia_sounds_muted';

  /// How the player sits alongside everything else making noise.
  ///
  /// Lifted out of [prepare] so it can be built without a platform:
  /// this value ASSERTS on illegal combinations, and the first version
  /// of it paired `ambient` with `mixWithOthers` - which throws the
  /// moment the screen opens and could not be caught by anything short
  /// of running the app. As a pure value it is one line in a test.
  static AudioContext get audioContext => AudioContext(
    // ── NO mixWithOthers HERE, DELIBERATELY ──────────────────────
    //
    // `ambient` already mixes - that is part of what the category
    // means - so setting the option as well is redundant. Worse,
    // audioplayers ASSERTS against it: the option may only be given
    // explicitly with playback, playAndRecord or multiRoute, and
    // passing it with ambient throws the moment the screen opens.
    //
    // Mixing and obeying the silent switch are both still true.
    // They come from the category, not from the option.
    iOS: AudioContextIOS(category: AVAudioSessionCategory.ambient),
    android: const AudioContextAndroid(
      isSpeakerphoneOn: false,
      stayAwake: false,
      contentType: AndroidContentType.sonification,
      usageType: AndroidUsageType.game,
      audioFocus: AndroidAudioFocus.none,
    ),
  );

  final Map<TriviaSound, AudioPlayer> _players = {};

  bool _ready = false;
  bool _muted = false;

  bool get muted => _muted;

  static String _asset(TriviaSound sound) => switch (sound) {
    TriviaSound.tick => 'sounds/tick.wav',
    TriviaSound.tickUrgent => 'sounds/tick_urgent.wav',
    TriviaSound.lock => 'sounds/lock.wav',
    TriviaSound.timeout => 'sounds/timeout.wav',
  };

  /// Load the files and read the preference.
  ///
  /// Called when the screen opens, not at app start: nothing else in
  /// the app makes these noises, and four decoded files sitting in
  /// memory for somebody who never opens trivia is four files too many.
  ///
  /// ── WHY PRELOADING MATTERS HERE MORE THAN USUAL ────────────────
  ///
  /// The first play of a file includes reading it off disk and handing
  /// it to the platform. That is tens of milliseconds, and it lands on
  /// the FIRST tick - the one that tells somebody the clock has
  /// started. Late, it reads as the app being slow at the exact moment
  /// it is asking them to be fast.
  Future<void> prepare() async {
    if (_ready) return;

    try {
      final prefs = await SharedPreferences.getInstance();
      _muted = prefs.getBool(_mutedKey) ?? false;
    } catch (_) {
      // A preference that cannot be read is not a reason to be silent
      // or to fail. Default to making noise, which is the state the
      // screen was opened expecting.
      _muted = false;
    }

    final context = audioContext;

    for (final sound in TriviaSound.values) {
      try {
        final player = AudioPlayer()
          ..setReleaseMode(ReleaseMode.stop)
          ..setPlayerMode(PlayerMode.lowLatency);

        await player.setAudioContext(context);
        await player.setSource(AssetSource(_asset(sound)));

        _players[sound] = player;
      } catch (e) {
        // One file failing is not worth taking the screen down for.
        // The game is perfectly playable in silence, and the haptics
        // are a separate mechanism that still works.
        debugPrint('[trivia] could not load ${_asset(sound)}: $e');
      }
    }

    _ready = true;
  }

  Future<void> setMuted(bool muted) async {
    _muted = muted;

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_mutedKey, muted);
    } catch (e) {
      // Remembered for this run either way. Losing the preference is
      // better than refusing to apply it.
      debugPrint('[trivia] could not save the mute setting: $e');
    }
  }

  /// Make the noise, and the matching buzz.
  ///
  /// ── THE HAPTIC IS NOT MUTED WITH THE SOUND ─────────────────────
  ///
  /// Muting is about not making noise in a quiet room, which is
  /// exactly the room where the buzz is doing the most work. Somebody
  /// who silenced the ticks still wants to feel the last three
  /// seconds, and taking that away as well would make the mute button
  /// turn the countdown off rather than turn it down.
  ///
  /// Nothing here is awaited by callers: a tick that cannot play must
  /// never hold up the frame that draws the clock.
  Future<void> play(TriviaSound sound) async {
    _buzz(sound);

    if (_muted) return;

    final player = _players[sound];

    if (player == null) return;

    // ── TWO TRIES, NOT ONE ─────────────────────────────────────────
    //
    // Rewinding first is what lets the same tick fire a second later
    // without stuttering. But low latency mode is SoundPool on
    // Android, where seeking is not supported and throws - and with
    // both calls under one try, a refused seek would swallow the
    // resume and the sound would never play at all.
    //
    // So the rewind is allowed to fail. On a platform that ignores it
    // the sample replays from the start anyway, which is the thing
    // the seek was asking for.
    try {
      await player.seek(Duration.zero);
    } catch (_) {
      // Not supported here. resume() below still restarts it.
    }

    try {
      await player.resume();
    } catch (e) {
      debugPrint('[trivia] could not play $sound: $e');
    }
  }

  void _buzz(TriviaSound sound) {
    switch (sound) {
      // A second passing is a small event and gets the smallest
      // feedback there is. selectionClick is the one made for "a value
      // changed under your finger", which is what a counter is.
      case TriviaSound.tick:
        HapticFeedback.selectionClick();

      // The last three seconds. Heavy, because by then the point is
      // to be felt without looking away from the four options.
      case TriviaSound.tickUrgent:
        HapticFeedback.heavyImpact();

      case TriviaSound.lock:
        HapticFeedback.mediumImpact();

      case TriviaSound.timeout:
        HapticFeedback.heavyImpact();
    }
  }

  /// Hand the files back.
  ///
  /// Called when the screen closes. Without it the players stay alive
  /// holding decoded audio for a screen nobody is looking at.
  Future<void> dispose() async {
    for (final player in _players.values) {
      try {
        await player.dispose();
      } catch (_) {
        // Already gone. Nothing to do and nothing to report.
      }
    }

    _players.clear();
    _ready = false;
  }
}
