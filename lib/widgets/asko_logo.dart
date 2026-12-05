import 'package:flutter/material.dart';

/// AskO mark — same as commit 25bde14: play `asko_chatbot.gif` via [Image.asset].
/// (Original continuous 3D clockwise GIF visualization; no substitute spin.)
class AskoLogo extends StatelessWidget {
  final double size;
  final bool spin;
  final Duration spinDuration;
  final BoxFit fit;
  final int? cacheSize;

  static const String asset = 'assets/images/asko_chatbot.gif';

  const AskoLogo({
    super.key,
    this.size = 72,
    this.spin = true,
    this.spinDuration = const Duration(milliseconds: 4350),
    this.fit = BoxFit.contain,
    this.cacheSize,
  });

  @override
  Widget build(BuildContext context) {
    // spin/spinDuration kept for call-site API compat; motion is in the GIF.
    return Image.asset(
      asset,
      width: size,
      height: size,
      fit: fit,
      cacheWidth: cacheSize,
      cacheHeight: cacheSize,
      filterQuality: FilterQuality.high,
      gaplessPlayback: true,
      errorBuilder: (_, __, ___) => Icon(
        Icons.eco_rounded,
        size: size * 0.7,
        color: const Color(0xFF66BB6A),
      ),
    );
  }
}
