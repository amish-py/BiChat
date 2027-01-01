// lib/widgets/network_hero.dart
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../theme.dart';
import 'app_logo.dart';

class NetworkHero extends StatefulWidget {
  const NetworkHero({super.key});

  @override
  State<NetworkHero> createState() => _NetworkHeroState();
}

class _NetworkHeroState extends State<NetworkHero>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 3200),
  )..repeat();

  static const Offset _logoCenter = Offset(160, 150);
  static const List<Offset> _nodes = [
    Offset(52, 52),
    Offset(268, 52),
    Offset(160, 282),
  ];
  static const List<IconData> _icons = [
    Icons.bluetooth_rounded,
    Icons.wifi_off_rounded,
    Icons.signal_cellular_off_rounded,
  ];

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Widget _node(Offset c, IconData icon) {
    return Positioned(
      left: c.dx - 32,
      top: c.dy - 32,
      child: Container(
        width: 64,
        height: 64,
        decoration: BoxDecoration(
          color: AppColors.card2,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: AppColors.border),
        ),
        child: Icon(icon, color: Colors.white, size: 28),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 320,
      height: 320,
      child: Stack(
        children: [
          Positioned.fill(
            child: AnimatedBuilder(
              animation: _c,
              builder: (context, _) => CustomPaint(
                painter: _WirePainter(
                  progress: _c.value,
                  nodes: _nodes,
                  logoCenter: _logoCenter,
                ),
              ),
            ),
          ),
          for (int i = 0; i < _nodes.length; i++) _node(_nodes[i], _icons[i]),
          Positioned(
            left: _logoCenter.dx - 56,
            top: _logoCenter.dy - 56,
            child: const AppLogo(size: 112),
          ),
        ],
      ),
    );
  }
}

class _WirePainter extends CustomPainter {
  final double progress;
  final List<Offset> nodes;
  final Offset logoCenter;

  _WirePainter({
    required this.progress,
    required this.nodes,
    required this.logoCenter,
  });

  Path _wire(int i) {
    final n = nodes[i];
    final Offset ctrl = i == 0
        ? Offset(n.dx, logoCenter.dy)
        : i == 1
            ? Offset(n.dx, logoCenter.dy)
            : Offset(n.dx - 44, (n.dy + logoCenter.dy) / 2);
    return Path()
      ..moveTo(n.dx, n.dy)
      ..quadraticBezierTo(ctrl.dx, ctrl.dy, logoCenter.dx, logoCenter.dy);
  }

  @override
  void paint(Canvas canvas, Size size) {
    for (int r = 0; r < 2; r++) {
      final t = (progress + r * 0.5) % 1;
      final ring = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = Colors.white.withValues(alpha: (1 - t) * 0.18);
      canvas.drawCircle(logoCenter, 56 + 56 * t, ring);
    }

    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xFF2A2A2A);

    final trail = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..color = Colors.white.withValues(alpha: 0.85);

    final glow = Paint()
      ..color = Colors.white.withValues(alpha: 0.5)
      ..maskFilter = const ui.MaskFilter.blur(BlurStyle.normal, 8);

    final dot = Paint()..color = Colors.white;

    for (int i = 0; i < nodes.length; i++) {
      final path = _wire(i);
      canvas.drawPath(path, base);

      final metric = path.computeMetrics().first;
      final len = metric.length;
      final t = (progress + i * 0.33) % 1;
      final head = len * t;
      final tail = (head - 70).clamp(0.0, len);
      canvas.drawPath(metric.extractPath(tail, head), trail);

      final tangent = metric.getTangentForOffset(head);
      if (tangent != null) {
        canvas.drawCircle(tangent.position, 9, glow);
        canvas.drawCircle(tangent.position, 4, dot);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _WirePainter old) => old.progress != progress;
}