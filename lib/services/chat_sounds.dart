import 'package:audioplayers/audioplayers.dart';
import 'package:drivelife/services/trivia_sounds.dart' show TriviaSounds;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Which noise a thread is making.
enum ChatSound { sent, received }

/// The two notes a conversation makes.
///
/// ── WHY IT BORROWS TriviaSounds' AUDIO CONTEXT ──────────────────────
///
/// That context is a worked answer to a question this has too: how a
/// short sound effect should sit alongside everything else making
/// noise. iOS `ambient` obeys the hardware silent switch and mixes
/// rather than interrupting, so somebody listening to a podcast keeps
/// the podcast; Android `game` usage with no focus request is the same
/// bargain, riding the media volume.
///
/// It is also the answer that took a crash to find - pairing `ambient`
/// with `mixWithOthers` asserts the moment the screen opens. Copying
/// the value would be copying that trap into a second place to be
/// rediscovered.
///
/// ── WHY THE SENT SOUND FIRES ON THE TAP ─────────────────────────────
///
/// Not on the server confirming. A send is a round trip, and a noise a
/// second after the thumb left the button reads as belonging to
/// something else entirely. The bubble appears optimistically for the
/// same reason, and this sound belongs to the bubble.
///
/// A send that then fails is shown as failed, with a retry - which is a
/// thing to look at rather than a thing to hear.
///
/// ── AND WHY THE RECEIVED ONE IS A DIFF ──────────────────────────────
///
/// See hasNewIncoming in message_grouping.dart. The realtime
/// subscription re-fetches the whole conversation on every change, so
/// "a message arrived" is something to work out rather than something
/// to be told.
class ChatSounds {
  ChatSounds._();

  static final ChatSounds instance = ChatSounds._();

  static const String _mutedKey = 'chat_sounds_muted';

  static String _asset(ChatSound sound) => switch (sound) {
    ChatSound.sent => 'sounds/message_sent.wav',
    ChatSound.received => 'sounds/message_received.wav',
  };

  /// One player each, for the same reason the countdown has four: a
  /// reply landing while your own message is still sounding would cut
  /// the first off mid-note, which is audible as a click.
  final Map<ChatSound, AudioPlayer> _players = {};

  bool _ready = false;
  bool _muted = false;

  bool get muted => _muted;

  /// Load the files and read the preference.
  ///
  /// Called when a thread opens rather than at app start. Two decoded
  /// files sitting in memory for somebody who never messages anybody
  /// are two files too many, and this is cheap enough to do on every
  /// open - it returns immediately once loaded.
  Future<void> prepare() async {
    if (_ready) return;

    try {
      final prefs = await SharedPreferences.getInstance();
      _muted = prefs.getBool(_mutedKey) ?? false;
    } catch (_) {
      // A preference that cannot be read is not a reason to be silent.
      // Default to making noise, which is what the thread was opened
      // expecting.
      _muted = false;
    }

    for (final sound in ChatSound.values) {
      try {
        final player = AudioPlayer()
          ..setReleaseMode(ReleaseMode.stop)
          ..setPlayerMode(PlayerMode.lowLatency);

        await player.setAudioContext(TriviaSounds.audioContext);
        await player.setSource(AssetSource(_asset(sound)));

        _players[sound] = player;

        if (kDebugMode) {
          debugPrint('[chat] loaded ${_asset(sound)}');
        }
      } catch (e) {
        // One file failing is not worth taking a conversation down
        // for. A silent thread is a working thread.
        debugPrint('[chat] could not load ${_asset(sound)}: $e');
      }
    }

    _ready = true;

    if (kDebugMode) {
      debugPrint(
        '[chat] prepare done: ${_players.length}/${ChatSound.values.length} '
        'players, muted=$_muted',
      );
    }
  }

  Future<void> setMuted(bool muted) async {
    _muted = muted;

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_mutedKey, muted);
    } catch (e) {
      // Applied for this run either way. Losing the preference is
      // better than refusing to honour it.
      debugPrint('[chat] could not save the mute setting: $e');
    }
  }

  /// Make the noise, and the matching buzz.
  ///
  /// ── THE HAPTIC IS NOT MUTED WITH THE SOUND ─────────────────────
  ///
  /// Muting is about not making noise in a quiet room, which is the
  /// room where the buzz is doing the most work. Somebody who silenced
  /// the chime still wants to know a reply came in - the same bargain
  /// the countdown makes.
  ///
  /// Never awaited by callers. A sound that cannot play must not hold
  /// up the frame that draws the message.
  Future<void> play(ChatSound sound) async {
    _buzz(sound);

    // Temporary, kDebugMode only. "No sound" has four different causes
    // -- never called, muted, never loaded, or refused by the platform
    // -- and they are indistinguishable from the outside. Each one
    // says which.
    if (kDebugMode) {
      debugPrint(
        '[chat] play($sound): ready=$_ready muted=$_muted '
        'player=${_players[sound] != null}',
      );
    }

    if (_muted) return;

    final player = _players[sound];

    if (player == null) return;

    // Two tries, not one. Rewinding is what lets the same note fire
    // again a second later without stuttering, but low latency mode is
    // SoundPool on Android, where seeking is not supported and throws.
    // Under one try a refused seek would swallow the resume and the
    // sound would never play at all.
    try {
      await player.seek(Duration.zero);
    } catch (_) {
      // Not supported here. resume() restarts it anyway, which is what
      // the seek was asking for.
    }

    try {
      await player.resume();

      if (kDebugMode) {
        debugPrint('[chat] resume() returned for $sound, '
            'state=${player.state}, volume ok?');
      }
    } catch (e) {
      debugPrint('[chat] could not play $sound: $e');
    }
  }

  void _buzz(ChatSound sound) {
    switch (sound) {
      // Sending is something you did, and the button press already
      // feels like something. The lightest confirmation there is.
      case ChatSound.sent:
        HapticFeedback.lightImpact();

      // Receiving is something that happened TO you, with no touch to
      // hang off, so it has to be felt on its own.
      case ChatSound.received:
        HapticFeedback.mediumImpact();
    }
  }
}
