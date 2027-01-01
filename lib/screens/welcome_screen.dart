// lib/screens/welcome_screen.dart
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import '../services/room_service.dart';
import '../services/sound_service.dart';
import '../services/notification_service.dart';
import '../theme.dart';
import '../widgets/app_logo.dart';
import '../widgets/fade_route.dart';
import '../widgets/pill_button.dart';
import 'room_chat_screen.dart';

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key});

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  final TextEditingController _name = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadSavedName();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      NotificationService.instance.requestPermission();
    });
  }

  Future<void> _loadSavedName() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/user_name.txt');
      if (await file.exists()) {
        final saved = (await file.readAsString()).trim();
        if (saved.isNotEmpty && mounted) {
          _name.text = saved;
          RoomService.instance.userName = saved;
        }
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _enter() async {
    await SoundService.instance.playTap();
    final n = _name.text.trim();
    final finalName = n.isEmpty ? 'User' : n;
    RoomService.instance.userName = finalName;
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = File('${dir.path}/user_name.txt');
      await file.writeAsString(finalName);
    } catch (_) {}
    if (mounted) {
      Navigator.of(context).pushReplacement(fadeRoute(const RoomChatScreen()));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(26, 0, 26, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const AppLogo(size: 120),
                const SizedBox(height: 24),
                const Text(
                  'Bichat',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 40,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -1.2,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Chat with people nearby',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppColors.muted,
                    fontSize: 14,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 32),
                TextField(
                  controller: _name,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _enter(),
                  style: const TextStyle(color: Colors.white, fontSize: 15),
                  decoration: InputDecoration(
                    hintText: 'Enter your display name',
                    hintStyle: const TextStyle(color: AppColors.muted),
                    prefixIcon: const Icon(Icons.person_outline_rounded, color: AppColors.muted, size: 20),
                    filled: true,
                    fillColor: AppColors.card,
                    contentPadding: const EdgeInsets.symmetric(vertical: 16, horizontal: 20),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(999),
                      borderSide: const BorderSide(color: AppColors.border),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(999),
                      borderSide: const BorderSide(color: Colors.white, width: 1.2),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                PillButton(label: 'Get Started', onTap: _enter),
                const SizedBox(height: 20),
                const Text(
                  '100% Offline  •  Encrypted  •  Private',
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
