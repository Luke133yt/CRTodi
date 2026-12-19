import 'dart:async';

/// Debounces media_kit error events until real playback progress proves that
/// a stream started.
///
/// media_kit forwards non-fatal mpv error-level logs (network probes, codec
/// and renderer diagnostics) to `Player.stream.error` while a stream is
/// opening, and sets `Player.state.playing` optimistically as soon as
/// `Player.open` is called. Neither is proof that playback failed or started:
/// only actual playback progress is. A reported error is held until playback
/// has made no progress for [grace], with extra periods tolerated while the
/// player is still buffering so slow mobile connections do not show a false
/// error before playback starts.
class PlaybackErrorGate {
  PlaybackErrorGate({
    required this.onFailure,
    this.grace = const Duration(seconds: 15),
    this.maxBufferingChecks = 4,
  })  : assert(grace > Duration.zero),
        assert(maxBufferingChecks >= 0);

  /// Called once an error is considered a real playback failure.
  final void Function(String error) onFailure;

  /// How long to wait for playback progress after an error.
  final Duration grace;

  /// Extra grace periods tolerated while the player reports buffering.
  final int maxBufferingChecks;

  Timer? _timer;
  String? _pending;
  bool _started = false;
  bool _failed = false;
  int _checks = 0;

  bool get hasPendingError => _pending != null;

  /// Marks real playback progress and dismisses any pending error.
  void markStarted() {
    _started = true;
    _failed = false;
    _pending = null;
    _checks = 0;
    _cancelTimer();
  }

  /// Starts a new playback attempt (cancels timers and clears state).
  void reset() {
    _started = false;
    _failed = false;
    _pending = null;
    _checks = 0;
    _cancelTimer();
  }

  void dispose() {
    _pending = null;
    _cancelTimer();
  }

  /// Feeds an error from `Player.stream.error`.
  ///
  /// Once [markStarted] was called, or [isReady] reports progress, errors are
  /// ignored. Otherwise the failure is reported after [grace] unless
  /// [isBuffering] lets it wait for more periods (bounded by
  /// [maxBufferingChecks]).
  void addError(
    String error, {
    required bool Function() isReady,
    required bool Function() isBuffering,
  }) {
    if (error.isEmpty || _failed) return;
    if (_started || isReady()) {
      markStarted();
      return;
    }
    _pending = error;
    _schedule(isReady: isReady, isBuffering: isBuffering);
  }

  /// Schedules a check for a pending error, e.g. after an async open finishes.
  void checkPending({
    required bool Function() isReady,
    required bool Function() isBuffering,
  }) {
    if (_pending != null) {
      _schedule(isReady: isReady, isBuffering: isBuffering);
    }
  }

  void _schedule({
    required bool Function() isReady,
    required bool Function() isBuffering,
  }) {
    if (_timer?.isActive ?? false) return;
    _timer = Timer(grace, () {
      _timer = null;
      if (_started || _failed || _pending == null) return;
      if (isReady()) {
        markStarted();
        return;
      }
      if (isBuffering() && _checks < maxBufferingChecks) {
        _checks++;
        _schedule(isReady: isReady, isBuffering: isBuffering);
        return;
      }
      final error = _pending!;
      _pending = null;
      _failed = true;
      onFailure(error);
    });
  }

  void _cancelTimer() {
    _timer?.cancel();
    _timer = null;
  }
}
