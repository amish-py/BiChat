// lib/screens/thank_you_screen.dart
import 'package:flutter/material.dart';

import '../services/room_services.dart';
import '../services/sound_service.dart';
import '../theme.dart';
import '../widgets/app_logo.dart';
import '../widgets/fade_route.dart';
import 'room_chat_screen.dart';

/// Shown after the user leaves the public chat.
///
/// Thanks the user for using the app and offers a single, obvious way back in.
class ThankYouScreen extends StatelessWidget {
  const ThankYouScreen({super.key});

  static Route<void> route() => fadeRoute(const ThankYouScreen());

  Future<void> _rejoin(BuildContext context) async {
    await SoundService.instance.playTap();
    await SoundService.instance.playJoin();
    if (!context.mounted) return;
    Navigator.of(context).pushReplacement(fadeRoute(const RoomChatScreen()));
  }

  @override
  Widget build(BuildContext context) {
    final reconnecting = RoomService.instance.active;
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(28, 0, 28, 32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const AppLogo(size: 104),
                const SizedBox(height: 28),
                const Text(
                  'Thank you',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 34,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -1,
                  ),
                ),
                const SizedBox(height: 10),
                const Text(
                  'for using Bichat 💙',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppColors.muted,
                    fontSize: 15,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 36),
                GestureDetector(
                  onTap: () => _rejoin(context),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 34,
                      vertical: 16,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.refresh_rounded,
                          color: Colors.black,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          reconnecting ? 'Reconnecting…' : 'Join again',
                          style: const TextStyle(
                            color: Colors.black,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                const Text(
                  'Offline  •  Encrypted  •  Nearby',
                  style: TextStyle(color: AppColors.muted, fontSize: 11),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
