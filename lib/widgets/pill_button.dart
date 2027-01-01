// lib/widgets/pill_button.dart
import 'package:flutter/material.dart';

class PillButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final bool compact;

  const PillButton({
    super.key,
    required this.label,
    required this.onTap,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final double height = compact ? 40 : 64;
    final double knob = height - (compact ? 10 : 14);
    final bool enabled = onTap != null;

    final content = Row(
      mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
      children: [
        if (compact)
          Padding(
            padding: const EdgeInsets.only(left: 16, right: 10),
            child: Text(
              label,
              style: const TextStyle(
                color: Colors.black,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          )
        else
          Expanded(
            child: Center(
              child: Text(
                label,
                style: const TextStyle(
                  color: Colors.black,
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        Container(
          width: knob,
          height: knob,
          margin: const EdgeInsets.only(right: 5),
          decoration: const BoxDecoration(
            color: Colors.black,
            shape: BoxShape.circle,
          ),
          child: Icon(Icons.arrow_forward, color: Colors.white, size: compact ? 16 : 22),
        ),
      ],
    );

    return GestureDetector(
      onTap: onTap,
      child: Opacity(
        opacity: enabled ? 1 : 0.5,
        child: Container(
          height: height,
          padding: EdgeInsets.only(left: compact ? 0 : 20),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(999),
          ),
          child: content,
        ),
      ),
    );
  }
}