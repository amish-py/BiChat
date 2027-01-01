// lib/screens/call_screen.dart
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/audio_call_service.dart';
import '../services/avatar_service.dart';
import '../services/room_services.dart';
import '../services/sound_service.dart';
import '../theme.dart';

/// Discord-style audio call screen.
///
/// Shows every member of the public mesh as an avatar tile (deterministic
/// offline avatars from [UserAvatar]) with a speaking ring, a live call timer,
/// and bottom controls: mute, speaker / Bluetooth routing, and end call.
/// The end-call button lives here — not on the chat screen.
class CallScreen extends StatefulWidget {
  const CallScreen({super.key});

  static Future<void> open(BuildContext context) {
    return Navigator.of(context).push(
      PageRouteBuilder(
        opaque: true,
        barrierColor: Colors.black,
        transitionDuration: const Duration(milliseconds: 280),
        pageBuilder: (_, __, ___) => const CallScreen(),
        transitionsBuilder: (_, animation, __, child) {
          final curved =
              CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
          return FadeTransition(
            opacity: curved,
            child: ScaleTransition(
              scale: Tween(begin: 0.94, end: 1.0).animate(curved),
              child: child,
            ),
          );
        },
      ),
    );
  }

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  final AudioCallService _call = AudioCallService.instance;
  final RoomService _room = RoomService.instance;

  Timer? _ticker;
  Duration _elapsed = Duration.zero;

  @override
  void initState() {
    super.initState();
    _call.onStateChanged = () {
      if (mounted) setState(() {});
    };
    _room.addListener(_onRoomChanged);
    _startTimer();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final ok = await _call.startCall();
      if (!ok && mounted) {
        SoundService.instance.playError();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Microphone permission is needed to start the call.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      if (mounted) setState(() {});
    });
  }

  void _onRoomChanged() {
    if (mounted) setState(() {});
  }

  void _startTimer() {
    _elapsed = Duration.zero;
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _elapsed += const Duration(seconds: 1));
    });
  }

  String get _timerText {
    final m = _elapsed.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = _elapsed.inSeconds.remainder(60).toString().padLeft(2, '0');
    final h = _elapsed.inHours;
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _call.onStateChanged = null;
    _room.removeListener(_onRoomChanged);
    super.dispose();
  }

  Future<void> _endCall() async {
    if (_ending) return;
    _ending = true;
    await SoundService.instance.playCallEnd();
    await _call.endCall();
    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  bool _ending = false;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _endCall();
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0B0B0D),
        body: SafeArea(
          child: Column(
            children: [
              _header(),
              Expanded(child: _participantGrid()),
              _controls(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: const BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              const Text(
                'IN CALL',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.6,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            _timerText,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 42,
              fontWeight: FontWeight.w300,
              letterSpacing: -1,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${_room.onlineCount} connected nearby',
            style: const TextStyle(color: AppColors.muted, fontSize: 12),
          ),
        ],
      ),
    );
  }

  /// Discord-style tile grid: 1 user full width, 2 side-by-side, 3-4 quadrants.
  Widget _participantGrid() {
    final members = <_Participant>[
      _Participant(
        uid: _room.uid,
        name: _room.userName,
        isSelf: true,
        speaking: _call.inCall && !_call.muted,
      ),
      for (final m in _room.members.values)
        if (!_room.isBlocked(m.uid, m.name))
          _Participant(
            uid: m.uid,
            name: m.name,
            isSelf: false,
            speaking: _call.activePeers.contains(m.uid),
          ),
    ];

    final count = members.length;
    final columns = count <= 1 ? 1 : (count <= 4 ? 2 : 3);

    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Wrap(
            alignment: WrapAlignment.center,
            runAlignment: WrapAlignment.center,
            spacing: 12,
            runSpacing: 12,
            children: members.map((p) {
              final tileWidth =
                  (constraints.maxWidth - (columns - 1) * 12) / columns;
              final tileHeight = math.min(tileWidth * 1.05, 190.0);
              return _avatarTile(p, tileWidth, tileHeight);
            }).toList(),
          ),
        );
      },
    );
  }

  Widget _avatarTile(_Participant p, double width, double height) {
    final gradient = AvatarPalette.gradientFor(
      p.uid.isNotEmpty ? p.uid : p.name,
    );
    final bool speaking = p.speaking;

    // Speaking -> white border/ring, idle -> gray. Exactly two states so the
    // UI is calm and obvious.
    final Color borderColor = speaking ? Colors.white : const Color(0xFF3F3F46);

    return SizedBox(
      width: width,
      height: height,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          color: const Color(0xFF141416),
          border: Border.all(
            color: borderColor,
            width: speaking ? 2.6 : 1.2,
          ),
          boxShadow: speaking
              ? [
                  BoxShadow(
                    color: Colors.white.withValues(alpha: 0.22),
                    blurRadius: 24,
                    spreadRadius: 1,
                  ),
                ]
              : null,
        ),
        child: Stack(
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(22),
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      gradient.first.withValues(alpha: 0.16),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  UserAvatar(
                    uid: p.uid,
                    name: p.name,
                    size: math.min(width * 0.42, 78),
                    showRing: speaking,
                  ),
                  const SizedBox(height: 12),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Text(
                      p.isSelf ? '${p.name} (You)' : p.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (p.isSelf && _call.muted)
                        const Padding(
                          padding: EdgeInsets.only(right: 4),
                          child: Icon(Icons.mic_off_rounded,
                              size: 12, color: Color(0xFFA1A1AA)),
                        ),
                      Text(
                        speaking ? 'speaking' : 'connected',
                        style: TextStyle(
                          color: speaking ? Colors.white : AppColors.muted,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _controls() {
    final muted = _call.muted;
    final speaker = _call.speakerEnabled;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 28),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _controlButton(
            icon: muted ? Icons.mic_off_rounded : Icons.mic_rounded,
            label: muted ? 'Unmute' : 'Mute',
            active: muted,
            onTap: () async {
              await SoundService.instance.playTap();
              _call.toggleMute();
              setState(() {});
            },
          ),
          _endButton(),
          _controlButton(
            icon: speaker
                ? Icons.volume_up_rounded
                : Icons.volume_down_rounded,
            label: speaker ? 'Speaker' : 'Earpiece',
            active: speaker,
            onTap: () async {
              await SoundService.instance.playTap();
              _call.toggleSpeaker();
              setState(() {});
            },
          ),
        ],
      ),
    );
  }

  Widget _controlButton({
    required IconData icon,
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: active ? Colors.white : const Color(0xFF232327),
              shape: BoxShape.circle,
            ),
            child: Icon(
              icon,
              size: 27,
              color: active ? Colors.black : Colors.white,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            label,
            style: TextStyle(
              color: active ? Colors.white : AppColors.muted,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _endButton() {
    return GestureDetector(
      onTap: _endCall,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: const BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
            ),
            child:
                const Icon(Icons.call_end_rounded, size: 32, color: Colors.black),
          ),
          const SizedBox(height: 8),
          const Text(
            'End',
            style: TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _Participant {
  final String uid;
  final String name;
  final bool isSelf;
  final bool speaking;

  const _Participant({
    required this.uid,
    required this.name,
    required this.isSelf,
    required this.speaking,
  });
}
