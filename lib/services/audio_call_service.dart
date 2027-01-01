// lib/services/audio_call_service.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'package:permission_handler/permission_handler.dart';

/// Pure Bluetooth audio call (mesh-relayed).
///
/// Captures PCM from the microphone, packets it over the Bluetooth mesh links
/// with mesh relaying (store-and-forward with TTL) to reach peers that are not
/// directly connected (including via intermediate hops).
///
/// Playback is written straight through the loudspeaker of the device by
/// default (see [speakerEnabled]). Mute silences only the microphone — you can
/// still hear everyone else.
class AudioCallService {
  AudioCallService._();
  static final AudioCallService instance = AudioCallService._();

  AudioRecorder? _recorder;
  AudioPlayer? _playbackPlayer;
  bool _inCall = false;
  bool _muted = false; // mic muted
  bool _speakerEnabled = true; // loudspeaker vs earpiece routing
  int _txSeq = 0;
  int _segmentIdx = 0;

  /// Guards concurrent writes to the playback player. Overlapping `play()`
  /// calls on the same player drop audio, so playback is serialised.
  Future<void> _playbackChain = Future<void>.value();

  /// RX reassembly buffer keyed by sequence number.
  final Map<int, Uint8List> _rxChunks = {};
  int _rxNextExpected = 0;

  /// Persisted audio context: routes to the loudspeaker, keeps playing even
  /// when the screen locks, and mixes with other media.
  static final AudioContext _callAudioContext = AudioContext(
    iOS: AudioContextIOS(
      category: AVAudioSessionCategory.playAndRecord,
      options: const {AVAudioSessionOptions.defaultToSpeaker},
    ),
    android: const AudioContextAndroid(
      isSpeakerphoneOn: true,
      stayAwake: true,
      contentType: AndroidContentType.speech,
      usageType: AndroidUsageType.voiceCommunication,
      audioFocus: AndroidAudioFocus.gainTransientMayDuck,
    ),
  );

  StreamSubscription<Uint8List>? _streamSub;
  StreamSubscription<void>? _completeSub;

  Function(Map<String, dynamic>)? onSendPacket;
  VoidCallback? onStateChanged;

  /// UIDs of peers that have sent audio recently (for speaking indicators).
  final Set<String> activePeers = {};
  final Map<String, Timer> _peerTimers = {};

  bool get inCall => _inCall;
  bool get muted => _muted;
  bool get speakerEnabled => _speakerEnabled;

  /// Wires this service to a transport that broadcasts a packet to mesh links.
  void bind(void Function(Map<String, dynamic>) send) {
    onSendPacket = send;
  }

  void _notify() => onStateChanged?.call();

  /// Starts the call: opens mic stream and advertises call to the mesh.
  Future<bool> startCall() async {
    if (_inCall) return true;
    _recorder ??= AudioRecorder();
    _playbackPlayer ??= AudioPlayer();

    final hasPerm = await _recorder!.hasPermission();
    if (!hasPerm) {
      final st = await Permission.microphone.request();
      if (!st.isGranted) return false;
    }

    try {
      // Keep the loudspeaker routing applied for the whole call.
      await _playbackPlayer!.setAudioContext(_callAudioContext);
      await _playbackPlayer!.setReleaseMode(ReleaseMode.stop);
      await _playbackPlayer!.setVolume(1.0);
    } catch (e) {
      debugPrint('Call audio context setup failed: $e');
    }

    try {
      final stream = await _recorder!.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 16000,
          numChannels: 1,
          bitRate: 128000,
        ),
      );
      _streamSub = stream.listen(
        (bytes) {
          if (!_inCall || _muted) return;
          _sendChunk(bytes);
        },
        onError: (e) => debugPrint('Call stream error: $e'),
      );
    } catch (e) {
      debugPrint('Call mic start failed: $e');
      return false;
    }

    _inCall = true;
    _muted = false;
    _speakerEnabled = true;
    _txSeq = 0;
    _rxChunks.clear();
    _rxNextExpected = 0;
    _notify();

    _advertiseCall();
    return true;
  }

  /// Ends the call and tears down audio streams. Recorder/player are kept and
  /// reused so a new call can be started afterwards.
  Future<void> endCall() async {
    if (!_inCall) return;
    _inCall = false;
    _notify();

    await _streamSub?.cancel();
    _streamSub = null;
    try {
      await _recorder?.stop();
    } catch (_) {}
    try {
      await _playbackPlayer?.stop();
    } catch (_) {}
    _completeSub?.cancel();
    _completeSub = null;

    for (final t in _peerTimers.values) {
      t.cancel();
    }
    _peerTimers.clear();
    activePeers.clear();
    _rxChunks.clear();

    _endCallAdvertisement();
  }

  /// Toggles only the microphone. When muted, the local user is not heard but
  /// still hears everyone else.
  void toggleMute() {
    _muted = !_muted;
    _notify();
  }

  /// Toggles between the loudspeaker and the earpiece/headset. Applies the
  /// routing immediately while a call is live.
  void toggleSpeaker() {
    _speakerEnabled = !_speakerEnabled;
    _applySpeakerRouting();
    _notify();
  }

  void _applySpeakerRouting() {
    final player = _playbackPlayer;
    if (player == null) return;
    final context = _speakerEnabled
        ? _callAudioContext
        : AudioContext(
            iOS: AudioContextIOS(
              category: AVAudioSessionCategory.playAndRecord,
            ),
            android: const AudioContextAndroid(
              isSpeakerphoneOn: false,
              stayAwake: true,
              contentType: AndroidContentType.speech,
              usageType: AndroidUsageType.voiceCommunication,
              audioFocus: AndroidAudioFocus.gainTransientMayDuck,
            ),
          );
    player.setAudioContext(context).catchError((Object e) {
      debugPrint('Speaker routing change failed: $e');
    });
    // A non-zero volume is required for routing to take effect on some devices.
    player.setVolume(_speakerEnabled ? 1.0 : 0.9).catchError((Object _) {});
  }

  // ── transmit ──────────────────────────────────────────────────────────────

  void _sendChunk(Uint8List pcm) {
    final send = onSendPacket;
    if (send == null) return;
    send({
      'k': 'call_audio',
      'seq': _txSeq++,
      'data': base64Encode(pcm),
      'uid': '', // filled/normalised by transport
      'ttl': 6,
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
  }

  /// Called by the transport when a call_audio packet arrives from any peer.
  void onIncomingPacket(Map<String, dynamic> p) {
    if (!_inCall) return;
    final seq = p['seq'] as int?;
    final data = p['data'] as String?;
    if (seq == null || data == null) return;

    _markPeerActive(p['uid'] as String?);

    if (_rxChunks.containsKey(seq)) return;
    // Guard against unbounded growth from rogue/looping senders.
    if (_rxChunks.length > 240) _rxChunks.clear();
    // Reject suspiciously large audio packets (normal PCM chunks are small).
    if (data.length > 16384) return;
    try {
      _rxChunks[seq] = base64Decode(data);
    } catch (_) {
      return;
    }
    _tryFlushRx();
  }

  void _markPeerActive(String? uid) {
    if (uid == null || uid.isEmpty) return;
    activePeers.add(uid);
    _peerTimers[uid]?.cancel();
    _peerTimers[uid] = Timer(const Duration(milliseconds: 450), () {
      activePeers.remove(uid);
      _peerTimers.remove(uid);
      if (_inCall) _notify();
    });
  }

  void _tryFlushRx() {
    if (_rxChunks.isEmpty) return;
    final sorted = _rxChunks.keys.toList()..sort();
    if (sorted.first != _rxNextExpected) {
      // Drop stale packets that are far behind to avoid growing forever.
      _rxChunks.removeWhere((s, _) => s < _rxNextExpected);
      if (_rxChunks.isEmpty) return;
      _rxNextExpected = _rxChunks.keys.reduce((a, b) => a < b ? a : b);
    }
    final take = _rxChunks.keys
        .where((s) => s >= _rxNextExpected && s < _rxNextExpected + 8)
        .toList()
      ..sort();
    if (take.isEmpty) return;

    final buffer = BytesBuilder();
    for (final s in take) {
      final b = _rxChunks.remove(s)!;
      buffer.add(b);
      _rxNextExpected = s + 1;
    }
    _playPcmSegment(buffer.toBytes());
  }

  // ── receive playback ──────────────────────────────────────────────────────

  /// Serialises playback so consecutive PCM segments play back-to-back instead
  /// of interrupting one another (which caused silent/dropped audio).
  Future<void> _playPcmSegment(Uint8List pcm) async {
    if (!_inCall || pcm.isEmpty) return;
    _playbackChain = _playbackChain.then((_) => _doPlay(pcm));
  }

  Future<void> _doPlay(Uint8List pcm) async {
    if (!_inCall) return;
    final player = _playbackPlayer;
    if (player == null) return;
    final wav = _pcmToWav(pcm, sampleRate: 16000, channels: 1, bits: 16);
    try {
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/call_seg_${_segmentIdx++}.wav');
      await file.writeAsBytes(wav, flush: true);
      await player.play(DeviceFileSource(file.path));
      _completeSub?.cancel();
      _completeSub = player.onPlayerComplete.listen((_) {
        try {
          file.delete();
        } catch (_) {}
      });
    } catch (e) {
      debugPrint('Call playback error: $e');
    }
  }

  static Uint8List _pcmToWav(
    Uint8List pcm, {
    required int sampleRate,
    required int channels,
    required int bits,
  }) {
    final byteRate = sampleRate * channels * (bits ~/ 8);
    final blockAlign = channels * (bits ~/ 8);
    final dataSize = pcm.length;
    final header = Uint8List(44);

    void writeString(Uint8List h, int offset, String s) {
      for (int i = 0; i < s.length; i++) {
        h[offset + i] = s.codeUnitAt(i);
      }
    }

    void writeLE32(Uint8List h, int offset, int v) {
      h[offset] = v & 0xFF;
      h[offset + 1] = (v >> 8) & 0xFF;
      h[offset + 2] = (v >> 16) & 0xFF;
      h[offset + 3] = (v >> 24) & 0xFF;
    }

    void writeLE16(Uint8List h, int offset, int v) {
      h[offset] = v & 0xFF;
      h[offset + 1] = (v >> 8) & 0xFF;
    }

    writeString(header, 0, 'RIFF');
    writeLE32(header, 4, 36 + dataSize);
    writeString(header, 8, 'WAVE');
    writeString(header, 12, 'fmt ');
    writeLE32(header, 16, 16);
    writeLE16(header, 20, 1); // PCM
    writeLE16(header, 22, channels);
    writeLE32(header, 24, sampleRate);
    writeLE32(header, 28, byteRate);
    writeLE16(header, 32, blockAlign);
    writeLE16(header, 34, bits);
    writeString(header, 36, 'data');
    writeLE32(header, 40, dataSize);
    return Uint8List.fromList([...header, ...pcm]);
  }

  // ── mesh signalling ───────────────────────────────────────────────────────

  void _advertiseCall() {
    onSendPacket?.call({
      'k': 'call_start',
      'uid': '',
      'ttl': 6,
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
  }

  void _endCallAdvertisement() {
    onSendPacket?.call({
      'k': 'call_end',
      'uid': '',
      'ttl': 6,
      'ts': DateTime.now().millisecondsSinceEpoch,
    });
  }

  /// Handle call_start / call_end signalling from peers.
  void onCallSignal(Map<String, dynamic> p) {
    final kind = p['k'];
    if (kind == 'call_start') {
      _markPeerActive(p['uid'] as String?);
    } else if (kind == 'call_end') {
      final uid = p['uid'] as String?;
      if (uid != null) activePeers.remove(uid);
      _notify();
    }
  }

  Future<void> dispose() async {
    await endCall();
    await _recorder?.dispose();
    _recorder = null;
    await _playbackPlayer?.dispose();
    _playbackPlayer = null;
  }
}
