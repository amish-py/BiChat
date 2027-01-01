// lib/screens/profile_sheet.dart
import 'package:flutter/material.dart';

import '../services/avatar_service.dart';
import '../services/room_services.dart';
import '../services/sound_service.dart';
import '../theme.dart';

/// Bottom sheet profile card for a chat member.
///
/// Shows the deterministic avatar, display name, connection info and a
/// block / unblock action. Opened by tapping a user's avatar or name.
Future<void> showUserProfile(
  BuildContext context, {
  required String uid,
  required String name,
  bool isAi = false,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => UserProfileSheet(uid: uid, name: name, isAi: isAi),
  );
}

class UserProfileSheet extends StatefulWidget {
  final String uid;
  final String name;
  final bool isAi;

  const UserProfileSheet({
    super.key,
    required this.uid,
    required this.name,
    this.isAi = false,
  });

  @override
  State<UserProfileSheet> createState() => _UserProfileSheetState();
}

class _UserProfileSheetState extends State<UserProfileSheet> {
  final RoomService _s = RoomService.instance;

  bool get _isSelf => widget.uid == _s.uid;

  @override
  Widget build(BuildContext context) {
    final gradient = AvatarPalette.gradientFor(
      widget.uid.isNotEmpty ? widget.uid : widget.name,
    );
    final isBlocked = !_isSelf && _s.isBlocked(widget.uid, widget.name);

    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFF121214),
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Colored header band
            Container(
              width: double.infinity,
              padding: const EdgeInsets.only(top: 12, bottom: 64),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: gradient,
                ),
                borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
              ),
              child: Column(
                children: [
                  Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white54,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    'Profile',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            // Avatar overlapping the band
            Transform.translate(
              offset: const Offset(0, -46),
              child: UserAvatar(
                uid: widget.uid,
                name: widget.name,
                size: 92,
                isAi: widget.isAi,
                showRing: true,
              ),
            ),
            Transform.translate(
              offset: const Offset(0, -34),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Flexible(
                        child: Text(
                          widget.name,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.4,
                          ),
                        ),
                      ),
                      if (widget.isAi) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFF27272A),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Text(
                            'AI',
                            style: TextStyle(
                              color: Color(0xFFE4E4E7),
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    widget.isAi
                        ? 'Offline assistant'
                        : _isSelf
                            ? 'This is you'
                            : 'Nearby',
                    style: const TextStyle(color: AppColors.muted, fontSize: 13),
                  ),
                ],
              ),
            ),
            Transform.translate(
              offset: const Offset(0, -16),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                child: Column(
                  children: [
                    _infoRow(
                      icon: Icons.tag_rounded,
                      label: 'User ID',
                      value: widget.uid.isEmpty ? '—' : widget.uid,
                    ),
                    const SizedBox(height: 10),
                    _infoRow(
                      icon: Icons.chat_bubble_outline_rounded,
                      label: 'Room',
                      value: '# Public Chat',
                    ),
                    if (!_isSelf && !widget.isAi) ...[
                      const SizedBox(height: 18),
                      _blockButton(isBlocked),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _infoRow({
    required IconData icon,
    required String label,
    required String value,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFF18181B),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF27272A)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: AppColors.muted),
          const SizedBox(width: 12),
          Text(label, style: const TextStyle(color: AppColors.muted, fontSize: 13)),
          const Spacer(),
          Flexible(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _blockButton(bool isBlocked) {
    return GestureDetector(
      onTap: () async {
        await SoundService.instance.playTap();
        if (isBlocked) {
          _s.unblockUser(widget.uid, widget.name);
          SoundService.instance.playJoin();
        } else {
          _s.blockUser(widget.uid, widget.name);
          SoundService.instance.playLeave();
        }
        if (mounted) setState(() {});
        if (mounted) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: Text(
                  isBlocked
                      ? 'Unblocked ${widget.name}'
                      : 'Blocked ${widget.name}. Their messages are hidden.',
                  style: const TextStyle(color: Colors.white),
                ),
                behavior: SnackBarBehavior.floating,
                backgroundColor: const Color(0xFF18181B),
                duration: const Duration(seconds: 2),
              ),
            );
        }
      },
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 15),
        decoration: BoxDecoration(
          color: isBlocked ? const Color(0xFF1C1C1F) : const Color(0xFF232326),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: isBlocked ? const Color(0xFF2E2E32) : const Color(0xFF3F3F46),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              isBlocked ? Icons.lock_open_rounded : Icons.block_rounded,
              size: 18,
              color: Colors.white,
            ),
            const SizedBox(width: 8),
            Text(
              isBlocked ? 'Unblock user' : 'Block user',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
