import 'dart:math';

import 'models.dart';

enum SlotKind { show, ads, offAir }

class ProgramSlot {
  final SlotKind kind;
  final String? showId;
  final String title;
  final String subtitle;
  final DateTime start;
  final DateTime end;
  final bool isCurrent;

  /// Episode airing in this slot (series), for synopsis lookup.
  final EpisodeRef? episode;

  /// Show this slot belongs to (series or single), for synopsis lookup.
  final ShowEntry? show;

  /// Index of the show in the stack cycle (0 = first show of the schedule).
  final int ordinal;

  /// True when the show was cut at the end of its reserved slot because it had
  /// aired less than 90% and would overrun by more than 10 minutes (TV-style
  /// overrun rule).
  final bool cut;

  const ProgramSlot({
    required this.kind,
    this.showId,
    required this.title,
    this.subtitle = '',
    required this.start,
    required this.end,
    this.isCurrent = false,
    this.ordinal = 0,
    this.cut = false,
    this.episode,
    this.show,
  });

  Duration get length => end.difference(start);
}

/// What is on air at a precise wall-clock instant.
class NowPlaying {
  final SlotKind kind;
  final int ordinal;

  /// Show airing (also filled while an advert of its break is on air).
  final ShowEntry? show;
  final EpisodeRef? episode;
  final int episodeIndex;
  final int episodeCount;
  final bool cut;

  final DateTime showStart;
  final DateTime showEnd;

  /// Contiguous piece on air now: the show itself, one advert, or off-air gap.
  final DateTime slotStart;
  final DateTime slotEnd;

  /// Adverts planned for the break after the show.
  final List<AdEntry> ads;

  /// Current advert when [kind] is [SlotKind.ads].
  final AdEntry? ad;
  final int adIndex; // 0-based inside [ads], -1 when not an advert
  final int adCount;

  /// Wall-clock start of the next show that follows this block.
  final DateTime nextStart;

  const NowPlaying({
    required this.kind,
    required this.ordinal,
    this.show,
    this.episode,
    this.episodeIndex = -1,
    this.episodeCount = 0,
    this.cut = false,
    required this.showStart,
    required this.showEnd,
    required this.slotStart,
    required this.slotEnd,
    this.ads = const [],
    this.ad,
    this.adIndex = -1,
    this.adCount = 0,
    required this.nextStart,
  });

  /// How far playback should be at [now] for the current piece.
  Duration offsetAt(DateTime now) {
    final ms = now.millisecondsSinceEpoch - slotStart.millisecondsSinceEpoch;
    return Duration(milliseconds: ms < 0 ? 0 : ms);
  }
}

class TransmissionWindow {
  final DateTime start;
  final DateTime end;
  final bool inside;
  const TransmissionWindow(this.start, this.end, this.inside);
}

class _Block {
  final bool offAir;
  final int ordinal;
  final ShowEntry? show;
  final EpisodeRef? episode;
  final int episodeIndex;
  final int episodeCount;
  final bool cut;
  final int startMs;
  final int showEndMs;
  final List<AdEntry> ads;
  final int adsEndMs;
  final int offEndMs;

  /// Wall-clock start of the next programme block (used by skip/failure to
  /// jump straight to the next thing that airs).
  final int nextStartMs;

  const _Block.offAir(this.startMs, this.offEndMs)
      : offAir = true,
        ordinal = 0,
        show = null,
        episode = null,
        episodeIndex = -1,
        episodeCount = 0,
        cut = false,
        showEndMs = 0,
        ads = const [],
        adsEndMs = 0,
        nextStartMs = 0;

  const _Block.show({
    required this.ordinal,
    required this.show,
    required this.episode,
    required this.episodeIndex,
    required this.episodeCount,
    required this.cut,
    required this.startMs,
    required this.showEndMs,
    required this.ads,
    required this.adsEndMs,
    required this.nextStartMs,
  })  : offAir = false,
        offEndMs = 0;
}

/// Pure scheduling logic (no Flutter, no I/O) so it can be unit tested.
///
/// The channel is a STACK of shows that runs forever from a wall-clock
/// [BroadcastSession.anchorMs]: shows run back to back in a pseudo-random
/// starting order, each followed by its deterministic advert break. Because
/// the whole schedule is derived from the anchor, opening the channel days or
/// months later lands exactly where the programming would be by now (which
/// episode, how deep into it, which show is next).
///
/// TV-style overrun rule: a show can reserve a slot ([ShowEntry.slotMinutes]).
/// When the reserved slot ends while the episode is still playing:
///   - if the episode would finish within ~10 minutes of the slot end, let it finish;
///   - if less than 90% of the episode has aired and it's longer than 10 min overrun, cut it;
///   - otherwise let it finish and push following shows back.
/// A show without a reserved slot simply plays its real duration.
class Scheduler {
  static const double overrunThreshold = 0.90;
  static const int maxOverrunSec = 600; // 10 minutes max overrun

  static int randomSeed() => Random().nextInt(0x7fffffff);

  /// Random but reproducible first show for a seed.
  static int startIndexFor(int seed, int showCount) =>
      showCount <= 0 ? 0 : Random(seed & 0x7fffffff).nextInt(showCount);

  static BroadcastSession newSession(Channel c,
      {int? seed, int? anchorMs, bool randomStart = true}) {
    final s = seed ?? randomSeed();
    final now = DateTime.now().millisecondsSinceEpoch;
    return BroadcastSession(
      seed: s,
      startIndex: randomStart ? startIndexFor(s, c.shows.length) : 0,
      anchorMs: anchorMs ?? now,
      updatedAt: now,
    );
  }

  /// Stack position [ordinal] (0 = first show of the session) wrapping around.
  static ShowEntry? showAt(Channel c, BroadcastSession s, int ordinal) {
    if (c.shows.isEmpty) return null;
    final n = c.shows.length;
    final si = ((s.startIndex % n) + (ordinal % n) + n) % n;
    return c.shows[si];
  }

  /// Deterministic ad selection for the break that follows show #[ordinal]:
  /// keeps adding adverts until the break length is reached (an advert is never
  /// cut).
  static List<AdEntry> planBreak(Channel c, int seed, int ordinal) {
    if (!c.adsEnabled || c.ads.isEmpty || c.adBreakSec <= 0) return const [];
    return _planAds(c, seed, ordinal, c.adBreakSec * 1000, allowOvershoot: true);
  }

  static List<AdEntry> _planAds(Channel c, int seed, int ordinal, int targetMs,
      {bool allowOvershoot = false}) {
    if (!c.adsEnabled || c.ads.isEmpty || targetMs <= 0) return const [];
    final rng = Random((seed * 7919 + ordinal * 104729) & 0x7fffffff);
    final out = <AdEntry>[];
    var total = 0;
    AdEntry? last;
    var guard = 0;
    while (total < targetMs && guard++ < 60) {
      var ad = c.ads[rng.nextInt(c.ads.length)];
      if (c.ads.length > 1 && identical(ad, last)) {
        ad = c.ads[(c.ads.indexOf(ad) + 1) % c.ads.length];
      }
      final d = ad.estimatedSec * 1000;
      if (!allowOvershoot && d > 0 && total + d > targetMs) break;
      out.add(ad);
      total += d;
      last = ad;
    }
    return out;
  }

  /// Fixed daily timetable (used when at least one show has an explicit
  /// "from HH:MM to HH:MM" slot).
  static bool usesTimetable(Channel c) => c.shows.any((s) => s.hasFixedSlot);

  static int fixedSlotLength(ShowEntry s) {
    var len = (s.fixedEndMinute - s.fixedStartMinute) % 1440;
    if (len <= 0) len = 1440;
    return len;
  }

  static bool _dayAllowed(Channel c, DateTime day) =>
      c.weekdays.isEmpty || c.weekdays.contains(day.weekday);

  /// The weekday filter belongs to the optional transmission window, so it
  /// only applies to the timetable when that window is enabled.
  static bool _timetableDayAllowed(Channel c, DateTime day) =>
      !c.windowEnabled || _dayAllowed(c, day);

  /// The window containing [t], or else the next one that opens after [t].
  static TransmissionWindow? windowAt(Channel c, DateTime t) {
    if (!c.windowEnabled) return null;
    var len = (c.endMinute - c.startMinute) % 1440;
    if (len <= 0) len = 1440;
    final base = DateTime(t.year, t.month, t.day);
    for (var d = -1; d <= 8; d++) {
      final day = DateTime(base.year, base.month, base.day + d);
      if (!_dayAllowed(c, day)) continue;
      final start = DateTime(day.year, day.month, day.day, 0, c.startMinute);
      final end = start.add(Duration(minutes: len));
      if (end.isAfter(t)) {
        return TransmissionWindow(start, end, !start.isAfter(t));
      }
    }
    return null;
  }

  /// True when the channel may start a new show at [t].
  static bool onAirAt(Channel c, BroadcastSession s, DateTime t) {
    if (!c.windowEnabled || s.ignoreWindow) return true;
    final w = windowAt(c, t);
    return w != null && w.inside;
  }

  /// Stable string hash (does not depend on VM hash randomisation).
  static int stableHash(String value) {
    var h = 0x811c9dc5;
    for (final code in value.codeUnits) {
      h ^= code;
      h = (h * 0x01000193) & 0x7fffffff;
    }
    return h;
  }

  /// First episode index inside the filtered episode list for [show].
  static int effectiveStartEpisode(ShowEntry show, int seed, int count) {
    if (count <= 0) return 0;
    if (show.mode == ShowMode.randomEpisode && show.randomStartPending) {
      final r = Random((seed * 31 + stableHash(show.id)) & 0x7fffffff);
      return r.nextInt(count);
    }
    final v = show.startEpisode % count;
    return v < 0 ? v + count : v;
  }

  /// Real running time of an airing, in milliseconds.
  static int realDurationMs(ShowEntry show, EpisodeRef? episode) {
    if (episode != null && episode.durationSec > 0) {
      return episode.durationSec * 1000;
    }
    return show.estimatedSec * 1000;
  }

  /// TV-style slot rule: returns how long the episode actually occupies the
  /// schedule (cut at the reserved slot, or finished and overrunning).
  /// Prefer finishing the episode if overrun is within maxOverrunSec.
  static int effectiveShowMs(ShowEntry show, int realMs) {
    if (show.slotMinutes <= 0) return realMs;
    final reserved = show.slotMinutes * 60000;
    if (realMs <= reserved) return realMs;
    final overrunMs = realMs - reserved;
    if (overrunMs <= maxOverrunSec * 1000) return realMs;
    final progress = reserved / realMs;
    return progress >= overrunThreshold ? realMs : reserved;
  }

  static int _nextShowStartMs(Channel c, BroadcastSession s, int afterMs) {
    if (c.windowEnabled && !s.ignoreWindow) {
      final w = windowAt(c, DateTime.fromMillisecondsSinceEpoch(afterMs));
      if (w != null && !w.inside) return w.start.millisecondsSinceEpoch;
    }
    return afterMs;
  }

  /// Walks the schedule block by block from [anchorMs]. Returning true from
  /// [visit] stops the walk. [hardStopMs] is an exclusive upper bound.
  static void _walk(Channel c, BroadcastSession s, int anchorMs, int hardStopMs,
      bool Function(_Block) visit) {
    if (c.shows.isEmpty) return;
    if (usesTimetable(c)) {
      _walkTimetable(c, s, anchorMs, hardStopMs, visit);
      return;
    }
    final n = c.shows.length;
    final seed = s.seed;
    final startIndex = ((s.startIndex % n) + n) % n;
    var t = anchorMs;
    var k = 0;
    final occ = List<int>.filled(n, 0);
    final baseOcc = List<int>.filled(n, 0);
    final baseSet = List<bool>.filled(n, false);
    var guard = 0;
    while (guard++ < 500000) {
      if (hardStopMs > 0 && t >= hardStopMs) return;
      if (c.windowEnabled && !s.ignoreWindow) {
        final w = windowAt(c, DateTime.fromMillisecondsSinceEpoch(t));
        if (w != null && !w.inside) {
          final endMs = w.start.millisecondsSinceEpoch;
          if (visit(_Block.offAir(t, endMs))) return;
          t = endMs;
          continue;
        }
      }
      final si = (startIndex + (k % n)) % n;
      final show = c.shows[si];
      final count = occ[si];
      occ[si] = count + 1;
      final list = show.effectiveEpisodes;
      // Episode and effective length for a given offset from the configured
      // start episode.
      ({EpisodeRef? ep, int index, int effMs, int realMs}) pick(int offset) {
        EpisodeRef? ep;
        var index = -1;
        if (show.mode != ShowMode.single && list.isNotEmpty) {
          final start = effectiveStartEpisode(show, seed, list.length);
          index = ((start + offset) % list.length + list.length) % list.length;
          ep = list[index];
        }
        final rawReal = realDurationMs(show, ep);
        final realMs = rawReal < 1000 ? 1000 : rawReal;
        final rawEff = effectiveShowMs(show, realMs);
        final effMs = rawEff < 1000 ? 1000 : rawEff;
        return (ep: ep, index: index, effMs: effMs, realMs: realMs);
      }

      var offset = count - (baseSet[si] ? baseOcc[si] : 0);
      var airing = pick(offset);
      // Start counting from the episode choice at the first airing that is
      // still on air when [episodeBaseMs] arrives (or begins later). Checking
      // the airing's end rather than its start means a choice made while an
      // episode is already playing takes effect immediately instead of
      // repeating that episode on the next cycle.
      if (show.episodeBaseMs > 0 &&
          !baseSet[si] &&
          t + airing.effMs > show.episodeBaseMs) {
        baseSet[si] = true;
        baseOcc[si] = count;
        offset = 0;
        airing = pick(0);
      }
      final ep = airing.ep;
      final epIdx = airing.index;
      final realMs = airing.realMs;
      final effMs = airing.effMs;
      final showEnd = t + effMs;
      final ads = planBreak(c, seed, k);
      var adsMs = 0;
      for (final a in ads) {
        adsMs += a.estimatedSec * 1000;
      }
      final adsEnd = showEnd + adsMs;
      final block = _Block.show(
        ordinal: k,
        show: show,
        episode: ep,
        episodeIndex: epIdx,
        episodeCount: list.length,
        cut: effMs < realMs,
        startMs: t,
        showEndMs: showEnd,
        ads: ads,
        adsEndMs: adsEnd,
        nextStartMs: _nextShowStartMs(c, s, adsEnd),
      );
      if (visit(block)) return;
      t = block.adsEndMs;
      k++;
    }
  }

  /// First scheduled daily slot start strictly after [afterMs] (used as the
  /// out-point of a timetable show when skipping or after a playback error).
  static int _nextTimetableStart(
      Channel c, List<ShowEntry> fixed, int afterMs, int slotEndMs) {
    final after = DateTime.fromMillisecondsSinceEpoch(afterMs);
    final base = DateTime(after.year, after.month, after.day);
    for (var d = 0; d <= 9; d++) {
      final day = DateTime(base.year, base.month, base.day + d);
      if (!_timetableDayAllowed(c, day)) continue;
      var best = -1;
      for (final sh in fixed) {
        final ms = day.millisecondsSinceEpoch + sh.fixedStartMinute * 60000;
        if (ms > afterMs && (best < 0 || ms < best)) best = ms;
      }
      if (best >= 0) return best < slotEndMs ? slotEndMs : best;
    }
    return slotEndMs;
  }

  /// Explicit per-show daily slots: each show airs inside its own
  /// [fixedStartMinute, fixedEndMinute) window every day. Gaps between slots
  /// are off-air (static); when an episode is shorter than its slot the rest
  /// is filled with adverts (if available), otherwise off-air. Slots are hard
  /// boundaries (a longer episode is cut at the end of its window).
  static void _walkTimetable(Channel c, BroadcastSession s, int anchorMs,
      int hardStopMs, bool Function(_Block) visit) {
    final fixed = <ShowEntry>[
      for (final sh in c.shows)
        if (sh.hasFixedSlot) sh
    ]..sort((a, b) => a.fixedStartMinute.compareTo(b.fixedStartMinute));
    if (fixed.isEmpty) return;
    final n = c.shows.length;
    final seed = s.seed;
    final occ = List<int>.filled(n, 0);
    final baseOcc = List<int>.filled(n, 0);
    final baseSet = List<bool>.filled(n, false);
    final stopMs = hardStopMs > 0 ? hardStopMs : anchorMs + 1;
    final anchorDay = DateTime.fromMillisecondsSinceEpoch(anchorMs);
    final stopDay = DateTime.fromMillisecondsSinceEpoch(stopMs);
    var day = DateTime(anchorDay.year, anchorDay.month, anchorDay.day - 2);
    final lastDay = DateTime(stopDay.year, stopDay.month, stopDay.day + 2);
    // A manual skip / failed playback skips timetable slots up to this floor
    // (fixed daily slots cannot be shifted by moving the session anchor).
    final floor = s.skipBeforeMs > anchorMs ? s.skipBeforeMs : anchorMs;
    var cursor = floor;
    var ordinal = 0;
    var guard = 0;
    bool emitOffAir(int fromMs, int toMs) {
      if (toMs <= fromMs) return false;
      if (fromMs >= stopMs) return true;
      final end = toMs > stopMs ? stopMs : toMs;
      if (fromMs >= anchorMs || end > anchorMs) {
        if (visit(_Block.offAir(fromMs, end))) return true;
      }
      return false;
    }

    while (!day.isAfter(lastDay) && guard++ < 20000) {
      if (!_timetableDayAllowed(c, day)) {
        day = DateTime(day.year, day.month, day.day + 1);
        continue;
      }
      final dayStart = day.millisecondsSinceEpoch;
      // A show whose window wraps past midnight belongs to this day.
      for (final show in fixed) {
        final len = fixedSlotLength(show);
        final slotStart = dayStart + show.fixedStartMinute * 60000;
        final slotEnd = slotStart + len * 60000;
        if (slotEnd <= cursor) continue;
        if (slotStart >= stopMs) break;
        if (slotEnd <= floor) continue;
        final startMs = slotStart < cursor ? cursor : slotStart;
        if (startMs >= stopMs) break;
        if (emitOffAir(cursor, startMs)) return;
        cursor = startMs > cursor ? startMs : cursor;
        final si = c.shows.indexOf(show);
        if (si < 0) continue;
        final count = occ[si];
        occ[si] = count + 1;
        final list = show.effectiveEpisodes;
        final airingLen = slotEnd - cursor;
        ({EpisodeRef? ep, int index, int effMs, int realMs}) pick(int offset) {
          EpisodeRef? ep;
          var index = -1;
          if (show.mode != ShowMode.single && list.isNotEmpty) {
            final start = effectiveStartEpisode(show, seed, list.length);
            index = ((start + offset) % list.length + list.length) % list.length;
            ep = list[index];
          }
          final rawReal = realDurationMs(show, ep);
          final realMs = rawReal < 1000 ? 1000 : rawReal;
          // Timetable slots are hard boundaries: longer episodes are cut.
          final effMs = realMs > airingLen ? airingLen : realMs;
          return (ep: ep, index: index, effMs: effMs, realMs: realMs);
        }

        var offset = count - (baseSet[si] ? baseOcc[si] : 0);
        var airing = pick(offset);
        // Same wall-clock baseline as the stack schedule: the chosen episode
        // starts from the airing still on air at [episodeBaseMs] (or next).
        if (show.episodeBaseMs > 0 &&
            !baseSet[si] &&
            cursor + airing.effMs > show.episodeBaseMs) {
          baseSet[si] = true;
          baseOcc[si] = count;
          offset = 0;
          airing = pick(0);
        }
        final ep = airing.ep;
        final epIdx = airing.index;
        final realMs = airing.realMs;
        final effMs = airing.effMs;
        final cut = realMs > airingLen;
        final showEnd = cursor + effMs;
        final gap = slotEnd - showEnd;
        final ads = gap > 0 && c.adsEnabled
            ? _planAds(c, seed, ordinal, gap, allowOvershoot: false)
            : const <AdEntry>[];
        var adsMs = 0;
        for (final a in ads) {
          adsMs += a.estimatedSec * 1000;
        }
        final block = _Block.show(
          ordinal: ordinal,
          show: show,
          episode: ep,
          episodeIndex: epIdx,
          episodeCount: list.length,
          cut: cut,
          startMs: cursor,
          showEndMs: showEnd,
          ads: ads,
          adsEndMs: showEnd + adsMs,
          nextStartMs:
              _nextTimetableStart(c, fixed, cursor + 1, slotEnd),
        );
        if (visit(block)) return;
        if (block.adsEndMs < slotEnd) {
          if (emitOffAir(block.adsEndMs, slotEnd)) return;
        }
        cursor = slotEnd;
        ordinal++;
      }
      day = DateTime(day.year, day.month, day.day + 1);
    }
    // Tail off-air until the requested bound.
    if (cursor < stopMs) {
      emitOffAir(cursor, stopMs);
    }
  }

  /// Normalised simulation anchor: a session without an anchor (legacy/tests)
  /// or with an anchor in the future starts its schedule at [nowMs].
  static int _anchorFor(BroadcastSession s, int nowMs) {
    final a = s.anchorMs;
    if (a <= 0 || a > nowMs) return nowMs;
    return a;
  }

  /// Manual skip / failed playback in a timetable channel jumps to the next
  /// fixed slot: stay on static until that real clock time.
  static NowPlaying _timetableSkipGap(BroadcastSession s, int nowMs) {
    final anchor = _anchorFor(s, nowMs);
    final floor = s.skipBeforeMs > anchor ? s.skipBeforeMs : nowMs;
    return NowPlaying(
      kind: SlotKind.offAir,
      ordinal: 0,
      showStart: DateTime.fromMillisecondsSinceEpoch(nowMs),
      showEnd: DateTime.fromMillisecondsSinceEpoch(floor),
      slotStart: DateTime.fromMillisecondsSinceEpoch(nowMs),
      slotEnd: DateTime.fromMillisecondsSinceEpoch(floor),
      nextStart: DateTime.fromMillisecondsSinceEpoch(floor),
    );
  }

  /// Full picture of what is on air at [now] (show, advert or off-air gap).
  static NowPlaying at(Channel c, BroadcastSession s, DateTime now) {
    final nowMs = now.millisecondsSinceEpoch;
    final anchor = _anchorFor(s, nowMs);
    if (usesTimetable(c) && s.skipBeforeMs > nowMs) {
      return _timetableSkipGap(s, nowMs);
    }
    NowPlaying? found;
    _walk(c, s, anchor, nowMs + 1, (b) {
      if (b.offAir) {
        if (nowMs >= b.startMs && nowMs < b.offEndMs) {
          found = NowPlaying(
            kind: SlotKind.offAir,
            ordinal: 0,
            showStart: DateTime.fromMillisecondsSinceEpoch(b.startMs),
            showEnd: DateTime.fromMillisecondsSinceEpoch(b.offEndMs),
            slotStart: DateTime.fromMillisecondsSinceEpoch(b.startMs),
            slotEnd: DateTime.fromMillisecondsSinceEpoch(b.offEndMs),
            nextStart: DateTime.fromMillisecondsSinceEpoch(b.offEndMs),
          );
          return true;
        }
        return false;
      }
      final nextStartMs = b.nextStartMs > 0 ? b.nextStartMs : b.adsEndMs;
      final nextStart = DateTime.fromMillisecondsSinceEpoch(nextStartMs);
      if (nowMs >= b.startMs && nowMs < b.showEndMs && b.show != null) {
        found = NowPlaying(
          kind: SlotKind.show,
          ordinal: b.ordinal,
          show: b.show,
          episode: b.episode,
          episodeIndex: b.episodeIndex,
          episodeCount: b.episodeCount,
          cut: b.cut,
          showStart: DateTime.fromMillisecondsSinceEpoch(b.startMs),
          showEnd: DateTime.fromMillisecondsSinceEpoch(b.showEndMs),
          slotStart: DateTime.fromMillisecondsSinceEpoch(b.startMs),
          slotEnd: DateTime.fromMillisecondsSinceEpoch(b.showEndMs),
          ads: b.ads,
          adCount: b.ads.length,
          nextStart: nextStart,
        );
        return true;
      }
      if (b.ads.isNotEmpty && nowMs >= b.showEndMs && nowMs < b.adsEndMs) {
        var cursor = b.showEndMs;
        for (var i = 0; i < b.ads.length; i++) {
          final d = b.ads[i].estimatedSec * 1000;
          final end = cursor + d;
          if (nowMs >= cursor && nowMs < end) {
            found = NowPlaying(
              kind: SlotKind.ads,
              ordinal: b.ordinal,
              show: b.show,
              episode: b.episode,
              episodeIndex: b.episodeIndex,
              episodeCount: b.episodeCount,
              cut: b.cut,
              showStart: DateTime.fromMillisecondsSinceEpoch(b.startMs),
              showEnd: DateTime.fromMillisecondsSinceEpoch(b.showEndMs),
              slotStart: DateTime.fromMillisecondsSinceEpoch(cursor),
              slotEnd: DateTime.fromMillisecondsSinceEpoch(end),
              ads: b.ads,
              ad: b.ads[i],
              adIndex: i,
              adCount: b.ads.length,
              nextStart: nextStart,
            );
            return true;
          }
          cursor = end;
        }
      }
      return false;
    });
    if (found != null) return found!;
    // Should never happen (blocks tile time forever); safe fallback.
    return NowPlaying(
      kind: SlotKind.offAir,
      ordinal: 0,
      showStart: now,
      showEnd: now.add(const Duration(seconds: 1)),
      slotStart: now,
      slotEnd: now.add(const Duration(seconds: 1)),
      nextStart: now.add(const Duration(seconds: 1)),
    );
  }

  /// The programme guide from [now] up to [horizon].
  static List<ProgramSlot> timeline(
    Channel c,
    BroadcastSession s,
    DateTime now, {
    Duration horizon = const Duration(hours: 12),
    int maxSlots = 60,
    bool watching = false,
  }) {
    final slots = <ProgramSlot>[];
    if (c.shows.isEmpty) return slots;
    final nowMs = now.millisecondsSinceEpoch;
    final limitMs = now.add(horizon).millisecondsSinceEpoch;
    final anchor = _anchorFor(s, nowMs);
    if (usesTimetable(c) && s.skipBeforeMs > nowMs) {
      final end = s.skipBeforeMs < limitMs ? s.skipBeforeMs : limitMs;
      slots.add(ProgramSlot(
        kind: SlotKind.offAir,
        title: '',
        start: now,
        end: DateTime.fromMillisecondsSinceEpoch(end),
        isCurrent: true,
      ));
    }
    _walk(c, s, anchor, limitMs + 1, (b) {
      if (b.offAir) {
        if (b.offEndMs > nowMs && b.startMs < limitMs) {
          slots.add(ProgramSlot(
            kind: SlotKind.offAir,
            title: '',
            start: DateTime.fromMillisecondsSinceEpoch(b.startMs),
            end: DateTime.fromMillisecondsSinceEpoch(b.offEndMs),
            isCurrent: nowMs >= b.startMs && nowMs < b.offEndMs,
          ));
        }
        return slots.length >= maxSlots;
      }
      final show = b.show;
      if (show == null) return slots.length >= maxSlots;
      if (b.showEndMs > nowMs && b.startMs < limitMs) {
        slots.add(ProgramSlot(
          kind: SlotKind.show,
          showId: show.id,
          title: show.title,
          subtitle: b.episode?.title ?? '',
          start: DateTime.fromMillisecondsSinceEpoch(b.startMs),
          end: DateTime.fromMillisecondsSinceEpoch(b.showEndMs),
          isCurrent: nowMs >= b.startMs && nowMs < b.showEndMs,
          ordinal: b.ordinal,
          cut: b.cut,
          episode: b.episode,
          show: show,
        ));
        if (slots.length >= maxSlots) return true;
      }
      if (b.ads.isNotEmpty &&
          b.adsEndMs > nowMs &&
          b.showEndMs < limitMs) {
        slots.add(ProgramSlot(
          kind: SlotKind.ads,
          title: '',
          start: DateTime.fromMillisecondsSinceEpoch(b.showEndMs),
          end: DateTime.fromMillisecondsSinceEpoch(b.adsEndMs),
          isCurrent: nowMs >= b.showEndMs && nowMs < b.adsEndMs,
          ordinal: b.ordinal,
        ));
        if (slots.length >= maxSlots) return true;
      }
      return slots.length >= maxSlots;
    });
    return slots;
  }
}
