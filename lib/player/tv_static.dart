import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import '../core/storage.dart';

/// Animated off-air TV static (white noise with rolling bands).
class TvStatic extends StatefulWidget {
  const TvStatic({super.key});

  @override
  State<TvStatic> createState() => _TvStaticState();
}

class _TvStaticState extends State<TvStatic>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 110),
  )..repeat();

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _anim,
        builder: (_, __) => CustomPaint(
          painter: _StaticPainter(_anim.value),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

class _StaticPainter extends CustomPainter {
  final double phase;
  _StaticPainter(this.phase);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = const Color(0xFF1B1B1D));
    final rng = Random((phase * 100000).round() * 1103515245 + 12345 & 0x7fffffff);

    // Fine white noise dots.
    List<Offset> points(int count) => List<Offset>.generate(
        count,
        (_) => Offset(rng.nextDouble() * w, rng.nextDouble() * h),
        growable: false);
    canvas.drawPoints(
      ui.PointMode.points,
      points(2800),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.42)
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.square,
    );
    canvas.drawPoints(
      ui.PointMode.points,
      points(1700),
      Paint()
        ..color = const Color(0xFFB0B0B8).withValues(alpha: 0.35)
        ..strokeWidth = 3.2
        ..strokeCap = StrokeCap.square,
    );
    canvas.drawPoints(
      ui.PointMode.points,
      points(1400),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.45)
        ..strokeWidth = 3.0
        ..strokeCap = StrokeCap.square,
    );

    // Horizontal snow streaks.
    for (var i = 0; i < 55; i++) {
      final y = rng.nextDouble() * h;
      final x = rng.nextDouble() * w;
      final lw = (0.02 + rng.nextDouble() * 0.25) * w;
      final white = rng.nextBool();
      canvas.drawRect(
        Rect.fromLTWH(x, y, lw, 1.0 + rng.nextDouble() * 2.0),
        Paint()
          ..color = (white ? Colors.white : Colors.black)
              .withValues(alpha: 0.10 + rng.nextDouble() * 0.22),
      );
    }

    // Rolling brighter band.
    final bandH = h * 0.12;
    final top = ((phase * (h + bandH)) % (h + bandH)) - bandH;
    canvas.drawRect(
      Rect.fromLTWH(0, top, w, bandH),
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, top),
          Offset(0, top + bandH),
          [
            Colors.transparent,
            Colors.white.withValues(alpha: 0.09),
            Colors.transparent,
          ],
          const [0.0, 0.5, 1.0],
        ),
    );

    // Scanlines.
    final line = Paint()..color = Colors.black.withValues(alpha: 0.22);
    for (var y = 0.0; y < h; y += 3.0) {
      canvas.drawRect(Rect.fromLTWH(0, y, w, 1.0), line);
    }
  }

  @override
  bool shouldRepaint(covariant _StaticPainter old) => old.phase != phase;
}

/// Loops a generated white-noise WAV through a small secondary media_kit
/// player. Used while a YourTV channel is off air.
class StaticNoiseSound {
  Player? _player;
  bool _want = false;
  bool _busy = false;

  Future<void> start() async {
    _want = true;
    if (_busy) return;
    _busy = true;
    try {
      final path = await _ensureWav();
      if (path == null) return;
      final p = _player ??= Player();
      await p.setPlaylistMode(PlaylistMode.loop);
      await p.setVolume(42);
      if (!_want) return;
      await p.open(Media(path), play: true);
      if (!_want) await p.stop();
    } catch (_) {
      // Sound is best-effort (no audio device, tests...).
    } finally {
      _busy = false;
    }
  }

  Future<void> stop() async {
    _want = false;
    try {
      await _player?.stop();
    } catch (_) {}
  }

  Future<void> dispose() async {
    _want = false;
    final p = _player;
    _player = null;
    try {
      await p?.dispose();
    } catch (_) {}
  }

  Future<String?> _ensureWav() async {
    try {
      final f = Storage.file('tv_static.wav');
      if (await f.exists() && await f.length() > 1000) return f.path;
      final bytes = _buildWav();
      await f.writeAsBytes(bytes, flush: true);
      return f.path;
    } catch (_) {
      // Storage not initialised (e.g. tests): try the temp folder.
      try {
        final f = File(
            '${Directory.systemTemp.path}${Platform.pathSeparator}crtodi_tv_static.wav');
        if (await f.exists() && await f.length() > 1000) return f.path;
        await f.writeAsBytes(_buildWav(), flush: true);
        return f.path;
      } catch (_) {
        return null;
      }
    }
  }

  static Uint8List _buildWav() {
    const sampleRate = 11025;
    const seconds = 2;
    const n = sampleRate * seconds;
    const dataSize = n * 2;
    final b = BytesBuilder();
    void ascii(String s) => b.add(s.codeUnits);
    void u32(int v) =>
        b.add([v & 0xff, (v >> 8) & 0xff, (v >> 16) & 0xff, (v >> 24) & 0xff]);
    void u16(int v) => b.add([v & 0xff, (v >> 8) & 0xff]);
    ascii('RIFF');
    u32(36 + dataSize);
    ascii('WAVE');
    ascii('fmt ');
    u32(16);
    u16(1); // PCM
    u16(1); // mono
    u32(sampleRate);
    u32(sampleRate * 2);
    u16(2);
    u16(16);
    ascii('data');
    u32(dataSize);
    final rng = Random(424242);
    var lp = 0.0;
    for (var i = 0; i < n; i++) {
      final white = rng.nextInt(65536) - 32768;
      lp = lp * 0.30 + white * 0.70;
      var v = lp * 0.55;
      // Random crackles.
      if (rng.nextInt(900) == 0) v += (rng.nextBool() ? 1 : -1) * 9000;
      final s = v.round().clamp(-32768, 32767);
      b.add([s & 0xff, (s >> 8) & 0xff]);
    }
    return b.toBytes();
  }
}
