import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:provider/provider.dart';

import '../addons/addon_host.dart';
import '../addons/models.dart';
import '../addons/resolver.dart';
import '../core/i18n.dart';
import '../core/platform_info.dart';
import '../core/settings.dart';
import '../library/history.dart';
import '../library/trakt.dart';
import '../ui/dialogs.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'playback_error_gate.dart';
import 'crt_filter.dart';
import 'play_request.dart';
import 'player_mode.dart';
import 'track_sheet.dart';

/// On-demand player: Kodi-like controls (audio/subtitle tracks, speed, seek,
/// resume, up next) with a Stremio/Nuvio look.
class PlayerScreen extends StatefulWidget {
  final PlayRequest request;
  const PlayerScreen({super.key, required this.request});

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  late final Player player = Player();
  late final VideoController controller = VideoController(player);
  late PlayRequest req = widget.request;

  final posN = ValueNotifier<Duration>(Duration.zero);
  final durN = ValueNotifier<Duration>(Duration.zero);
  final playingN = ValueNotifier<bool>(false);
  final bufferingN = ValueNotifier<bool>(true);
  final osdN = ValueNotifier<bool>(true);

  final FocusNode _rootNode = FocusNode(debugLabel: 'player-root');
  final FocusNode _playNode = FocusNode(debugLabel: 'player-play');
  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _osdTimer;
  Timer? _saveTimer;
  Timer? _scrubTimer;
  late final PlaybackErrorGate _errorGate;
  CancelToken? _cancel;

  bool _loading = true;
  bool _acceptErrors = false;
  bool _gateError = false;
  String? _error;
  List<String> _missing = const [];
  bool _disposed = false;
  bool _advancing = false;
  DateTime _openedAt = DateTime.fromMillisecondsSinceEpoch(0);
  BoxFit _fit = BoxFit.contain;
  double _rate = 1.0;
  Offset _lastTap = Offset.zero;

  late final AddonHost _host;
  late final HistoryStore _history;
  late final AppSettings _settings;

  @override
  void initState() {
    super.initState();
    _host = context.read<AddonHost>();
    _history = context.read<HistoryStore>();
    _settings = context.read<AppSettings>();
    _errorGate = PlaybackErrorGate(onFailure: _onPlaybackFailure);
    enterPlayerMode();
    _subs.add(player.stream.position.listen((p) {
      posN.value = p;
      if (p > Duration.zero) _markPlaybackStarted();
    }));
    _subs.add(player.stream.duration.listen((d) => durN.value = d));
    _subs.add(player.stream.playing.listen((p) => playingN.value = p));
    _subs.add(player.stream.buffering.listen((b) => bufferingN.value = b));
    _subs.add(player.stream.completed.listen(_onCompleted));
    _subs.add(player.stream.error.listen(_onPlayerError));
    _saveTimer = Timer.periodic(const Duration(seconds: 10), (_) => _record());
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    _kickOsd();
  }

  @override
  void dispose() {
    _disposed = true;
    _cancel?.cancel();
    _record();
    _history.saveNow();
    _osdTimer?.cancel();
    _saveTimer?.cancel();
    _scrubTimer?.cancel();
    _errorGate.dispose();
    for (final s in _subs) {
      s.cancel();
    }
    _rootNode.dispose();
    _playNode.dispose();
    player.dispose();
    exitPlayerMode();
    super.dispose();
  }

  // ------------------------------------------------------------------ loading
  /// mpv/media_kit forwards non-fatal error-level log lines (network, codec
  /// and renderer probes) to [Player.stream.error] while a stream is opening.
  /// [PlaybackErrorGate] holds them until real playback progress proves the
  /// stream works; once video is running late diagnostics must never interrupt
  /// it. media_kit's optimistic [Player.state.playing] is deliberately ignored.
  void _markPlaybackStarted() {
    if (_disposed || !_acceptErrors) return;
    _errorGate.markStarted();
    if (_gateError && mounted) {
      _gateError = false;
      setState(() => _error = null);
    }
  }

  void _onPlayerError(String e) {
    if (e.isEmpty || _disposed || !_acceptErrors) return;
    _errorGate.addError(
      e,
      isReady: () => player.state.position > Duration.zero,
      isBuffering: () => player.state.buffering,
    );
  }

  void _onPlaybackFailure(String e) {
    if (_disposed || !mounted || !_acceptErrors) return;
    _gateError = true;
    setState(() => _error = e);
  }

  Future<void> _load() async {
    if (_disposed) return;
    _errorGate.reset();
    _acceptErrors = false;
    _gateError = false;
    setState(() {
      _loading = true;
      _error = null;
      _missing = const [];
    });
    posN.value = Duration.zero;
    durN.value = Duration.zero;
    _cancel?.cancel();
    final cancel = _cancel = CancelToken();
    final res = await resolvePlayable(_host, req.url, cancel: cancel);
    if (_disposed || cancel.cancelled) return;
    if (res.type != ResultType.resolved || res.stream == null) {
      setState(() {
        _loading = false;
        _error = res.isError ? res.message : context.tr('Nothing to play.');
        _missing = res.missing;
      });
      return;
    }
    final s = res.stream!;
    if (s.drm) {
      setState(() {
        _loading = false;
        _error = context.tr('This stream is DRM protected and cannot be played.');
      });
      return;
    }

    var startMs = 0;
    final h = _history.find(req.url);
    if (h != null && !h.finished && h.positionMs > 15000) {
      if (_settings.resumePrompt) {
        final pick = await pickOne(context, context.tr('Resume playback?'), [
          context.tr('Resume from {time}',
              {'time': formatDuration(Duration(milliseconds: h.positionMs))}),
          context.tr('Start from the beginning'),
        ]);
        if (_disposed || cancel.cancelled) return;
        if (pick == 0) startMs = h.positionMs;
      } else {
        startMs = h.positionMs;
      }
    }

    _openedAt = DateTime.now();
    _errorGate.reset();
    _acceptErrors = true;
    try {
      await player.open(
        Media(
          s.url,
          httpHeaders: s.headers.isEmpty ? null : s.headers,
          start: startMs > 0 ? Duration(milliseconds: startMs) : null,
        ),
        play: true,
      );
    } catch (e) {
      _acceptErrors = false;
      if (!_disposed) {
        setState(() {
          _loading = false;
          _gateError = false;
          _error = '$e';
        });
      }
      return;
    }
    if (_disposed) return;
    // Rate and subtitle setup are optional enhancements: a failure there must
    // never cover a video that is already playing with a playback error.
    if (_rate != 1.0) {
      try {
        await player.setRate(_rate);
      } catch (_) {}
    }
    if (s.subtitles.isNotEmpty) {
      try {
        await player.setSubtitleTrack(SubtitleTrack.uri(s.subtitles.first));
      } catch (_) {}
    }
    if (_disposed) return;
    setState(() => _loading = false);
    _kickOsd();
  }

  Future<void> _installMissing() async {
    final ids = List<String>.from(_missing);
    setState(() => _loading = true);
    final unresolved = <String>[];
    for (final id in ids) {
      try {
        final r = await _host.installFromRepo(id);
        unresolved.addAll(r.unresolved);
      } catch (e) {
        unresolved.add(id);
      }
    }
    if (_disposed) return;
    if (unresolved.isNotEmpty) {
      setState(() {
        _loading = false;
        _error = context.tr('Could not install: {list}. Add the repository that provides them in Settings > Add-ons.',
            {'list': unresolved.join(', ')});
        _missing = const [];
      });
      return;
    }
    await _load();
  }

  // ------------------------------------------------------------------ history
  void _record() {
    final dur = durN.value;
    final pos = posN.value;
    if (_loading || dur.inSeconds < 30 || pos.inSeconds < 5) return;
    _history.record(
      id: req.url,
      title: req.title,
      subtitle: req.subtitle ?? req.parentTitle,
      art: req.art,
      fanart: req.fanart,
      addonId: req.addonId,
      parentUrl: req.parentUrl,
      parentTitle: req.parentTitle,
      positionMs: pos.inMilliseconds,
      durationMs: dur.inMilliseconds,
      mediaType: req.mediaType,
      season: req.season,
      episode: req.episode,
      device: _settings.deviceName,
    );
  }

  void _onCompleted(bool done) {
    if (!done || _disposed || _loading || _advancing) return;
    if (DateTime.now().difference(_openedAt) < const Duration(seconds: 3)) return;
    _advancing = true;
    _finishAndNext();
  }

  Future<void> _finishAndNext() async {
    final dur = durN.value;
    if (dur.inSeconds >= 30) {
      posN.value = dur;
      _record();
      // On-demand items only: LiveTV and YourTV never reach this player.
      final trakt = context.read<TraktService>();
      unawaited(trakt.markWatched(
        title: req.title,
        showTitle: req.parentTitle,
        mediaType: req.mediaType,
        season: req.season,
        episode: req.episode,
      ));
    }
    PlayRequest? next;
    if (_settings.autoplayNext) next = await _findNext();
    if (_disposed) return;
    if (next == null) {
      Navigator.of(context).maybePop();
      return;
    }
    req = next;
    _advancing = false;
    await _load();
  }

  Future<PlayRequest?> _findNext() async {
    try {
      var items = req.siblings;
      if (items == null && req.parentUrl != null) {
        final r = await _host.open(req.parentUrl!);
        if (r.type == ResultType.directory) items = r.items;
      }
      if (items == null || items.isEmpty) return null;
      var idx = items.indexWhere((e) => e.url == req.url);
      if (idx < 0) idx = items.indexWhere((e) => e.title == req.title);
      if (idx < 0) return null;
      for (var k = idx + 1; k < items.length; k++) {
        if (!items[k].folder) {
          return PlayRequest.fromItem(items[k],
              addonId: req.addonId,
              parentUrl: req.parentUrl,
              parentTitle: req.parentTitle,
              siblings: req.siblings);
        }
      }
    } catch (_) {}
    return null;
  }

  Future<void> _playNext() async {
    _advancing = true;
    final next = await _findNext();
    if (_disposed) return;
    _advancing = false;
    if (next == null) {
      showNotice(context, context.tr('No next item.'));
      return;
    }
    _record();
    req = next;
    await _load();
  }

  // --------------------------------------------------------------------- OSD
  void _kickOsd() {
    osdN.value = true;
    _osdTimer?.cancel();
    _osdTimer = Timer(const Duration(seconds: 5), () {
      if (!_disposed && playingN.value && _error == null) _hideOsd();
    });
  }

  void _hideOsd() {
    osdN.value = false;
    _rootNode.requestFocus();
  }

  void _showOsd({bool focusPlay = false}) {
    _kickOsd();
    if (focusPlay) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_disposed) _playNode.requestFocus();
      });
    }
  }

  void _seekBy(int seconds) {
    final dur = durN.value;
    var target = posN.value + Duration(seconds: seconds);
    if (target < Duration.zero) target = Duration.zero;
    if (dur > Duration.zero && target > dur) target = dur;
    player.seek(target);
    posN.value = target;
    _kickOsd();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (e is KeyDownEvent && k == LogicalKeyboardKey.keyV) {
      _toggleVhs();
      _kickOsd();
      return KeyEventResult.handled;
    }
    if (osdN.value) {
      // OSD visible: buttons and slider handle the keys; just keep it alive
      _kickOsd();
      return KeyEventResult.ignored;
    }
    if (k == LogicalKeyboardKey.arrowLeft || k == LogicalKeyboardKey.mediaRewind) {
      _seekBy(-10);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowRight || k == LogicalKeyboardKey.mediaFastForward) {
      _seekBy(10);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.arrowDown) {
      _showOsd(focusPlay: true);
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.select ||
        k == LogicalKeyboardKey.space ||
        k == LogicalKeyboardKey.mediaPlayPause) {
      player.playOrPause();
      _showOsd(focusPlay: true);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _scrub(double ms) {
    posN.value = Duration(milliseconds: ms.round());
    _scrubTimer?.cancel();
    _scrubTimer = Timer(const Duration(milliseconds: 450), () {
      player.seek(Duration(milliseconds: ms.round()));
    });
    _kickOsd();
  }

  Future<void> _pickSpeed() async {
    const rates = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];
    final i = await pickOne(context, context.tr('Playback speed'),
        [for (final r in rates) '${r}x']);
    if (i != null) {
      _rate = rates[i];
      await player.setRate(_rate);
      setState(() {});
    }
  }

  void _toggleVhs() {
    _settings.update(() => _settings.vhsOnDemand = !_settings.vhsOnDemand);
  }

  void _cycleFit() {
    setState(() {
      _fit = _fit == BoxFit.contain
          ? BoxFit.cover
          : (_fit == BoxFit.cover ? BoxFit.fill : BoxFit.contain);
    });
    showNotice(
        context,
        _fit == BoxFit.contain
            ? context.tr('Aspect: original')
            : (_fit == BoxFit.cover ? context.tr('Aspect: zoom') : context.tr('Aspect: stretch')));
  }

  // -------------------------------------------------------------------- build
  @override
  Widget build(BuildContext context) {
    final settings = context.watch<AppSettings>();
    return PopScope(
      canPop: true,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Focus(
          focusNode: _rootNode,
          autofocus: true,
          onKeyEvent: _onKey,
          child: Stack(fit: StackFit.expand, children: [
            Video(
              controller: controller,
              controls: NoVideoControls,
              fit: _fit,
              fill: Colors.black,
              subtitleViewConfiguration: SubtitleViewConfiguration(
                style: TextStyle(
                  fontSize: PlatformInfo.tvLayout ? 46 : 32,
                  color: Colors.white,
                  height: 1.3,
                  backgroundColor: const Color(0x99000000),
                ),
              ),
            ),
            if (settings.crtOnDemand) CrtOverlay(intensity: settings.crtIntensity),
            if (settings.vhsOnDemand) VhsOverlay(intensity: settings.vhsIntensity),
            // tap / double tap layer (touch devices)
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () => osdN.value ? _hideOsd() : _showOsd(),
                onDoubleTapDown: (d) => _lastTap = d.localPosition,
                onDoubleTap: () {
                  final w = MediaQuery.of(context).size.width;
                  _seekBy(_lastTap.dx < w / 2 ? -10 : 10);
                },
              ),
            ),
            ValueListenableBuilder<bool>(
              valueListenable: bufferingN,
              builder: (_, b, __) => (b || _loading) && _error == null
                  ? const Center(child: CircularProgressIndicator())
                  : const SizedBox.shrink(),
            ),
            if (_error != null) _buildError(context),
            ValueListenableBuilder<bool>(
              valueListenable: osdN,
              builder: (_, visible, __) => visible && _error == null
                  ? _buildOsd(context, settings)
                  : const SizedBox.shrink(),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _buildError(BuildContext context) {
    return Container(
      color: Colors.black87,
      alignment: Alignment.center,
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Icon(Icons.error_outline, size: 54, color: CrtColors.danger),
          const SizedBox(height: 12),
          Text(context.tr('Playback problem'),
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text(_error ?? '',
              textAlign: TextAlign.center,
              style: const TextStyle(color: CrtColors.textDim)),
          const SizedBox(height: 18),
          Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: [
            if (_missing.isNotEmpty)
              FilledButton.icon(
                autofocus: true,
                onPressed: _installMissing,
                icon: const Icon(Icons.download),
                label: Text(context.tr('Install missing add-ons')),
              ),
            FilledButton.tonalIcon(
              autofocus: _missing.isEmpty,
              onPressed: _load,
              icon: const Icon(Icons.refresh),
              label: Text(context.tr('Retry')),
            ),
            OutlinedButton(
              onPressed: () => Navigator.of(context).maybePop(),
              child: Text(context.tr('Back')),
            ),
          ]),
        ]),
      ),
    );
  }

  Widget _osdButton(IconData icon, String tooltip, VoidCallback onTap,
      {FocusNode? node, bool active = false}) {
    return IconButton(
      focusNode: node,
      tooltip: tooltip,
      iconSize: PlatformInfo.tvLayout ? 34 : 26,
      color: active ? CrtColors.accent : Colors.white,
      style: IconButton.styleFrom(
        focusColor: CrtColors.accent.withValues(alpha: 0.35),
      ),
      icon: Icon(icon),
      onPressed: () {
        onTap();
        _kickOsd();
      },
    );
  }

  Widget _buildOsd(BuildContext context, AppSettings settings) {
    final title = req.title;
    final sub = req.subtitle ?? req.parentTitle ?? '';
    return Stack(children: [
      // top bar
      Positioned(
        top: 0,
        left: 0,
        right: 0,
        child: Container(
          padding: const EdgeInsets.fromLTRB(8, 10, 12, 24),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.black87, Colors.transparent],
            ),
          ),
          child: SafeArea(
            bottom: false,
            child: Row(children: [
              _osdButton(Icons.arrow_back, context.tr('Back'),
                  () => Navigator.of(context).maybePop()),
              const SizedBox(width: 6),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                  if (sub.isNotEmpty)
                    Text(sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: CrtColors.textDim, fontSize: 13)),
                ]),
              ),
              CrtToggleButton(
                on: settings.crtOnDemand,
                tooltip: context.tr('CRT filter'),
                onPressed: () {
                  settings.update(() => settings.crtOnDemand = !settings.crtOnDemand);
                  _kickOsd();
                },
              ),
              VhsToggleButton(
                on: settings.vhsOnDemand,
                tooltip: context.tr('VHS filter'),
                onPressed: () {
                  _toggleVhs();
                  _kickOsd();
                },
              ),
              _osdButton(Icons.aspect_ratio, context.tr('Aspect ratio'), _cycleFit),
            ]),
          ),
        ),
      ),
      // bottom controls
      Positioned(
        bottom: 0,
        left: 0,
        right: 0,
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 30, 16, 10),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [Colors.black87, Colors.transparent],
            ),
          ),
          child: SafeArea(
            top: false,
            child: FocusTraversalGroup(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                ValueListenableBuilder<Duration>(
                  valueListenable: durN,
                  builder: (_, dur, __) => ValueListenableBuilder<Duration>(
                    valueListenable: posN,
                    builder: (_, pos, __) {
                      final max = dur.inMilliseconds.toDouble();
                      final val = pos.inMilliseconds.toDouble().clamp(0.0, max > 0 ? max : 1.0);
                      return Row(children: [
                        Text(formatDuration(pos),
                            style: const TextStyle(fontSize: 12.5)),
                        Expanded(
                          child: Slider(
                            value: val,
                            min: 0,
                            max: max > 0 ? max : 1.0,
                            onChanged: max > 0 ? _scrub : null,
                            onChangeEnd: (v) {
                              _scrubTimer?.cancel();
                              player.seek(Duration(milliseconds: v.round()));
                            },
                          ),
                        ),
                        Text(formatDuration(dur),
                            style: const TextStyle(fontSize: 12.5)),
                      ]);
                    },
                  ),
                ),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 4,
                  children: [
                    _osdButton(Icons.replay_30, '-30s', () => _seekBy(-30)),
                    _osdButton(Icons.replay_10, '-10s', () => _seekBy(-10)),
                    ValueListenableBuilder<bool>(
                      valueListenable: playingN,
                      builder: (_, playing, __) => _osdButton(
                        playing ? Icons.pause_circle_filled : Icons.play_circle_fill,
                        playing ? context.tr('Pause') : context.tr('Play'),
                        player.playOrPause,
                        node: _playNode,
                      ),
                    ),
                    _osdButton(Icons.forward_10, '+10s', () => _seekBy(10)),
                    _osdButton(Icons.forward_30, '+30s', () => _seekBy(30)),
                    const SizedBox(width: 14),
                    _osdButton(Icons.audiotrack, context.tr('Audio'),
                        () => showTrackSheet(context, player, subtitles: false)),
                    _osdButton(Icons.subtitles, context.tr('Subtitles'),
                        () => showTrackSheet(context, player, subtitles: true)),
                    _osdButton(Icons.speed, context.tr('Playback speed'), _pickSpeed,
                        active: _rate != 1.0),
                    _osdButton(Icons.skip_next, context.tr('Next'), _playNext),
                  ],
                ),
              ]),
            ),
          ),
        ),
      ),
    ]);
  }
}
