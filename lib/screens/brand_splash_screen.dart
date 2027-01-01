// lib/screens/brand_splash_screen.dart
import 'dart:async';

import 'package:flutter/material.dart';

import '../theme.dart';
import '../widgets/app_logo.dart';
import '../widgets/fade_route.dart';
import 'welcome_screen.dart';

class BrandSplashScreen extends StatefulWidget {
  const BrandSplashScreen({super.key});

  @override
  State<BrandSplashScreen> createState() => _BrandSplashScreenState();
}

class _BrandSplashScreenState extends State<BrandSplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _reveal = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  Future<void> _playIntro() async {
    await Future<void>.delayed(const Duration(milliseconds: 350));
    if (!mounted) return;
    await _reveal.forward();
    await Future<void>.delayed(const Duration(milliseconds: 900));
    if (mounted) {
      Navigator.of(context).pushReplacement(fadeRoute(const WelcomeScreen()));
    }
  }

  @override
  void initState() {
    super.initState();
    unawaited(_playIntro());
  }

  @override
  void dispose() {
    _reveal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Center(
          child: AnimatedBuilder(
            animation: _reveal,
            builder: (context, child) {
              final progress = Curves.easeInOutCubic.transform(_reveal.value);
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Transform.translate(
                        offset: Offset(10 * (1 - progress), 0),
                        child: const AppLogo(size: 76),
                      ),
                      ClipRect(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          widthFactor: progress,
                          child: const SizedBox(
                            width: 174,
                            child: Padding(
                              padding: EdgeInsets.only(left: 14),
                              child: const Text(
                                'BiChat',
                                maxLines: 1,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 38,
                                  height: 1,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -1.3,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Opacity(
                    opacity: progress,
                    child: const Text(
                      'Chat with people nearby',
                      style: TextStyle(
                        color: AppColors.muted,
                        fontSize: 14,
                        letterSpacing: 0.25,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
