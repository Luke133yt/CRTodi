import 'package:crtodi/player/playback_error_gate.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('real playback progress dismisses a pending startup error', () async {
    final failures = <String>[];
    final gate = PlaybackErrorGate(
      onFailure: failures.add,
      grace: const Duration(milliseconds: 20),
    );

    gate.addError(
      'transient mpv diagnostic',
      isReady: () => false,
      isBuffering: () => false,
    );
    expect(failures, isEmpty);

    // Playback starts before the grace period expires.
    gate.addError(
      'another transient diagnostic',
      isReady: () => true,
      isBuffering: () => false,
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(failures, isEmpty);

    // Late diagnostics after playback started never interrupt playback.
    gate.addError(
      'late diagnostic',
      isReady: () => false,
      isBuffering: () => false,
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(failures, isEmpty);
    gate.dispose();
  });

  test('reports a real startup failure after the grace period', () async {
    final failures = <String>[];
    final gate = PlaybackErrorGate(
      onFailure: failures.add,
      grace: const Duration(milliseconds: 15),
    );

    gate.addError(
      'stream failed',
      isReady: () => false,
      isBuffering: () => false,
    );
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(failures, isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(failures, ['stream failed']);

    // Repeated errors for the same failed attempt do not spam failures.
    gate.addError(
      'stream failed again',
      isReady: () => false,
      isBuffering: () => false,
    );
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(failures, ['stream failed']);
    gate.dispose();
  });

  test('buffering extends the grace period a bounded number of times',
      () async {
    final failures = <String>[];
    final gate = PlaybackErrorGate(
      onFailure: failures.add,
      grace: const Duration(milliseconds: 15),
      maxBufferingChecks: 2,
    );

    gate.addError(
      'slow stream',
      isReady: () => false,
      isBuffering: () => true,
    );
    // Still within the extended grace period (3 * 15ms).
    await Future<void>.delayed(const Duration(milliseconds: 25));
    expect(failures, isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(failures, ['slow stream']);
    gate.dispose();
  });

  test('slow buffering stream recovers when progress finally starts', () async {
    final failures = <String>[];
    var ready = false;
    final gate = PlaybackErrorGate(
      onFailure: failures.add,
      grace: const Duration(milliseconds: 15),
      maxBufferingChecks: 3,
    );

    gate.addError(
      'slow stream',
      isReady: () => ready,
      isBuffering: () => true,
    );
    await Future<void>.delayed(const Duration(milliseconds: 25));
    ready = true;
    gate.checkPending(isReady: () => ready, isBuffering: () => true);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(failures, isEmpty);
    gate.dispose();
  });

  test('reset and dispose cancel a pending failure', () async {
    final failures = <String>[];
    final gate = PlaybackErrorGate(
      onFailure: failures.add,
      grace: const Duration(milliseconds: 15),
    );

    gate.addError(
      'old stream',
      isReady: () => false,
      isBuffering: () => false,
    );
    gate.reset();
    expect(gate.hasPendingError, false);
    await Future<void>.delayed(const Duration(milliseconds: 35));
    expect(failures, isEmpty);

    gate.addError(
      'old stream',
      isReady: () => false,
      isBuffering: () => false,
    );
    gate.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 35));
    expect(failures, isEmpty);
  });
}
