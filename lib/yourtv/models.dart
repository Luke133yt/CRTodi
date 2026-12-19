import 'package:uuid/uuid.dart';

import '../addons/text_clean.dart';

const _uuid = Uuid();
String newId() => _uuid.v4().substring(0, 8);

/// Where a show (or an advert) comes from. Chosen by hand in the editor.
class ShowSource {
  /// Kodi add-on id; empty for a direct URL or a local file.
  final String addonId;

  /// plugin:// URL, http(s) URL or file path.
  final String url;

  /// A folder is treated as a series (its episodes are scanned).
  final bool isFolder;

  const ShowSource({required this.addonId, required this.url, this.isFolder = false});

  bool get isAddon => addonId.isNotEmpty;

  factory ShowSource.fromJson(Map<String, dynamic> j) => ShowSource(
        addonId: (j['addonId'] as String?) ?? '',
        url: (j['url'] as String?) ?? '',
        isFolder: (j['isFolder'] as bool?) ?? false,
      );

  Map<String, dynamic> toJson() =>
      {'addonId': addonId, 'url': url, 'isFolder': isFolder};
}

enum ShowMode { single, nextEpisode, randomEpisode }

class EpisodeRef {
  final String title;
  final String url;
  int durationSec;

  /// Season / episode numbers from the add-on listing (0 = unknown).
  final int season;
  final int episode;

  /// Episode synopsis (from TMDB or typed by the user).
  String overview;

  EpisodeRef({
    required String title,
    required this.url,
    this.durationSec = 0,
    this.season = 0,
    this.episode = 0,
    String overview = '',
  })  : title = cleanKodiText(title),
        overview = cleanKodiText(overview);

  factory EpisodeRef.fromJson(Map<String, dynamic> j) => EpisodeRef(
        title: (j['title'] as String?) ?? '',
        url: j['url'] as String,
        durationSec: (j['durationSec'] as num?)?.toInt() ?? 0,
        season: (j['season'] as num?)?.toInt() ?? 0,
        episode: (j['episode'] as num?)?.toInt() ?? 0,
        overview: (j['overview'] as String?) ?? '',
      );

  Map<String, dynamic> toJson() => {
        'title': title,
        'url': url,
        'durationSec': durationSec,
        'season': season,
        'episode': episode,
        'overview': overview,
      };
}

class ShowEntry {
  final String id;
  String title;
  String? art;
  ShowSource source;
  ShowMode mode;

  /// Planned / reserved slot length in minutes; 0 = automatic (real length).
  /// When a reserved slot is shorter than the real episode, the episode is cut
  /// at the end of the slot only if it has aired less than 90% and would
  /// overrun the slot by more than 10 minutes; otherwise it finishes and the
  /// next show moves back.
  int slotMinutes;

  /// Learned from playback (seconds), 0 = not known yet.
  int knownDurationSec;

  /// Episodes found in the source folder (series modes).
  List<EpisodeRef> episodes;
  int episodeCursor; // legacy, kept for backwards compatibility

  /// 0-based index (inside the filtered episode list) of the first episode
  /// to play. Subsequent airings continue in order and wrap around.
  int startEpisode;

  /// Wall-clock epoch (ms) from which [startEpisode] counts as "episode 0".
  /// 0 = from the start of the schedule.
  int episodeBaseMs;

  /// Season range filter (inclusive). 0 = unbounded.
  int seasonFrom;
  int seasonTo;

  /// randomEpisode mode: pick a random [startEpisode] once (when episodes are
  /// known) and then continue in order from there.
  bool randomStartPending;

  /// Show synopsis (typed by the user or fetched from TMDB).
  String synopsis;

  /// When adding a series from a single episode, the episode URL to start at:
  /// resolved to [startEpisode] once the episodes have been scanned.
  String? startUrl;

  /// TMDB match for synopsis / episode overviews.
  int? tmdbId;
  String tmdbType; // 'tv' or 'movie'

  /// Optional fixed daily slot (minutes after midnight), -1 = not fixed.
  /// When any show on a channel has a fixed slot the channel runs a daily
  /// timetable instead of the continuous stack.
  int fixedStartMinute;
  int fixedEndMinute;

  ShowEntry({
    String? id,
    required String title,
    this.art,
    required this.source,
    this.mode = ShowMode.single,
    this.slotMinutes = 0,
    this.knownDurationSec = 0,
    List<EpisodeRef>? episodes,
    this.episodeCursor = 0,
    this.startEpisode = 0,
    this.episodeBaseMs = 0,
    this.seasonFrom = 0,
    this.seasonTo = 0,
    this.randomStartPending = false,
    String synopsis = '',
    this.startUrl,
    this.tmdbId,
    this.tmdbType = 'tv',
    this.fixedStartMinute = -1,
    this.fixedEndMinute = -1,
  })  : id = id ?? newId(),
        title = cleanKodiText(title),
        synopsis = cleanKodiText(synopsis),
        episodes = episodes ?? [];

  bool get hasFixedSlot => fixedStartMinute >= 0 && fixedEndMinute >= 0;

  /// Episodes allowed by the season range, in listing order.
  List<EpisodeRef> get effectiveEpisodes {
    final from = seasonFrom;
    final to = seasonTo;
    if (from <= 0 && to <= 0) return episodes;
    final haveSeasons = episodes.any((e) => e.season > 0);
    if (!haveSeasons) return episodes;
    final lo = from > 0 ? from : 1;
    final hi = to > 0 ? to : 9999;
    final out = <EpisodeRef>[];
    for (final e in episodes) {
      if (e.season >= lo && e.season <= hi) out.add(e);
    }
    return out;
  }

  /// Best guess of the running time, in seconds.
  int get estimatedSec {
    if (knownDurationSec > 0) return knownDurationSec;
    if (slotMinutes > 0) return slotMinutes * 60;
    return mode == ShowMode.single ? 45 * 60 : 25 * 60;
  }

  factory ShowEntry.fromJson(Map<String, dynamic> j) {
    final mode = ShowMode.values.firstWhere((m) => m.name == j['mode'],
        orElse: () => ShowMode.single);
    final hasPending = j.containsKey('randomStartPending');
    return ShowEntry(
      id: j['id'] as String?,
      title: (j['title'] as String?) ?? '',
      art: j['art'] as String?,
      source: ShowSource.fromJson(Map<String, dynamic>.from(j['source'] as Map)),
      mode: mode,
      slotMinutes: (j['slotMinutes'] as num?)?.toInt() ?? 0,
      knownDurationSec: (j['knownDurationSec'] as num?)?.toInt() ?? 0,
      episodes: [
        for (final e in (j['episodes'] as List? ?? const []))
          EpisodeRef.fromJson(Map<String, dynamic>.from(e as Map))
      ],
      episodeCursor: (j['episodeCursor'] as num?)?.toInt() ?? 0,
      startEpisode: (j['startEpisode'] as num?)?.toInt() ?? 0,
      episodeBaseMs: (j['episodeBaseMs'] as num?)?.toInt() ?? 0,
      seasonFrom: (j['seasonFrom'] as num?)?.toInt() ?? 0,
      seasonTo: (j['seasonTo'] as num?)?.toInt() ?? 0,
      randomStartPending: hasPending
          ? (j['randomStartPending'] as bool?) ?? false
          : mode == ShowMode.randomEpisode,
      synopsis: (j['synopsis'] as String?) ?? '',
      startUrl: j['startUrl'] as String?,
      tmdbId: (j['tmdbId'] as num?)?.toInt(),
      tmdbType: (j['tmdbType'] as String?) ?? (mode == ShowMode.single ? 'movie' : 'tv'),
      fixedStartMinute: (j['fixedStartMinute'] as num?)?.toInt() ?? -1,
      fixedEndMinute: (j['fixedEndMinute'] as num?)?.toInt() ?? -1,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'art': art,
        'source': source.toJson(),
        'mode': mode.name,
        'slotMinutes': slotMinutes,
        'knownDurationSec': knownDurationSec,
        'episodes': episodes.map((e) => e.toJson()).toList(),
        'episodeCursor': episodeCursor,
        'startEpisode': startEpisode,
        'episodeBaseMs': episodeBaseMs,
        'seasonFrom': seasonFrom,
        'seasonTo': seasonTo,
        'randomStartPending': randomStartPending,
        'synopsis': synopsis,
        'startUrl': startUrl,
        'tmdbId': tmdbId,
        'tmdbType': tmdbType,
        'fixedStartMinute': fixedStartMinute,
        'fixedEndMinute': fixedEndMinute,
      };
}

/// Resolves the "start from this episode URL" marker (set when a series was
/// added by picking one of its episodes) into [ShowEntry.startEpisode].
/// Returns true when the start episode was applied.
bool resolveShowStartUrl(ShowEntry show, {int? nowMs}) {
  final url = show.startUrl;
  if (url == null || url.isEmpty) return false;
  final list = show.effectiveEpisodes;
  final i = list.indexWhere((e) => e.url == url);
  if (i < 0) return false;
  show.startUrl = null;
  show.startEpisode = i;
  show.randomStartPending = false;
  show.episodeBaseMs = nowMs ?? DateTime.now().millisecondsSinceEpoch;
  return true;
}

class AdEntry {
  final String id;
  String title;
  ShowSource source;
  int durationSec; // 0 = unknown (30 s assumed until played once)

  AdEntry({String? id, required String title, required this.source, this.durationSec = 0})
      : id = id ?? newId(),
        title = cleanKodiText(title);

  int get estimatedSec => durationSec > 0 ? durationSec : 30;

  factory AdEntry.fromJson(Map<String, dynamic> j) => AdEntry(
        id: j['id'] as String?,
        title: (j['title'] as String?) ?? '',
        source: ShowSource.fromJson(Map<String, dynamic>.from(j['source'] as Map)),
        durationSec: (j['durationSec'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'source': source.toJson(),
        'durationSec': durationSec,
      };
}

class Channel {
  final String id;
  int number;
  String name;
  int color; // ARGB
  String? logoPath;
  List<ShowEntry> shows;
  List<AdEntry> ads;
  bool adsEnabled;
  int adBreakSec;

  /// Optional daily transmission window (e.g. 20:00 - 04:00).
  bool windowEnabled;
  int startMinute; // minutes after midnight
  int endMinute;
  List<int> weekdays; // 1 = Monday ... 7 = Sunday, empty = every day
  int updatedAt;

  /// Channel watermark (PNG / WebP / JPEG) drawn over the video.
  String? watermarkPath;
  double watermarkOpacity;
  double watermarkScale; // fraction of the screen width (0.05 - 0.5)
  String watermarkCorner; // tl, tr, bl, br

  /// Pinned by the viewer in YourTV / GuideTV.
  bool favorite;

  /// Mature content rating (shown as TV-MA, hidden with the profile option).
  bool mature;

  Channel({
    String? id,
    required this.number,
    required this.name,
    this.color = 0xFF4FE3C1,
    this.logoPath,
    List<ShowEntry>? shows,
    List<AdEntry>? ads,
    this.adsEnabled = true,
    this.adBreakSec = 120,
    this.windowEnabled = false,
    this.startMinute = 20 * 60,
    this.endMinute = 4 * 60,
    List<int>? weekdays,
    int? updatedAt,
    this.watermarkPath,
    this.watermarkOpacity = 0.7,
    this.watermarkScale = 0.14,
    this.watermarkCorner = 'tr',
    this.favorite = false,
    this.mature = false,
  })  : id = id ?? newId(),
        shows = shows ?? [],
        ads = ads ?? [],
        weekdays = weekdays ?? [],
        updatedAt = updatedAt ?? DateTime.now().millisecondsSinceEpoch;

  factory Channel.fromJson(Map<String, dynamic> j) => Channel(
        id: j['id'] as String?,
        number: (j['number'] as num?)?.toInt() ?? 1,
        name: (j['name'] as String?) ?? 'Channel',
        color: (j['color'] as num?)?.toInt() ?? 0xFF4FE3C1,
        logoPath: j['logoPath'] as String?,
        shows: [
          for (final s in (j['shows'] as List? ?? const []))
            ShowEntry.fromJson(Map<String, dynamic>.from(s as Map))
        ],
        ads: [
          for (final a in (j['ads'] as List? ?? const []))
            AdEntry.fromJson(Map<String, dynamic>.from(a as Map))
        ],
        adsEnabled: (j['adsEnabled'] as bool?) ?? true,
        adBreakSec: (j['adBreakSec'] as num?)?.toInt() ?? 120,
        windowEnabled: (j['windowEnabled'] as bool?) ?? false,
        startMinute: (j['startMinute'] as num?)?.toInt() ?? 20 * 60,
        endMinute: (j['endMinute'] as num?)?.toInt() ?? 4 * 60,
        weekdays: List<int>.from(j['weekdays'] ?? const []),
        updatedAt: (j['updatedAt'] as num?)?.toInt(),
        watermarkPath: j['watermarkPath'] as String?,
        watermarkOpacity: ((j['watermarkOpacity'] as num?) ?? 0.7).toDouble(),
        watermarkScale: ((j['watermarkScale'] as num?) ?? 0.14).toDouble(),
        watermarkCorner: (j['watermarkCorner'] as String?) ?? 'tr',
        favorite: (j['favorite'] as bool?) ?? false,
        mature: (j['mature'] as bool?) ?? false,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'number': number,
        'name': name,
        'color': color,
        'logoPath': logoPath,
        'shows': shows.map((s) => s.toJson()).toList(),
        'ads': ads.map((a) => a.toJson()).toList(),
        'adsEnabled': adsEnabled,
        'adBreakSec': adBreakSec,
        'windowEnabled': windowEnabled,
        'startMinute': startMinute,
        'endMinute': endMinute,
        'weekdays': weekdays,
        'updatedAt': updatedAt,
        'watermarkPath': watermarkPath,
        'watermarkOpacity': watermarkOpacity,
        'watermarkScale': watermarkScale,
        'watermarkCorner': watermarkCorner,
        'favorite': favorite,
        'mature': mature,
      };
}

/// The wall-clock schedule of a channel.
///
/// Shows play in the fixed stack order startIndex, startIndex+1, ... (wrapping
/// around) starting at [anchorMs]. Everything (shows, episodes, adverts,
/// off-air gaps) is derived deterministically from that anchor, so opening the
/// channel days later lands exactly where the schedule would be by now.
class BroadcastSession {
  int seed;
  int startIndex;

  /// Epoch milliseconds at which ordinal 0 of the stack starts. 0 = not set.
  int anchorMs;

  bool ignoreWindow;
  int updatedAt;

  /// Timetable channels: slots ending at or before this epoch (ms) are skipped
  /// (used by manual skip / failed playback, which cannot shift the anchor of
  /// fixed daily slots).
  int skipBeforeMs;

  BroadcastSession({
    required this.seed,
    required this.startIndex,
    this.anchorMs = 0,
    this.ignoreWindow = false,
    int? updatedAt,
    this.skipBeforeMs = 0,
  }) : updatedAt = updatedAt ?? DateTime.now().millisecondsSinceEpoch;

  factory BroadcastSession.fromJson(Map<String, dynamic> j) {
    final updated = (j['updatedAt'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch;
    final pos = (j['positionMs'] as num?)?.toInt() ?? 0;
    final anchor = (j['anchorMs'] as num?)?.toInt();
    return BroadcastSession(
      seed: (j['seed'] as num?)?.toInt() ?? 1,
      startIndex: (j['startIndex'] as num?)?.toInt() ?? 0,
      // Old sessions had a resume position instead of a wall-clock anchor.
      anchorMs: anchor ?? (updated - pos),
      ignoreWindow: (j['ignoreWindow'] as bool?) ?? false,
      updatedAt: updated,
      skipBeforeMs: (j['skipBeforeMs'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'seed': seed,
        'startIndex': startIndex,
        'anchorMs': anchorMs,
        'ignoreWindow': ignoreWindow,
        'updatedAt': updatedAt,
        'skipBeforeMs': skipBeforeMs,
      };
}
