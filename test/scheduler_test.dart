import 'package:crtodi/yourtv/models.dart';
import 'package:crtodi/yourtv/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

ShowEntry show(String id, int minutes, {int known = 0, ShowMode? mode, List<EpisodeRef>? episodes}) =>
    ShowEntry(
      id: id,
      title: id,
      source: ShowSource(addonId: 'a', url: 'plugin://a/$id'),
      slotMinutes: minutes,
      knownDurationSec: known,
      mode: mode ?? ShowMode.single,
      episodes: episodes,
    );

Channel channel({List<ShowEntry>? shows}) => Channel(
      number: 1,
      name: 'T',
      shows: shows ?? [show('A', 30), show('B', 45), show('C', 60)],
      ads: [],
      adsEnabled: false,
    );

EpisodeRef ep(String title, int sec, {int season = 1, int episode = 1}) =>
    EpisodeRef(title: title, url: 'u/$title', durationSec: sec, season: season, episode: episode);

void main() {
  test('start index is random but reproducible and wraps around the list', () {
    final c = channel();
    expect(Scheduler.startIndexFor(42, 3), Scheduler.startIndexFor(42, 3));
    final s = BroadcastSession(seed: 1, startIndex: 2, anchorMs: 0);
    expect(Scheduler.showAt(c, s, 0)!.id, 'C');
    expect(Scheduler.showAt(c, s, 1)!.id, 'A');
    expect(Scheduler.showAt(c, s, 2)!.id, 'B');
  });

  test('shows run back to back from the wall-clock anchor', () {
    final c = channel();
    final anchor = DateTime(2026, 12, 15, 20, 0);
    final s = BroadcastSession(seed: 1, startIndex: 1, anchorMs: anchor.millisecondsSinceEpoch); // B, C, A...
    final t = Scheduler.timeline(c, s, anchor, horizon: const Duration(hours: 4));
    expect(t.map((e) => e.title).take(3).toList(), ['B', 'C', 'A']);
    expect(t[0].start, anchor);
    expect(t[0].end, anchor.add(const Duration(minutes: 45)));
    expect(t[1].start, t[0].end); // no gaps, no overlaps
    expect(t[2].start, t[1].end);
    expect(t[0].isCurrent, true);
  });

  test('opening later in the day finds the schedule already in progress', () {
    final c = channel();
    final anchor = DateTime(2026, 12, 15, 20, 0);
    final s = BroadcastSession(seed: 1, startIndex: 0, anchorMs: anchor.millisecondsSinceEpoch);
    final now = anchor.add(const Duration(minutes: 10));
    final t = Scheduler.timeline(c, s, now, horizon: const Duration(hours: 2));
    expect(t[0].title, 'A');
    expect(t[0].start, anchor); // real programme start, not "now"
    expect(t[0].isCurrent, true);
    final np = Scheduler.at(c, s, now);
    expect(np.kind, SlotKind.show);
    expect(np.show!.id, 'A');
    expect(np.offsetAt(now), const Duration(minutes: 10));
  });

  group('TV-style overrun rule (90% threshold, max 10 min overrun)', () {
    test('below 90% at slot end with >10min overrun is cut', () {
      // 30 min slot, 50 min episode = 60%, overrun 20 min > 10 min max -> cut
      final c = channel(shows: [show('A', 30, known: 50 * 60), show('B', 30)]);
      final anchor = DateTime(2026, 12, 15, 20, 0);
      final s = BroadcastSession(seed: 1, startIndex: 0, anchorMs: anchor.millisecondsSinceEpoch);
      final t = Scheduler.timeline(c, s, anchor, horizon: const Duration(hours: 2));
      expect(t[0].title, 'A');
      expect(t[0].end, anchor.add(const Duration(minutes: 30))); // cut at slot end
      expect(t[0].cut, true);
      expect(t[1].title, 'B');
      expect(t[1].start, anchor.add(const Duration(minutes: 30)));
    });

    test('within 10 min overrun finishes episode even if below 90%', () {
      // 35 min slot, 50 min episode = 70%, overrun 15 min > 10 min max -> cut at slot
      final c = channel(shows: [show('A', 35, known: 50 * 60), show('B', 30)]);
      final anchor = DateTime(2026, 12, 15, 20, 0);
      final s = BroadcastSession(seed: 1, startIndex: 0, anchorMs: anchor.millisecondsSinceEpoch);
      final t = Scheduler.timeline(c, s, anchor, horizon: const Duration(hours: 3));
      expect(t[0].end, anchor.add(const Duration(minutes: 35))); // cut at slot (15 min overrun > 10)
      expect(t[0].cut, true);
      expect(t[1].title, 'B');
      expect(t[1].start, anchor.add(const Duration(minutes: 35)));

      // 40 min slot, 50 min episode = 80%, overrun 10 min = exactly maxOverrunSec -> finishes
      c.shows[0].slotMinutes = 40;
      final t2 = Scheduler.timeline(c, s, anchor, horizon: const Duration(hours: 3));
      expect(t2[0].end, anchor.add(const Duration(minutes: 50))); // finishes full 50 min
      expect(t2[0].cut, false);
      expect(t2[1].start, anchor.add(const Duration(minutes: 50)));
    });

    test('at or above 90% the episode finishes', () {
      // 45 min slot, 50 min episode = 90%, overrun 5 min <= 10 min max -> finishes
      final c = channel(shows: [show('A', 45, known: 50 * 60), show('B', 30)]);
      final anchor = DateTime(2026, 12, 15, 20, 0);
      final s = BroadcastSession(seed: 1, startIndex: 0, anchorMs: anchor.millisecondsSinceEpoch);
      final t = Scheduler.timeline(c, s, anchor, horizon: const Duration(hours: 3));
      expect(t[0].end, anchor.add(const Duration(minutes: 50)));
      expect(t[0].cut, false);
      expect(t[1].start, anchor.add(const Duration(minutes: 50)));
    });

    test('a show shorter than its slot ends early and the next comes earlier', () {
      final c = channel(shows: [show('A', 60, known: 20 * 60), show('B', 30)]);
      final anchor = DateTime(2026, 12, 15, 20, 0);
      final s = BroadcastSession(seed: 1, startIndex: 0, anchorMs: anchor.millisecondsSinceEpoch);
      final t = Scheduler.timeline(c, s, anchor, horizon: const Duration(hours: 2));
      expect(t[0].end, anchor.add(const Duration(minutes: 20)));
      expect(t[1].start, anchor.add(const Duration(minutes: 20)));
    });

    test('ad breaks are counted in the schedule after a cut show', () {
      final c = channel(shows: [show('A', 30, known: 50 * 60), show('B', 30)]);
      c.adsEnabled = true;
      c.adBreakSec = 60;
      c.ads = [AdEntry(title: 'x', source: const ShowSource(addonId: '', url: 'u'), durationSec: 25)];
      final anchor = DateTime(2026, 12, 15, 20, 0);
      final s = BroadcastSession(seed: 1, startIndex: 0, anchorMs: anchor.millisecondsSinceEpoch);
      final t = Scheduler.timeline(c, s, anchor, horizon: const Duration(hours: 2));
      expect(t[0].title, 'A');
      expect(t[1].kind, SlotKind.ads);
      expect(t[1].start, anchor.add(const Duration(minutes: 30)));
      expect(t[1].length, const Duration(seconds: 75)); // 25*3 >= 60: last advert finishes
      expect(t[2].title, 'B');
      expect(t[2].start, anchor.add(const Duration(minutes: 31, seconds: 15)));
      final inAd = Scheduler.at(c, s, anchor.add(const Duration(minutes: 30, seconds: 30)));
      expect(inAd.kind, SlotKind.ads);
      expect(inAd.adIndex, 1);
      expect(inAd.nextStart, anchor.add(const Duration(minutes: 31, seconds: 15)));
    });
  });

  group('episodes and wall-clock progression', () {
    List<EpisodeRef> fiveEps() => [
          for (var i = 1; i <= 5; i++) ep('A-$i', 30 * 60, episode: i),
        ];

    test('opening a month later lands on the episode the clock says', () {
      final a = show('A', 30, mode: ShowMode.nextEpisode, episodes: [
        ep('A-1', 30 * 60, episode: 1),
        ep('A-2', 30 * 60, episode: 2),
        ep('A-3', 30 * 60, episode: 3),
      ]);
      final b = show('B', 45);
      final c = channel(shows: [a, b]);
      final anchor = DateTime(2026, 1, 1, 0, 0);
      final s = BroadcastSession(seed: 1, startIndex: 0, anchorMs: anchor.millisecondsSinceEpoch);
      // Cycle = 30 + 45 = 75 min. After 29 days + 25 min:
      // 41785 min = 557 cycles + 10 min into cycle 557 -> A, occurrence 557,
      // episode index 557 % 3 = 2, 10 minutes in.
      final now = anchor.add(const Duration(days: 29, minutes: 25));
      final np = Scheduler.at(c, s, now);
      expect(np.kind, SlotKind.show);
      expect(np.show!.id, 'A');
      expect(np.episodeIndex, 2);
      expect(np.episode!.title, 'A-3');
      expect(np.offsetAt(now), const Duration(minutes: 10));
    });

    test('when the series ends it wraps around from the beginning', () {
      final a = show('A', 30, mode: ShowMode.nextEpisode, episodes: fiveEps());
      final c = channel(shows: [a]);
      final anchor = DateTime(2026, 1, 1, 0, 0);
      final s = BroadcastSession(seed: 1, startIndex: 0, anchorMs: anchor.millisecondsSinceEpoch);
      final t = Scheduler.timeline(c, s, anchor, horizon: const Duration(hours: 4), maxSlots: 10);
      expect(t.map((e) => e.subtitle).take(7).toList(),
          ['A-1', 'A-2', 'A-3', 'A-4', 'A-5', 'A-1', 'A-2']);
    });

    test('specific start episode continues onwards (and wraps)', () {
      final a = show('A', 30, mode: ShowMode.nextEpisode, episodes: fiveEps())
        ..startEpisode = 3; // A-4
      final c = channel(shows: [a]);
      final anchor = DateTime(2026, 1, 1, 0, 0);
      final s = BroadcastSession(seed: 1, startIndex: 0, anchorMs: anchor.millisecondsSinceEpoch);
      a.episodeBaseMs = anchor.millisecondsSinceEpoch;
      final t = Scheduler.timeline(c, s, anchor, horizon: const Duration(hours: 4));
      expect(t.map((e) => e.subtitle).take(5).toList(),
          ['A-4', 'A-5', 'A-1', 'A-2', 'A-3']);
    });

    test('random start picks an episode once and then continues in order', () {
      final a = show('A', 30, mode: ShowMode.randomEpisode, episodes: fiveEps())
        ..randomStartPending = true;
      final c = channel(shows: [a]);
      final anchor = DateTime(2026, 1, 1, 0, 0);
      final s = BroadcastSession(seed: 7, startIndex: 0, anchorMs: anchor.millisecondsSinceEpoch);
      final start = Scheduler.effectiveStartEpisode(a, s.seed, 5);
      final t = Scheduler.timeline(c, s, anchor, horizon: const Duration(hours: 3));
      final titles = t.map((e) => e.subtitle).take(5).toList();
      expect(titles[0], 'A-${start + 1}');
      expect(titles[1], 'A-${(start + 1) % 5 + 1}');
      expect(titles[2], 'A-${(start + 2) % 5 + 1}');
    });

    test('a start-episode choice made mid-airing applies immediately and advances', () {
      final a = show('A', 30, mode: ShowMode.nextEpisode, episodes: fiveEps())
        ..startEpisode = 2; // A-3
      final c = channel(shows: [a]);
      final anchor = DateTime(2026, 1, 1, 0, 0);
      final s = BroadcastSession(seed: 1, startIndex: 0, anchorMs: anchor.millisecondsSinceEpoch);
      a.episodeBaseMs = anchor.add(const Duration(minutes: 10)).millisecondsSinceEpoch;
      final t = Scheduler.timeline(c, s, anchor, horizon: const Duration(hours: 2));
      expect(t.map((e) => e.subtitle).take(4).toList(),
          ['A-3', 'A-4', 'A-5', 'A-1']);
      final np = Scheduler.at(c, s, anchor.add(const Duration(minutes: 15)));
      expect(np.episode!.title, 'A-3');
    });

    test('random start resolved while an episode is airing does not repeat it', () {
      final a = show('A', 30, mode: ShowMode.randomEpisode, episodes: fiveEps())
        ..randomStartPending = true;
      final c = channel(shows: [a]);
      final anchor = DateTime(2026, 1, 1, 0, 0);
      final s = BroadcastSession(seed: 7, startIndex: 0, anchorMs: anchor.millisecondsSinceEpoch);
      final start = Scheduler.effectiveStartEpisode(a, s.seed, 5);
      // The add-on scan finishes five seconds after the airing has started.
      a
        ..startEpisode = start
        ..randomStartPending = false
        ..episodeBaseMs =
            anchor.add(const Duration(seconds: 5)).millisecondsSinceEpoch;
      final t = Scheduler.timeline(c, s, anchor, horizon: const Duration(hours: 3));
      final titles = t.map((e) => e.subtitle).take(3).toList();
      expect(titles[0], 'A-${start + 1}');
      expect(titles[1], 'A-${(start + 1) % 5 + 1}');
      expect(titles[2], 'A-${(start + 2) % 5 + 1}');
    });

    test('season range filters the episode list', () {
      final a = show('A', 30, mode: ShowMode.nextEpisode, episodes: [
        ep('S1E1', 1800, season: 1, episode: 1),
        ep('S1E2', 1800, season: 1, episode: 2),
        ep('S2E1', 1800, season: 2, episode: 1),
        ep('S2E2', 1800, season: 2, episode: 2),
        ep('S3E1', 1800, season: 3, episode: 1),
      ]);
      a.seasonFrom = 2;
      a.seasonTo = 3;
      expect(a.effectiveEpisodes.map((e) => e.title).toList(),
          ['S2E1', 'S2E2', 'S3E1']);
      final c = channel(shows: [a]);
      final anchor = DateTime(2026, 1, 1, 0, 0);
      final s = BroadcastSession(seed: 1, startIndex: 0, anchorMs: anchor.millisecondsSinceEpoch);
      final t = Scheduler.timeline(c, s, anchor, horizon: const Duration(hours: 3));
      expect(t.map((e) => e.subtitle).take(4).toList(),
          ['S2E1', 'S2E2', 'S3E1', 'S2E1']);
    });

    test('episode listed duration drives the schedule', () {
      final a = show('A', 30, mode: ShowMode.nextEpisode, episodes: [
        ep('A-1', 50 * 60, episode: 1),
        ep('A-2', 55 * 60, episode: 2),
      ]);
      final b = show('B', 30);
      final c = channel(shows: [a, b]);
      final anchor = DateTime(2026, 1, 1, 0, 0);
      final s = BroadcastSession(seed: 1, startIndex: 0, anchorMs: anchor.millisecondsSinceEpoch);
      final t = Scheduler.timeline(c, s, anchor, horizon: const Duration(hours: 3));
      expect(t[0].end, anchor.add(const Duration(minutes: 30))); // 30/50 = 60% -> cut
      expect(t[0].cut, true);
      expect(t[1].title, 'B');
    });
  });

  group('daily timetable (fixed per-show slots)', () {
    ShowEntry fixed(String id, int fromH, int fromM, int toH, int toM,
            {int slot = 30, List<EpisodeRef>? episodes, ShowMode? mode}) =>
        show(id, slot, mode: mode ?? (episodes != null ? ShowMode.nextEpisode : ShowMode.single), episodes: episodes)
          ..fixedStartMinute = fromH * 60 + fromM
          ..fixedEndMinute = toH * 60 + toM;

    test('fixed slots air at their real clock time with off-air gaps', () {
      final a = fixed('A', 20, 0, 21, 0);
      final b = fixed('B', 21, 0, 22, 0);
      final c = channel(shows: [a, b]);
      final anchor = DateTime(2026, 12, 15, 18, 0);
      final s = BroadcastSession(seed: 1, startIndex: 0, anchorMs: anchor.millisecondsSinceEpoch);
      final t = Scheduler.timeline(c, s, anchor, horizon: const Duration(hours: 6));
      expect(Scheduler.usesTimetable(c), true);
      expect(t.map((e) => e.title).toList(), ['', 'A', '', 'B', '', '']);
      expect(t[0].kind, SlotKind.offAir);
      expect(t[0].end, DateTime(2026, 12, 15, 20, 0));
      expect(t[1].start, DateTime(2026, 12, 15, 20, 0));
      expect(t[1].end, DateTime(2026, 12, 15, 20, 30));
      expect(t[2].kind, SlotKind.offAir);
      expect(t[2].start, DateTime(2026, 12, 15, 20, 30));
      expect(t[3].start, DateTime(2026, 12, 15, 21, 0));
    });

    test('a series in a daily slot advances one episode per day', () {
      final a = fixed('A', 20, 0, 21, 0, episodes: [
        ep('A-1', 30 * 60, episode: 1),
        ep('A-2', 30 * 60, episode: 2),
      ]);
      final c = channel(shows: [a]);
      final anchor = DateTime(2026, 12, 15, 18, 0);
      final s = BroadcastSession(seed: 1, startIndex: 0, anchorMs: anchor.millisecondsSinceEpoch);
      expect(Scheduler.at(c, s, DateTime(2026, 12, 15, 20, 10)).episode!.title, 'A-1');
      expect(Scheduler.at(c, s, DateTime(2026, 12, 16, 20, 10)).episode!.title, 'A-2');
      expect(Scheduler.at(c, s, DateTime(2026, 12, 17, 20, 10)).episode!.title, 'A-1');
    });

    test('an episode longer than its slot is cut at the slot end', () {
      final a = fixed('A', 20, 0, 20, 20, slot: 20, episodes: [
        ep('A-1', 30 * 60, episode: 1),
      ]);
      final b = fixed('B', 20, 20, 21, 0);
      final c = channel(shows: [a, b]);
      final anchor = DateTime(2026, 12, 15, 19, 0);
      final s = BroadcastSession(seed: 1, startIndex: 0, anchorMs: anchor.millisecondsSinceEpoch);
      final np = Scheduler.at(c, s, DateTime(2026, 12, 15, 20, 10));
      expect(np.kind, SlotKind.show);
      expect(np.show!.id, 'A');
      expect(np.cut, true);
      expect(np.slotEnd, DateTime(2026, 12, 15, 20, 20));
      expect(np.nextStart, DateTime(2026, 12, 15, 20, 20));
      final after = Scheduler.at(c, s, DateTime(2026, 12, 15, 20, 25));
      expect(after.show!.id, 'B');
    });

    test('a start-episode choice mid-slot applies in that slot and advances next day', () {
      final a = fixed('A', 20, 0, 21, 0, slot: 60, episodes: [
        ep('A-1', 30 * 60, episode: 1),
        ep('A-2', 30 * 60, episode: 2),
        ep('A-3', 30 * 60, episode: 3),
      ])..startEpisode = 1; // A-2
      final c = channel(shows: [a]);
      final anchor = DateTime(2026, 12, 15, 18, 0);
      final s = BroadcastSession(seed: 1, startIndex: 0, anchorMs: anchor.millisecondsSinceEpoch);
      // The choice is made ten minutes into today's slot.
      a.episodeBaseMs = DateTime(2026, 12, 15, 20, 10).millisecondsSinceEpoch;
      expect(Scheduler.at(c, s, DateTime(2026, 12, 15, 20, 15)).episode!.title, 'A-2');
      expect(Scheduler.at(c, s, DateTime(2026, 12, 16, 20, 5)).episode!.title, 'A-3');
      expect(Scheduler.at(c, s, DateTime(2026, 12, 17, 20, 5)).episode!.title, 'A-1');
    });

    test('skipBeforeMs jumps to the next slot (static until a future target)', () {
      final a = fixed('A', 20, 0, 21, 0);
      final b = fixed('B', 21, 0, 22, 0);
      final c = channel(shows: [a, b]);
      final anchor = DateTime(2026, 12, 15, 18, 0);
      final target = DateTime(2026, 12, 15, 21, 0);
      final s = BroadcastSession(
          seed: 1,
          startIndex: 0,
          anchorMs: anchor.millisecondsSinceEpoch,
          skipBeforeMs: target.millisecondsSinceEpoch);
      final now = DateTime(2026, 12, 15, 20, 30);
      final np = Scheduler.at(c, s, now);
      expect(np.kind, SlotKind.offAir);
      expect(np.slotEnd, target);
      expect(np.nextStart, target);
      final atTarget = Scheduler.at(c, s, target.add(const Duration(seconds: 5)));
      expect(atTarget.show!.id, 'B');
    });
  });

  group('start-from-episode marker', () {
    test('startUrl resolves to the matching episode index', () {
      final a = show('A', 0, mode: ShowMode.nextEpisode, episodes: [
        ep('A-1', 1800, episode: 1),
        ep('A-2', 1800, episode: 2),
        ep('A-3', 1800, episode: 3),
      ]);
      a.startUrl = 'u/A-2';
      final now = DateTime(2026, 12, 15, 20, 0).millisecondsSinceEpoch;
      expect(resolveShowStartUrl(a, nowMs: now), true);
      expect(a.startEpisode, 1);
      expect(a.startUrl, null);
      expect(a.episodeBaseMs, now);
      final c = channel(shows: [a]);
      final s = BroadcastSession(seed: 1, startIndex: 0, anchorMs: now);
      final t = Scheduler.timeline(c, s, DateTime.fromMillisecondsSinceEpoch(now),
          horizon: const Duration(hours: 2));
      expect(t.map((e) => e.subtitle).take(3).toList(), ['A-2', 'A-3', 'A-1']);
    });
  });

  group('transmission window', () {
    Channel windowed() => channel()
      ..windowEnabled = true
      ..startMinute = 20 * 60
      ..endMinute = 4 * 60;

    test('overnight window contains late evening and early morning', () {
      final c = windowed();
      expect(Scheduler.windowAt(c, DateTime(2026, 12, 15, 22, 0))!.inside, true);
      expect(Scheduler.windowAt(c, DateTime(2026, 12, 16, 3, 0))!.inside, true);
      final w = Scheduler.windowAt(c, DateTime(2026, 12, 16, 10, 0))!;
      expect(w.inside, false);
      expect(w.start, DateTime(2026, 12, 16, 20, 0));
    });

    test('off air before the window opens, then shows start at 20:00', () {
      final c = windowed();
      final anchor = DateTime(2026, 12, 15, 18, 0);
      final s = BroadcastSession(seed: 1, startIndex: 0, anchorMs: anchor.millisecondsSinceEpoch);
      final t = Scheduler.timeline(c, s, anchor, horizon: const Duration(hours: 4));
      expect(t[0].kind, SlotKind.offAir);
      expect(t[0].end, DateTime(2026, 12, 15, 20, 0));
      expect(t[1].kind, SlotKind.show);
      expect(t[1].start, DateTime(2026, 12, 15, 20, 0));
      final np = Scheduler.at(c, s, DateTime(2026, 12, 15, 19, 0));
      expect(np.kind, SlotKind.offAir);
      expect(np.slotEnd, DateTime(2026, 12, 15, 20, 0));
    });

    test('a show that overruns 04:00 finishes; the next one waits for tonight', () {
      final c = windowed();
      final anchor = DateTime(2026, 12, 16, 3, 40);
      final s = BroadcastSession(seed: 1, startIndex: 0, anchorMs: anchor.millisecondsSinceEpoch);
      // A (30 min) starts at 03:40: ends 04:10, after the window closed.
      final t = Scheduler.timeline(c, s, anchor, horizon: const Duration(hours: 24));
      expect(t[0].title, 'A');
      expect(t[0].end, DateTime(2026, 12, 16, 4, 10));
      expect(t[1].kind, SlotKind.offAir);
      expect(t[1].end, DateTime(2026, 12, 16, 20, 0));
      expect(t[2].title, 'B');
      expect(t[2].start, DateTime(2026, 12, 16, 20, 0));
    });

    test('weekday filter skips days that are not scheduled', () {
      final c = windowed()..weekdays = [1]; // Mondays only
      final w = Scheduler.windowAt(c, DateTime(2026, 12, 15, 12, 0))!; // Tuesday
      expect(w.start, DateTime(2026, 12, 21, 20, 0));
      expect(w.start.weekday, DateTime.monday);
    });
  });
}
