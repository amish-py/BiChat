// lib/main.dart
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'screens/brand_splash_screen.dart';
import 'services/notification_service.dart';
import 'theme.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await NotificationService.instance.init();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: AppColors.bg,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );
  runApp(const BichatApp());
}

class BichatApp extends StatelessWidget {
  const BichatApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'BiChat',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: const BrandSplashScreen(),
    );
  }
}
