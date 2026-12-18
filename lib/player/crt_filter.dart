import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Old television look: scanlines, phosphor mask, vignette, rounded tube
/// corners and a faint flicker. Drawn over the video, never touches playback.
class CrtOverlay extends StatefulWidget {
  /// 0.0 (almost invisible) .. 1.0 (heavy)
  final double intensity;
  const CrtOverlay({super.key, this.intensity = 0.6});

  @override
  State<CrtOverlay> createState() => _CrtOverlayState();
}

class _CrtOverlayState extends State<CrtOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _flicker = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1700),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _flicker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final k = widget.intensity.clamp(0.0, 1.0);
    return IgnorePointer(
      child: Stack(fit: StackFit.expand, children: [
        // Painted once per size/intensity, then cached by the raster layer.
        RepaintBoundary(
          child: CustomPaint(painter: _CrtPainter(k)),
        ),
        AnimatedBuilder(
          animation: _flicker,
          builder: (_, __) => ColoredBox(
            color: Colors.white
                .withValues(alpha: 0.035 * k * (0.4 + 0.6 * _flicker.value)),
          ),
        ),
      ]),
    );
  }
}

class _CrtPainter extends CustomPainter {
  final double k;
  _CrtPainter(this.k);

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;

    // Scanlines.
    final step = math.max(3.0, size.height / 240);
    final line = Paint()..color = Colors.black.withValues(alpha: 0.30 * k);
    for (var y = 0.0; y < size.height; y += step) {
      canvas.drawRect(Rect.fromLTWH(0, y, size.width, step * 0.45), line);
    }

    // Phosphor RGB mask (very light).
    final mw = math.max(3.0, size.width / 640);
    final masks = [
      Paint()..color = const Color(0xFFFF0000).withValues(alpha: 0.05 * k),
      Paint()..color = const Color(0xFF00FF00).withValues(alpha: 0.05 * k),
      Paint()..color = const Color(0xFF0000FF).withValues(alpha: 0.05 * k),
    ];
    var i = 0;
    for (var x = 0.0; x < size.width; x += mw) {
      canvas.drawRect(Rect.fromLTWH(x, 0, mw, size.height), masks[i % 3]);
      i++;
    }

    // Vignette.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.radial(
          rect.center,
          size.longestSide * 0.62,
          [Colors.transparent, Colors.black.withValues(alpha: 0.62 * k)],
          const [0.55, 1.0],
        ),
    );

    // Rounded tube corners.
    final r = math.min(size.width, size.height) * (0.02 + 0.05 * k);
    final frame = Path.combine(
      PathOperation.difference,
      Path()..addRect(rect),
      Path()..addRRect(RRect.fromRectAndRadius(rect, Radius.circular(r))),
    );
    canvas.drawPath(frame, Paint()..color = Colors.black);
  }

  @override
  bool shouldRepaint(covariant _CrtPainter old) => old.k != k;
}

/// Small CRT toggle used in both players.
class CrtToggleButton extends StatelessWidget {
  final bool on;
  final VoidCallback onPressed;
  final String tooltip;
  const CrtToggleButton(
      {super.key, required this.on, required this.onPressed, required this.tooltip});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(Icons.tv, color: on ? const Color(0xFF4FE3C1) : Colors.white),
    );
  }
}

/// VHS tape look: chroma bleed, colour speckles, a rolling tracking band,
/// occasional glitch bars and the noisy head-switching strip at the bottom.
/// Purely visual, drawn over the video without touching playback.
class VhsOverlay extends StatefulWidget {
  final double intensity;
  const VhsOverlay({super.key, this.intensity = 0.6});

  @override
  State<VhsOverlay> createState() => _VhsOverlayState();
}

class _VhsOverlayState extends State<VhsOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  )..repeat();

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final k = widget.intensity.clamp(0.0, 1.0);
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _anim,
        builder: (_, __) => CustomPaint(
          painter: _VhsPainter(k, _anim.value),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

class _VhsPainter extends CustomPainter {
  final double k;
  final double phase;
  _VhsPainter(this.k, this.phase);

  @override
  void paint(Canvas canvas, Size size) {
    if (k <= 0) return;
    final w = size.width;
    final h = size.height;
    final rect = Offset.zero & size;
    final rng = math.Random((phase * 100000).round() * 2654435761 & 0x7fffffff);

    // Slightly milky, warm tape cast.
    canvas.drawRect(
        rect, Paint()..color = const Color(0xFFFFF2DC).withValues(alpha: 0.035 * k));

    // Chroma bleed: soft horizontal red/cyan bands.
    for (var i = 0; i < 9; i++) {
      final y = rng.nextDouble() * h;
      final bh = 1.0 + rng.nextDouble() * 4.0 * k;
      final x = rng.nextDouble() * w * 0.15;
      final bw = w * (0.35 + rng.nextDouble() * 0.65);
      final c = i.isEven
          ? const Color(0xFFFF2A4A)
          : const Color(0xFF20E0FF);
      canvas.drawRect(
        Rect.fromLTWH(x, y, bw, bh),
        Paint()..color = c.withValues(alpha: 0.045 * k),
      );
    }

    // Colour speckles / tape dropouts.
    final speckles = (150 * k).round();
    for (var i = 0; i < speckles; i++) {
      final x = rng.nextDouble() * w;
      final y = rng.nextDouble() * h;
      final sw = 1.0 + rng.nextDouble() * 3.0;
      final sh = 1.0 + rng.nextDouble();
      final c = switch (i % 5) {
        0 => const Color(0xFFFF3B5C),
        1 => const Color(0xFF35E6FF),
        2 => const Color(0xFF50FF7A),
        _ => Colors.white,
      };
      canvas.drawRect(
        Rect.fromLTWH(x, y, sw, sh),
        Paint()..color = c.withValues(alpha: (0.04 + rng.nextDouble() * 0.07) * k),
      );
    }

    // Rolling tracking band.
    final bandH = h * (0.10 + 0.04 * k);
    final travel = h + bandH * 2;
    final bandTop = phase * travel - bandH;
    final bandRect = Rect.fromLTWH(0, bandTop, w, bandH);
    canvas.drawRect(
      bandRect,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, bandTop),
          Offset(0, bandTop + bandH),
          [
            Colors.transparent,
            Colors.white.withValues(alpha: 0.10 * k),
            Colors.white.withValues(alpha: 0.045 * k),
            Colors.transparent,
          ],
          const [0.0, 0.35, 0.7, 1.0],
        ),
    );
    for (var i = 0; i < 16; i++) {
      final y = bandTop + rng.nextDouble() * bandH;
      final x = rng.nextDouble() * w;
      final lw = w * (0.05 + rng.nextDouble() * 0.45);
      final white = i.isEven;
      canvas.drawRect(
        Rect.fromLTWH(x, y, lw, 0.8 + rng.nextDouble() * 1.4),
        Paint()
          ..color = (white ? Colors.white : Colors.black)
              .withValues(alpha: (white ? 0.05 : 0.12) * k),
      );
      if (i % 4 == 0) {
        canvas.drawRect(
          Rect.fromLTWH(x + 6 * k, y + 1.5, lw * 0.6, 1.0),
          Paint()
              ..color = const Color(0xFF30E8FF).withValues(alpha: 0.09 * k),
        );
      }
    }

    // Occasional glitch bars.
    for (var i = 0; i < 5; i++) {
      final y = rng.nextDouble() * h;
      final bh = 1.0 + rng.nextDouble() * 7.0 * k;
      final x = rng.nextDouble() * w * 0.25;
      final bw = w * (0.2 + rng.nextDouble() * 0.75);
      final c = switch (i % 3) {
        0 => Colors.white,
        1 => const Color(0xFFFF4060),
        _ => const Color(0xFF2CE2FF),
      };
      canvas.drawRect(
        Rect.fromLTWH(x, y, bw, bh),
        Paint()..color = c.withValues(alpha: 0.05 * k),
      );
    }

    // Head-switching noise strip at the bottom.
    final stripH = math.max(4.0, h * 0.022);
    final stripY = h - stripH;
    canvas.drawRect(
      Rect.fromLTWH(0, stripY, w, stripH),
      Paint()..color = Colors.black.withValues(alpha: 0.18 * k),
    );
    var x = 0.0;
    while (x < w) {
      final seg = 3.0 + rng.nextDouble() * 10.0;
      final shade = rng.nextInt(3);
      final c = shade == 0
          ? Colors.white
          : (shade == 1 ? Colors.black : const Color(0xFF9AA4AC));
      final y = stripY + rng.nextDouble() * stripH * 0.8;
      final sh = 1.0 + rng.nextDouble() * stripH * 0.35;
      canvas.drawRect(
        Rect.fromLTWH(x, y, seg, sh),
        Paint()..color = c.withValues(alpha: (0.15 + rng.nextDouble() * 0.25) * k),
      );
      x += seg + rng.nextDouble() * 3.0;
    }

    // Faint horizontal wobble lines.
    for (var i = 0; i < 14; i++) {
      final y = rng.nextDouble() * h;
      canvas.drawRect(
        Rect.fromLTWH(0, y, w, 0.8),
        Paint()..color = Colors.black.withValues(alpha: 0.045 * k),
      );
    }

    // Soft warm vignette.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.radial(
          rect.center,
          size.longestSide * 0.7,
          [Colors.transparent, const Color(0xFF2A1608).withValues(alpha: 0.28 * k)],
          const [0.6, 1.0],
        ),
    );
  }

  @override
  bool shouldRepaint(covariant _VhsPainter old) =>
      old.k != k || old.phase != phase;
}

/// Small VHS toggle used in both players.
class VhsToggleButton extends StatelessWidget {
  final bool on;
  final VoidCallback onPressed;
  final String tooltip;
  const VhsToggleButton(
      {super.key, required this.on, required this.onPressed, required this.tooltip});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(Icons.videocam, color: on ? const Color(0xFF4FE3C1) : Colors.white),
    );
  }
}
