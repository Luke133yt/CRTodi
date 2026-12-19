import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import '../addons/addon_host.dart';
import '../addons/models.dart';
import '../addons/resolver.dart';
import '../core/settings.dart';
import '../player/playback_error_gate.dart';
import 'episode_scanner.dart';
import 'models.dart';
import 'scheduler.dart';
import 'yourtv_store.dart';
import 'youtube.dart';

enum BroadcastPhase { starting, show, ads, offAir, signalLost, empty, failed }

/// Plays one YourTV channel from its persistent wall-clock schedule.
///
/// At any instant the schedule decides which show (and which episode/how deep
/// into it), advert or off-air gap is on air. Playback simply follows the
/// clock, applying the TV-style overrun rule and ad breaks calculated by
/// [Scheduler]. Manual skip/shuffle moves the schedule anchor so what follows
/// stays in sync with the wall clock.
class BroadcastController extends ChangeNotifier {
  final Channel channel;
  final AddonHost host;
  final YourTvStore store;
  final AppSettings settings;
  final Player player;

  late BroadcastSession session;
  BroadcastPhase phase = BroadcastPhase.starting;
  String message = '';
  DateTime? offAirUntil;
  int adIndex = 0;
  int adCount = 0;

  ShowEntry? _show;
  EpisodeRef? _episode;
  AdEntry? _ad;

  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _wakeTimer;
  late final PlaybackErrorGate _errorGate;
  int _errorRun = 0;
  bool _acceptErrors = false;
  bool _playbackFailure = false;
  bool _failCancelled = false;
  int _runId = 0;
  int _failures = 0;
  bool _disposed = false;
  DateTime _openedAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _learned = false;

  /// End of the currently playing unit (show airing, advert or off-air gap),
  /// in epoch milliseconds. Used to never skip the next airing when an item
  /// finishes.
  int _activeEndMs = 0;
  ResolvedStream? _adStream;
  bool _showScanRetried = false;

  BroadcastController({
    required this.channel,
    required this.host,
    required this.store,
    required this.settings,
    required this.player,
  }) {
    _errorGate = PlaybackErrorGate(onFailure: _onPlaybackFailure);
  }

  ShowEntry? get currentShow => _show;
  EpisodeRef? get currentEpisode => _episode;
  String get nowTitle => phase == BroadcastPhase.ads
      ? (_ad?.title ?? '')
      : (_episode != null && _show != null
          ? '${_show!.title} - ${_episode!.title}'
          : (_show?.title ?? ''));

  /// What is on now and what comes next (for the info banner).
  List<ProgramSlot> upcoming({int count = 4}) {
    if (channel.shows.isEmpty) return const [];
    return Scheduler.timeline(channel, session, DateTime.now(),
            horizon: const Duration(hours: 8), maxSlots: 16)
        .where((s) => s.kind == SlotKind.show || s.kind == SlotKind.offAir)
        .take(count)
        .toList();
  }

  // ------------------------------------------------------------------ start
  Future<void> start({bool forceNew = false}) async {
    if (channel.shows.isEmpty) {
      phase = BroadcastPhase.empty;
      notifyListeners();
      return;
    }
    session = store.sessionFor(channel, settings, forceNew: forceNew);
    if (forceNew) {
      session.ignoreWindow = false;
      store.saveSession(channel, session);
    }
    if (_subs.isEmpty) {
      _subs.add(player.stream.completed.listen(_onCompleted));
      _subs.add(player.stream.duration.listen(_onDuration));
      _subs.add(player.stream.position.listen((p) {
        if (p > Duration.zero) _markPlaybackStarted();
      }));
      _subs.add(player.stream.error.listen(_onPlayerError));
    }
    await _begin();
  }

  Future<void> reshuffle() => start(forceNew: true);

  Future<void> startAnyway() async {
    session.ignoreWindow = true;
    store.saveSession(channel, session);
    await _begin();
  }

  /// Picks the random start episode for shows that were waiting for their
  /// episode list to be scanned (once, then persisted).
  bool _resolveRandomStarts() {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    var changed = false;
    for (final show in channel.shows) {
      if (show.mode != ShowMode.randomEpisode || !show.randomStartPending) {
        continue;
      }
      final list = show.effectiveEpisodes;
      if (list.isEmpty) continue;
      show.startEpisode = Scheduler.effectiveStartEpisode(show, session.seed, list.length);
      show.randomStartPending = false;
      show.episodeBaseMs = nowMs;
      changed = true;
    }
    if (changed) store.touch(channel);
    return changed;
  }

  Future<void> _begin() async {
    final run = ++_runId;
    _wakeTimer?.cancel();
    _errorGate.reset();
    _acceptErrors = false;
    _playbackFailure = false;
    if (_disposed) return;
    if (channel.shows.isEmpty) {
      phase = BroadcastPhase.empty;
      notifyListeners();
      return;
    }
    if (session.anchorMs <= 0) {
      session.anchorMs = DateTime.now().millisecondsSinceEpoch;
      store.saveSession(channel, session);
    }
    _resolveRandomStarts();
    var now = DateTime.now();
    var np = Scheduler.at(channel, session, now);

    // A series must know its episodes before the schedule can be accurate.
    if (np.kind == SlotKind.show &&
        np.show != null &&
        np.show!.mode != ShowMode.single &&
        np.show!.episodes.isEmpty) {
      phase = BroadcastPhase.starting;
      _show = np.show;
      _episode = null;
      notifyListeners();
      await _scan(np.show!);
      if (_disposed || run != _runId) return;
      if (_resolveRandomStarts()) {
        // The chosen random start resets the episode counter from now.
      }
      now = DateTime.now();
      np = Scheduler.at(channel, session, now);
    }

    if (_disposed || run != _runId) return;
    switch (np.kind) {
      case SlotKind.offAir:
        await _enterOffAir(np, run);
        break;
      case SlotKind.ads:
        await _playAds(np, run);
        break;
      case SlotKind.show:
        await _playShow(np, run);
        break;
    }
  }

  Future<void> _enterOffAir(NowPlaying np, int run) async {
    _acceptErrors = false;
    await player.stop();
    if (_disposed || run != _runId) return;
    _show = null;
    _episode = null;
    _ad = null;
    phase = BroadcastPhase.offAir;
    offAirUntil = np.slotEnd;
    _activeEndMs = np.slotEnd.millisecondsSinceEpoch;
    _adStream = null;
    message = '';
    notifyListeners();
    _scheduleWake(np.slotEnd, run);
  }

  // ------------------------------------------------------------------ shows
  Future<void> _playShow(NowPlaying np, int run) async {
    final show = np.show!;
    phase = BroadcastPhase.starting;
    _learned = false;
    if (_show?.id != show.id) _showScanRetried = false;
    _show = show;
    _episode = np.episode;
    _ad = null;
    _adStream = null;
    _activeEndMs = np.slotEnd.millisecondsSinceEpoch;
    adIndex = 0;
    adCount = np.ads.length;
    offAirUntil = null;
    notifyListeners();
    try {
      var url = show.source.url;
      if (show.mode != ShowMode.single) {
        if (show.episodes.isEmpty) {
          await _scan(show);
          if (_disposed || run != _runId) return;
          // The freshly scanned list (and a possible startUrl) can change
          // which episode this airing is: recompute the schedule.
          np = Scheduler.at(channel, session, DateTime.now());
          _episode = np.episode;
          _activeEndMs = np.slotEnd.millisecondsSinceEpoch;
        }
        var list = show.effectiveEpisodes;
        // Safety net against a stale/truncated episode cache: if only one
        // episode is known, look at the add-on listing once more before
        // assuming the series really has a single episode.
        if (!_showScanRetried &&
            list.length <= 1 &&
            show.source.isAddon &&
            np.ordinal > 0) {
          _showScanRetried = true;
          final fresh = await EpisodeScanner(host).scan(show.source.url);
          if (fresh.length > list.length) {
            _mergeEpisodes(show, fresh);
            list = show.effectiveEpisodes;
            // Recompute which episode this airing should play with the
            // complete list so the schedule does not stay stuck on #1.
            np = Scheduler.at(channel, session, DateTime.now());
            _episode = np.episode ?? list.first;
            _activeEndMs = np.slotEnd.millisecondsSinceEpoch;
            list = show.effectiveEpisodes;
          }
        }
        if (list.isEmpty) {
          throw 'No episodes found in "${show.title}"';
        }
        var ep = np.episode;
        if (ep == null) {
          final idx = np.episodeIndex >= 0
              ? np.episodeIndex.clamp(0, list.length - 1)
              : 0;
          ep = list[idx];
        }
        if (!list.contains(ep)) {
          final idx = np.episodeIndex >= 0
              ? np.episodeIndex.clamp(0, list.length - 1)
              : 0;
          ep = list[idx];
        }
        _episode = ep;
        url = ep.url;
      }
      final stream = await _resolve(url);
      if (_disposed || run != _runId) return;
      // Wall-clock position inside the episode: reopening the channel later
      // resumes exactly where the broadcast would be.
      final offset = DateTime.now().difference(np.showStart).inMilliseconds;
      final startMs = offset > 0 ? offset : 0;
      // Learn the real duration on first play to improve scheduling accuracy.
      if (!_learned) {
        _learned = true;
        player.stream.duration.listen((d) {
          if (d.inMilliseconds > 0 && _show != null && _episode != null) {
            _show!.knownDurationSec = d.inSeconds;
            _episode!.durationSec = d.inSeconds;
            store.touch(channel);
          }
        }, onError: (_) {});
      }
      await _open(stream, startMs);
      if (_disposed || run != _runId) return;
      _failures = 0;
      phase = BroadcastPhase.show;
      message = '';
      notifyListeners();
      _scheduleWake(DateTime.fromMillisecondsSinceEpoch(_activeEndMs), run);
    } catch (e) {
      await _fail('$e', run);
    }
  }

  Future<void> _playAds(NowPlaying np, int run) async {
    _acceptErrors = false;
    phase = BroadcastPhase.ads;
    _ad = np.ad;
    _show = np.show;
    _episode = np.episode;
    _adStream = null;
    _activeEndMs = np.slotEnd.millisecondsSinceEpoch;
    adIndex = np.adIndex + 1;
    adCount = np.adCount;
    _learned = false;
    offAirUntil = null;
    notifyListeners();
    final ad = np.ad;
    if (ad == null) {
      await _jumpTo(np.slotEnd);
      return;
    }
    try {
      final stream = await _resolveAd(ad);
      if (_disposed || run != _runId) return;
      _adStream = stream;
      final offset = DateTime.now().difference(np.slotStart).inMilliseconds;
      await _open(stream, offset > 0 ? offset : 0, noSubtitles: true);
      if (_disposed || run != _runId) return;
      notifyListeners();
      _scheduleWake(np.slotEnd, run);
    } catch (_) {
      if (_disposed || run != _runId) return;
      // A broken advert is simply skipped.
      await _jumpTo(np.slotEnd);
    }
  }

  /// Turns an advert source into a playable stream. YouTube links are
  /// resolved through the ad-free InnerTube client; other sources are either
  /// resolved by their add-on or used as direct URLs.
  Future<ResolvedStream> _resolveAd(AdEntry ad) async {
    final src = ad.source;
    if (src.isAddon) return _resolve(src.url);
    if (isYoutubeUrl(src.url)) {
      final yt = await resolveYoutubeVideo(src.url);
      if (ad.durationSec <= 0 && yt.durationSec != null && yt.durationSec! > 0) {
        ad.durationSec = yt.durationSec!;
        store.touch(channel);
      }
      return parseDirectUrl(yt.url);
    }
    return parseDirectUrl(src.url);
  }

  /// Replays the current advert from the beginning while the ad break still
  /// has time left. Keeps the break filled without touching the schedule.
  Future<void> _loopAd() async {
    final s = _adStream;
    if (s == null) return;
    try {
      await _open(s, 0, noSubtitles: true);
    } catch (_) {}
  }

  Future<void> _scan(ShowEntry show) async {
    final old = {
      for (final e in show.episodes) e.url: e,
    };
    final list = await EpisodeScanner(host).scan(show.source.url);
    _mergeEpisodes(show, list, old: old);
    resolveShowStartUrl(show);
    store.touch(channel);
  }

  void _mergeEpisodes(ShowEntry show, List<EpisodeRef> fresh,
      {Map<String, EpisodeRef>? old}) {
    old ??= {for (final e in show.episodes) e.url: e};
    for (final e in fresh) {
      final o = old[e.url];
      if (o != null) {
        if (e.overview.isEmpty && o.overview.isNotEmpty) e.overview = o.overview;
        if (e.durationSec <= 0 && o.durationSec > 0) e.durationSec = o.durationSec;
      }
    }
    show.episodes = fresh;
  }

  Future<ResolvedStream> _resolve(String url) async {
    final res = await resolvePlayable(host, url);
    if (res.type == ResultType.resolved && res.stream != null) {
      if (res.stream!.drm) {
        throw 'This stream is DRM protected and cannot be played.';
      }
      return res.stream!;
    }
    throw res.isError
        ? res.message
        : 'The selected source did not return a playable stream.';
  }

  Future<void> _open(ResolvedStream s, int resumeMs,
      {bool noSubtitles = false}) async {
    _openedAt = DateTime.now();
    _errorGate.reset();
    _errorRun = _runId;
    _acceptErrors = true;
    _playbackFailure = false;
    _failCancelled = false;
    await player.open(
      Media(
        s.url,
        httpHeaders: s.headers.isEmpty ? null : s.headers,
        start: resumeMs > 0 ? Duration(milliseconds: resumeMs) : null,
      ),
      play: true,
    );
    if (noSubtitles) {
      try {
        await player.setSubtitleTrack(SubtitleTrack.no());
      } catch (_) {}
    }
  }

  void _scheduleWake(DateTime end, int run) {
    _wakeTimer?.cancel();
    final now = DateTime.now();
    var delay = end.difference(now) + const Duration(milliseconds: 250);
    if (delay.isNegative) delay = const Duration(milliseconds: 50);
    _wakeTimer = Timer(delay, () {
      if (_disposed || run != _runId) return;
      _begin();
    });
  }

  /// Fast-forwards the channel schedule to [target] (manual skip / early end)
  /// by shifting the anchor, keeping the wall-clock episode progression intact.
  Future<void> _jumpTo(DateTime target) async {
    final now = DateTime.now();
    if (Scheduler.usesTimetable(channel)) {
      // Daily timetable slots stay at their real clock times: skipping cannot
      // move the anchor, so remember that everything before [target] is
      // skipped from now on.
      final targetMs = target.millisecondsSinceEpoch;
      if (targetMs > session.skipBeforeMs) {
        session.skipBeforeMs = targetMs;
        store.saveSession(channel, session);
      }
      await _begin();
      return;
    }
    final delta = target.difference(now).inMilliseconds + 100;
    if (delta > 0) {
      session.anchorMs -= delta;
      // Keep each show's episode progression aligned: the episode counter is
      // relative to episodeBaseMs, which must move with the anchor.
      for (final show in channel.shows) {
        if (show.episodeBaseMs > 0) {
          show.episodeBaseMs -= delta;
        }
      }
      store.saveSession(channel, session);
      store.touch(channel);
    }
    await _begin();
  }

  Future<void> _fail(String msg, int run) async {
    if (_disposed || run != _runId) return;
    _acceptErrors = false;
    _failures++;
    message = msg;
    if (_failures > channel.shows.length) {
      _wakeTimer?.cancel();
      phase = BroadcastPhase.failed;
      notifyListeners();
      return;
    }
    // Where the next show after the broken one starts in the schedule.
    final target = Scheduler.at(channel, session, DateTime.now()).nextStart;
    _wakeTimer?.cancel();
    phase = BroadcastPhase.signalLost;
    notifyListeners();
    await Future<void>.delayed(const Duration(seconds: 4));
    if (_disposed || run != _runId || _failCancelled) return;
    if (DateTime.now().isBefore(target) || Scheduler.usesTimetable(channel)) {
      await _jumpTo(target);
    } else {
      await _begin();
    }
  }

  // ------------------------------------------------------------- end of show
  void skipShow() {
    if (phase != BroadcastPhase.show) return;
    final target = Scheduler.at(channel, session, DateTime.now()).nextStart;
    _jumpTo(target);
  }

  void skipAd() {
    if (phase != BroadcastPhase.ads) return;
    final target = Scheduler.at(channel, session, DateTime.now()).nextStart;
    _jumpTo(target);
  }

  // ------------------------------------------------------------ player events
  void _onCompleted(bool done) {
    if (!done) return;
    if (DateTime.now().difference(_openedAt) < const Duration(milliseconds: 1500)) {
      return;
    }
    if (_disposed) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (phase == BroadcastPhase.ads) {
      // A finished advert restarts until the ad break is actually over, so
      // the break is filled even when the advert is shorter than planned.
      if (_activeEndMs > nowMs + 1200) {
        _loopAd();
      } else {
        _begin();
      }
      return;
    }
    if (phase == BroadcastPhase.show) {
      // Only jump when this airing's own out-point is still ahead. Using the
      // next airing's slotEnd here (as an earlier version did) silently
      // skipped the next episode/show on every completion.
      if (_activeEndMs > nowMs + 1200) {
        _jumpTo(DateTime.fromMillisecondsSinceEpoch(_activeEndMs));
      } else {
        // Natural end of the block: the schedule already points at the next
        // airing.
        _begin();
      }
    }
  }

  void _onPlayerError(String err) {
    if (err.isEmpty || _disposed || !_acceptErrors) return;
    if (phase != BroadcastPhase.show && phase != BroadcastPhase.starting) {
      return;
    }
    // media_kit forwards non-fatal mpv error logs during startup; only fail
    // when the stream really never starts playing (see PlaybackErrorGate).
    _errorGate.addError(
      err,
      isReady: () => player.state.position > Duration.zero,
      isBuffering: () => player.state.buffering,
    );
  }

  void _onPlaybackFailure(String err) {
    if (_disposed || !_acceptErrors || _errorRun != _runId) return;
    if (phase != BroadcastPhase.show && phase != BroadcastPhase.starting) {
      return;
    }
    _playbackFailure = true;
    _fail(err, _errorRun);
  }

  void _markPlaybackStarted() {
    if (_disposed) return;
    final recovering = _playbackFailure &&
        phase == BroadcastPhase.signalLost &&
        _errorRun == _runId;
    if (!_acceptErrors && !recovering) return;
    _errorGate.markStarted();
    if (!recovering) return;
    // The startup error was a false alarm: the stream just needed longer to
    // start (common on mobile). Cancel the pending "jump to next show" and
    // resume the current broadcast instead of losing the signal.
    _failCancelled = true;
    _playbackFailure = false;
    _failures = 0;
    _acceptErrors = true;
    message = '';
    phase = _ad == null ? BroadcastPhase.show : BroadcastPhase.ads;
    notifyListeners();
    if (_activeEndMs > 0) {
      _scheduleWake(DateTime.fromMillisecondsSinceEpoch(_activeEndMs), _runId);
    }
  }

  void _onDuration(Duration d) {
    if (_learned || d.inSeconds < 5) return;
    final inShow = _show != null &&
        _ad == null &&
        (phase == BroadcastPhase.show || phase == BroadcastPhase.starting);
    if (inShow) {
      _learned = true;
      final sec = d.inSeconds;
      final show = _show!;
      if (_episode != null) {
        _episode!.durationSec = sec;
        show.knownDurationSec = show.knownDurationSec == 0
            ? sec
            : ((show.knownDurationSec * 3 + sec) / 4).round();
      } else {
        show.knownDurationSec = sec;
      }
      store.touch(channel);
      // The real duration can change the slot end (90% / 10 min rule / shorter
      // than slot), so re-align the transition timer with the schedule.
      final np = Scheduler.at(channel, session, DateTime.now());
      final sameAir = np.kind == SlotKind.show &&
          identical(np.show, _show) &&
          (_episode == null ||
              np.episode == null ||
              identical(np.episode, _episode));
      if (sameAir) {
        _episode = np.episode;
        _activeEndMs = np.slotEnd.millisecondsSinceEpoch;
        _scheduleWake(np.slotEnd, _runId);
      } else {
        // The corrected schedule already moved past this airing.
        _begin();
      }
      notifyListeners();
    } else if (phase == BroadcastPhase.ads && _ad != null) {
      _learned = true;
      _ad!.durationSec = d.inSeconds;
      store.touch(channel);
      final np = Scheduler.at(channel, session, DateTime.now());
      if (np.kind == SlotKind.ads && identical(np.ad, _ad)) {
        _activeEndMs = np.slotEnd.millisecondsSinceEpoch;
        _scheduleWake(np.slotEnd, _runId);
      } else {
        _begin();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _runId++;
    _wakeTimer?.cancel();
    _errorGate.dispose();
    for (final s in _subs) {
      s.cancel();
    }
    super.dispose();
  }
}
