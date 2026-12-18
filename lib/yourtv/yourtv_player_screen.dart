import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:provider/provider.dart';

import '../addons/addon_host.dart';
import '../core/i18n.dart';
import '../core/platform_info.dart';
import '../core/settings.dart';
import '../player/crt_filter.dart';
import '../player/player_mode.dart';
import '../player/track_sheet.dart';
import '../player/tv_static.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'broadcast.dart';
import 'models.dart';
import 'yourtv_store.dart';

/// Full screen "TV set": Up/Down (or swipe / buttons) zap channels, OK shows
/// the on-screen display with audio, subtitles, CRT filter, skip and guide.
class YourTvPlayerScreen extends StatefulWidget {
  final String channelId;
  const YourTvPlayerScreen({super.key, required this.channelId});

  @override
  State<YourTvPlayerScreen> createState() => _YourTvPlayerScreenState();
}

class _YourTvPlayerScreenState extends State<YourTvPlayerScreen> {
  final Player player = Player();
  late final VideoController controller = VideoController(player);
  final FocusNode _root = FocusNode(debugLabel: 'yourtv-root');

  late final YourTvStore _store;
  late final AddonHost _host;
  late final AppSettings _settings;

  BroadcastController? _bc;
  late String _channelId;
  bool _osd = true;
  Timer? _osdTimer;
  bool _showNumber = false;
  Timer? _numberTimer;
  final StaticNoiseSound _staticSound = StaticNoiseSound();
  bool _staticOn = false;
  bool _zapBurst = false;
  Timer? _zapTimer;

  @override
  void initState() {
    super.initState();
    _store = context.read<YourTvStore>();
    _host = context.read<AddonHost>();
    _settings = context.read<AppSettings>();
    _channelId = widget.channelId;
    enterPlayerMode();
    _tune(_channelId);
    _bumpOsd();
  }

  Future<void> _tune(String id) async {
    final ch = _store.byId(id);
    if (ch == null) return;
    _bc?.removeListener(_onBcChanged);
    _bc?.dispose();
    _stopStatic();
    final bc = BroadcastController(
        channel: ch,
        host: _host,
        store: _store,
        settings: _settings,
        player: player);
    bc.addListener(_onBcChanged);
    setState(() {
      _channelId = id;
      _bc = bc;
      _showNumber = true;
    });
    _numberTimer?.cancel();
    _numberTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _showNumber = false);
    });
    await bc.start();
  }

  void _onBcChanged() {
    final bc = _bc;
    if (bc == null) return;
    final want = bc.phase == BroadcastPhase.offAir ||
        bc.phase == BroadcastPhase.signalLost;
    if (want && !_staticOn) {
      _staticOn = true;
      _staticSound.start();
    } else if (!want && _staticOn) {
      _staticOn = false;
      if (!_zapBurst) _staticSound.stop();
    }
  }

  void _stopStatic() {
    _staticOn = false;
    _staticSound.stop();
  }

  /// Realistic old-TV burst (white noise + crackling sound) while zapping.
  void _startZapBurst() {
    _zapTimer?.cancel();
    setState(() => _zapBurst = true);
    _staticSound.start();
    _zapTimer = Timer(const Duration(milliseconds: 420), () {
      if (!mounted) return;
      setState(() => _zapBurst = false);
      if (!_staticOn) _staticSound.stop();
    });
  }

  void _zap(int dir) {
    final list = _store.channels;
    if (list.length < 2) return;
    final i = list.indexWhere((c) => c.id == _channelId);
    final n = list[(i + dir + list.length) % list.length];
    if (n.id == _channelId) return;
    _tune(n.id);
    if (_settings.staticTransition) _startZapBurst();
  }

  void _bumpOsd() {
    _osdTimer?.cancel();
    setState(() => _osd = true);
    _osdTimer = Timer(const Duration(seconds: 6), () {
      if (mounted) setState(() => _osd = false);
    });
  }

  KeyEventResult _onKey(FocusNode n, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.channelUp) {
      _zap(1);
      _bumpOsd();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowDown ||
        k == LogicalKeyboardKey.channelDown) {
      _zap(-1);
      _bumpOsd();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.select ||
        k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.space) {
      if (_osd) {
        player.playOrPause();
      }
      _bumpOsd();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.contextMenu || k == LogicalKeyboardKey.keyC) {
      _toggleCrt();
      _bumpOsd();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.keyV) {
      _toggleVhs();
      _bumpOsd();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _toggleCrt() =>
      _settings.update(() => _settings.crtYourTv = !_settings.crtYourTv);

  void _toggleVhs() =>
      _settings.update(() => _settings.vhsYourTv = !_settings.vhsYourTv);

  @override
  void dispose() {
    _osdTimer?.cancel();
    _numberTimer?.cancel();
    _zapTimer?.cancel();
    _bc?.removeListener(_onBcChanged);
    _bc?.dispose();
    _stopStatic();
    _staticSound.dispose();
    player.dispose();
    _root.dispose();
    exitPlayerMode();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>();
    final ch = _store.byId(_channelId);
    final bc = _bc;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        focusNode: _root,
        autofocus: true,
        onKeyEvent: _onKey,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _bumpOsd,
          onVerticalDragEnd: (d) {
            final v = d.primaryVelocity ?? 0;
            if (v.abs() > 300) _zap(v < 0 ? 1 : -1);
          },
          child: Stack(fit: StackFit.expand, children: [
            Video(
              controller: controller,
              controls: NoVideoControls,
              fill: Colors.black,
              subtitleViewConfiguration: SubtitleViewConfiguration(
                style: TextStyle(
                  fontSize: PlatformInfo.tvLayout ? 46 : 32,
                  color: Colors.white,
                  backgroundColor: const Color(0x99000000),
                ),
              ),
            ),
            if (ch != null)
              bc != null
                  ? ListenableBuilder(
                      listenable: bc,
                      builder: (_, __) => _watermark(ch, bc),
                    )
                  : _watermark(ch, null),
            if (bc != null)
              ListenableBuilder(
                listenable: bc,
                builder: (_, __) {
                  final p = bc.phase;
                  if (p != BroadcastPhase.offAir &&
                      p != BroadcastPhase.signalLost) {
                    return const SizedBox.shrink();
                  }
                  return const Positioned.fill(child: TvStatic());
                },
              ),
            if (_zapBurst) const Positioned.fill(child: TvStatic()),
            if (settings.crtYourTv) CrtOverlay(intensity: settings.crtIntensity),
            if (settings.vhsYourTv) VhsOverlay(intensity: settings.vhsIntensity),
            if (bc != null)
              ListenableBuilder(
                listenable: bc,
                builder: (_, __) => _statusLayer(bc),
              ),
            if (_showNumber && ch != null)
              Positioned(
                top: 24,
                right: 28,
                child: Text('${ch.number}',
                    style: TextStyle(
                        fontSize: 54,
                        fontWeight: FontWeight.w900,
                        color: Color(ch.color),
                        shadows: const [Shadow(blurRadius: 6, color: Colors.black)])),
              ),
            if (_osd && ch != null && bc != null)
              ListenableBuilder(
                listenable: bc,
                builder: (_, __) => _osdLayer(ch, bc, settings),
              ),
          ]),
        ),
      ),
    );
  }

  Widget _watermark(Channel ch, BroadcastController? bc) {
    final path = ch.watermarkPath;
    if (path == null || path.isEmpty) return const SizedBox.shrink();
    if (bc != null &&
        (bc.phase == BroadcastPhase.offAir ||
            bc.phase == BroadcastPhase.signalLost)) {
      return const SizedBox.shrink();
    }
    final w = MediaQuery.sizeOf(context).width *
        ch.watermarkScale.clamp(0.03, 0.7);
    final pad = PlatformInfo.tvLayout ? 34.0 : 18.0;
    final alignment = switch (ch.watermarkCorner) {
      'tl' => Alignment.topLeft,
      'tr' => Alignment.topRight,
      'bl' => Alignment.bottomLeft,
      _ => Alignment.bottomRight,
    };
    return Positioned.fill(
      child: IgnorePointer(
        child: SafeArea(
          child: Align(
            alignment: alignment,
            child: Padding(
              padding: EdgeInsets.all(pad),
              child: Opacity(
                opacity: ch.watermarkOpacity.clamp(0.0, 1.0),
                child: Image.file(
                  File(path),
                  width: w,
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _statusLayer(BroadcastController bc) {
    String? title;
    String? sub;
    var spinner = false;
    List<Widget> actions = const [];
    switch (bc.phase) {
      case BroadcastPhase.starting:
        spinner = true;
        title = context.tr('Tuning in...');
        break;
      case BroadcastPhase.offAir:
        title = context.tr('No shows on right now');
        final u = bc.offAirUntil;
        sub = u == null
            ? context.tr('This channel has no more broadcasts scheduled.')
            : context.tr('Back on air at {time}', {'time': formatClock(u)});
        actions = [
          FilledButton(
              autofocus: true,
              onPressed: bc.startAnyway,
              child: Text(context.tr('Start anyway')))
        ];
        break;
      case BroadcastPhase.signalLost:
        title = context.tr('Signal lost');
        sub = bc.message;
        spinner = true;
        break;
      case BroadcastPhase.failed:
        title = context.tr('Nothing could be played');
        sub = bc.message;
        actions = [
          FilledButton(
              autofocus: true,
              onPressed: bc.reshuffle,
              child: Text(context.tr('Try again')))
        ];
        break;
      case BroadcastPhase.empty:
        title = context.tr('This channel has no shows yet');
        sub = context.tr('Edit the channel and add some shows.');
        break;
      case BroadcastPhase.show:
      case BroadcastPhase.ads:
        return const SizedBox.shrink();
    }
    final onStatic = bc.phase == BroadcastPhase.offAir ||
        bc.phase == BroadcastPhase.signalLost;
    final content = Column(mainAxisSize: MainAxisSize.min, children: [
      if (spinner) const CircularProgressIndicator(),
      if (spinner) const SizedBox(height: 18),
      Text(title,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
      if (sub != null && sub.isNotEmpty) ...[
        const SizedBox(height: 8),
        Text(sub,
            textAlign: TextAlign.center,
            style: const TextStyle(color: CrtColors.textDim)),
      ],
      if (actions.isNotEmpty) const SizedBox(height: 18),
      ...actions,
    ]);
    return Container(
      color: onStatic ? Colors.transparent : Colors.black,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(30),
      child: onStatic
          ? DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.58),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Padding(padding: const EdgeInsets.all(24), child: content),
            )
          : content,
    );
  }

  Widget _osdLayer(Channel ch, BroadcastController bc, AppSettings settings) {
    final isAd = bc.phase == BroadcastPhase.ads;
    final next = bc.upcoming(count: 3);
    return Positioned.fill(
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [Color(0xE6000000), Color(0x00000000)],
            stops: [0.0, 0.7],
          ),
        ),
        padding: const EdgeInsets.fromLTRB(22, 0, 22, 18),
        alignment: Alignment.bottomCenter,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            IconButton(
              icon: const Icon(Icons.arrow_back),
              onPressed: () => Navigator.of(context).pop(),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
              decoration: BoxDecoration(
                  color: Color(ch.color), borderRadius: BorderRadius.circular(6)),
              child: Text('${ch.number}',
                  style: const TextStyle(
                      color: Colors.black, fontWeight: FontWeight.w900)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(ch.name,
                    style: const TextStyle(
                        color: CrtColors.textDim, fontWeight: FontWeight.w600)),
                Text(
                    isAd
                        ? '${context.tr('Advert')} ${bc.adIndex}/${bc.adCount}: ${bc.nowTitle}'
                        : bc.nowTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 20, fontWeight: FontWeight.w800)),
              ]),
            ),
          ]),
          if (!isAd && next.length > 1)
            Padding(
              padding: const EdgeInsets.only(left: 54, top: 2, bottom: 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '${context.tr('Next')}: ${next.skip(1).take(2).map((s) => '${formatClock(s.start)} ${s.title}').join('  ·  ')}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: CrtColors.textDim, fontSize: 12),
                ),
              ),
            ),
          StreamBuilder<Duration>(
            stream: player.stream.position,
            builder: (_, s) {
              final pos = s.data ?? Duration.zero;
              final dur = player.state.duration;
              final v = dur.inMilliseconds <= 0
                  ? 0.0
                  : (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0);
              return Row(children: [
                Text(formatDuration(pos),
                    style: const TextStyle(fontSize: 12, color: CrtColors.textDim)),
                // a live TV: no seeking, the schedule is the program
                Expanded(
                    child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: LinearProgressIndicator(value: v, minHeight: 3),
                )),
                Text(formatDuration(dur),
                    style: const TextStyle(fontSize: 12, color: CrtColors.textDim)),
              ]);
            },
          ),
          const SizedBox(height: 4),
          Wrap(alignment: WrapAlignment.center, spacing: 2, children: [
            IconButton(
                tooltip: context.tr('Previous channel'),
                onPressed: () => _zap(-1),
                icon: const Icon(Icons.keyboard_arrow_down)),
            IconButton(
                tooltip: context.tr('Next channel'),
                onPressed: () => _zap(1),
                icon: const Icon(Icons.keyboard_arrow_up)),
            StreamBuilder<bool>(
              stream: player.stream.playing,
              builder: (_, s) => IconButton(
                  onPressed: player.playOrPause,
                  icon: Icon((s.data ?? true) ? Icons.pause : Icons.play_arrow)),
            ),
            IconButton(
                tooltip: context.tr('Audio'),
                onPressed: () => showTrackSheet(context, player, subtitles: false),
                icon: const Icon(Icons.audiotrack)),
            IconButton(
                tooltip: context.tr('Subtitles'),
                onPressed: () => showTrackSheet(context, player, subtitles: true),
                icon: const Icon(Icons.subtitles)),
            CrtToggleButton(
                on: settings.crtYourTv,
                tooltip: context.tr('CRT filter'),
                onPressed: _toggleCrt),
            VhsToggleButton(
                on: settings.vhsYourTv,
                tooltip: context.tr('VHS filter'),
                onPressed: _toggleVhs),
            IconButton(
                tooltip: isAd ? context.tr('Skip advert') : context.tr('Skip show'),
                onPressed: isAd ? bc.skipAd : bc.skipShow,
                icon: const Icon(Icons.skip_next)),
            IconButton(
                tooltip: context.tr('Shuffle the schedule'),
                onPressed: bc.reshuffle,
                icon: const Icon(Icons.shuffle)),
          ]),
        ]),
      ),
    );
  }
}
