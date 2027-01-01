// lib/services/sound_service.dart
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Central place for all UI/UX sound effects.
///
/// Sounds are short, professionally mixed tones (see `assets/sounds`). Every
/// sound is optionally paired with haptic feedback so the app feels responsive
/// on mobile even when the device is muted.
class SoundService {
  SoundService._();
  static final SoundService instance = SoundService._();

  static const _callStart = 'sounds/call_start.wav';
  static const _callEnd = 'sounds/call_end.wav';
  static const _notify = 'sounds/notify.wav';

  /// Cached players keyed by asset path so the same sound can overlap cheaply.
  final Map<String, List<AudioPlayer>> _pool = {};
  final Map<String, int> _nextIndex = {};

  /// Global mute toggle (wired to the in-app setting if desired).
  bool muted = false;

  bool _contextApplied = false;

  /// A gentle media context so UI blips sit on top of everything else without
  /// stealing focus from music apps.
  static final AudioContext _context = AudioContext(
    iOS: AudioContextIOS(
      category: AVAudioSessionCategory.ambient,
      options: const {AVAudioSessionOptions.mixWithOthers},
    ),
    android: const AudioContextAndroid(
      isSpeakerphoneOn: false,
      stayAwake: false,
      contentType: AndroidContentType.sonification,
      usageType: AndroidUsageType.assistanceSonification,
      audioFocus: AndroidAudioFocus.none,
    ),
  );

  Future<void> _ensureContext(AudioPlayer player) async {
    if (_contextApplied) return;
    _contextApplied = true;
    try {
      await player.setAudioContext(_context);
    } catch (e) {
      debugPrint('SoundService audio context failed: $e');
    }
  }

  AudioPlayer _takePlayer(String asset) {
    final pool = _pool.putIfAbsent(asset, () => <AudioPlayer>[]);
    final idx = _nextIndex[asset] ?? 0;
    if (idx < pool.length) {
      _nextIndex[asset] = idx + 1;
      return pool[idx];
    }
    final player = AudioPlayer();
    pool.add(player);
    _nextIndex[asset] = pool.length;
    // Keep the pool small so long sessions don't leak players.
    if (pool.length > 4) {
      final removed = pool.removeAt(0);
      removed.dispose();
      _nextIndex[asset] = (_nextIndex[asset] ?? 1) - 1;
    }
    return pool.last;
  }

  Future<void> _play(String asset, {double volume = 0.85}) async {
    if (muted) return;
    try {
      final player = _takePlayer(asset);
      await _ensureContext(player);
      await player.setReleaseMode(ReleaseMode.stop);
      await player.setVolume(volume);
      // Restart cleanly so rapid repeats always produce sound.
      await player.stop();
      await player.play(AssetSource(asset));
    } catch (e) {
      debugPrint('SoundService could not play $asset: $e');
    }
  }

  /// Soft haptic click used for every tappable element (no audio).
  Future<void> playTap() async {
    HapticFeedback.selectionClick();
  }

  /// Distinct haptic only (no sound) — used where a click would be noisy.
  void hapticLight() => HapticFeedback.lightImpact();
  void hapticMedium() => HapticFeedback.mediumImpact();

  // Only two moments in the app make a sound: an incoming/outgoing call ring
  // and a notification. Every other interaction is silent (haptic only), which
  // keeps the app calm and professional. These no-op methods remain so call
  // sites stay simple.
  Future<void> playSend() async {}
  Future<void> playReceive() async {}
  Future<void> playTyping() async {}
  Future<void> playJoin() async {}
  Future<void> playLeave() async {}
  Future<void> playError() async {}

  /// Ring used when a call starts.
  Future<void> playCallStart() => _play(_callStart, volume: 0.9);
  Future<void> playCallEnd() => _play(_callEnd, volume: 0.9);

  /// Alert used for incoming notifications.
  Future<void> playNotify() => _play(_notify, volume: 0.85);

  Future<void> disposeAll() async {
    for (final pool in _pool.values) {
      for (final p in pool) {
        try {
          await p.stop();
          await p.dispose();
        } catch (_) {}
      }
    }
    _pool.clear();
    _nextIndex.clear();
  }
}
