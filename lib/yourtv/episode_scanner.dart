import '../addons/addon_host.dart';
import '../addons/models.dart';
import 'models.dart';

final _skipLabels = RegExp(
    r'search|cerca|ricerca|recherch|buscar|suche|settings|impostazioni|tools|clear|login|accedi|setup|donate',
    caseSensitive: false);

// Kodi labels often contain colour/bold markup such as [B]1x01 - Name[/B].
final _markup = RegExp(r'\[/?(?:B|I|U|COLOR[^\]]*|LIGHT|LOWERCASE|UPPERCASE|CAPITALIZE)\]',
    caseSensitive: false);
String _plain(String s) => s.replaceAll(_markup, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

final _sePattern = RegExp(r's\s*(\d{1,2})\s*[._ -]*e\s*(\d{1,3})',
    caseSensitive: false);
final _xPattern = RegExp(r'(?:^|\s)(\d{1,2})\s*x\s*(\d{1,3})(?:\s|$|-|\.)',
    caseSensitive: false);
final _seasonFolder = RegExp(
    r'^(?:season|stagione|temporada|saison|staffel|seizoen|sezon|сезон|シーズン|第)\s*(\d{1,2})',
    caseSensitive: false);
final _episodeOnly = RegExp(
    r'(?:^|\s)(?:episode|episodio|ep|e)\s*\.?\s*(\d{1,3})(?:\s|$|\.)',
    caseSensitive: false);

({int season, int episode}) _numbers(KodiItem item, int inheritedSeason) {
  var season = item.season ?? 0;
  var episode = item.episode ?? 0;
  final label = _plain(item.title);
  if (season <= 0 && episode <= 0) {
    final m = _sePattern.firstMatch(label) ?? _xPattern.firstMatch(label);
    if (m != null) {
      season = int.tryParse(m.group(1)!) ?? 0;
      episode = int.tryParse(m.group(2)!) ?? 0;
    }
  }
  if (season <= 0) season = inheritedSeason;
  if (episode <= 0) {
    final m = _episodeOnly.firstMatch(label);
    if (m != null) episode = int.tryParse(m.group(1)!) ?? 0;
  }
  return (season: season, episode: episode);
}

int _folderSeason(String label) {
  final m = _seasonFolder.firstMatch(_plain(label));
  if (m != null) return int.tryParse(m.group(1) ?? '') ?? 0;
  return 0;
}

/// Walks a series folder of an add-on and collects its playable items, in
/// listing order (seasons before episodes, "next page" folders included).
class EpisodeScanner {
  final AddonHost host;
  final int maxCalls;
  final int maxEpisodes;
  final int maxDepth;
  int _calls = 0;

  EpisodeScanner(this.host,
      {this.maxCalls = 60, this.maxEpisodes = 1000, this.maxDepth = 4});

  Future<List<EpisodeRef>> scan(String folderUrl,
      {CancelToken? cancel, void Function(int found)? onProgress}) async {
    final out = <EpisodeRef>[];
    final seen = <String>{};
    await _walk(folderUrl, 0, out, seen, cancel, onProgress, 0);
    // Sort episodes by season/episode if we have that info, otherwise keep listing order
    final haveSeasons = out.any((e) => e.season > 0);
    if (haveSeasons) {
      out.sort((a, b) {
        if (a.season != b.season) return a.season.compareTo(b.season);
        return a.episode.compareTo(b.episode);
      });
    }
    return out;
  }

  Future<void> _walk(
      String url,
      int depth,
      List<EpisodeRef> out,
      Set<String> seen,
      CancelToken? cancel,
      void Function(int)? onProgress,
      int inheritedSeason) async {
    if (_calls >= maxCalls || out.length >= maxEpisodes) return;
    if (cancel?.cancelled ?? false) return;
    _calls++;
    final r = await host.open(url, cancel: cancel);
    if (r.type != ResultType.directory) return;
    for (final item in r.items) {
      if (out.length >= maxEpisodes || (cancel?.cancelled ?? false)) return;
      if (item.url.isEmpty) continue;
      if (item.folder) {
        if (depth + 1 < maxDepth && !_skipLabels.hasMatch(_plain(item.label))) {
          final fs = _folderSeason(item.label);
          await _walk(item.url, depth + 1, out, seen, cancel, onProgress,
              fs > 0 ? fs : inheritedSeason);
        }
      } else {
        // The same playable URL can be listed twice (e.g. sub/dub entries or
        // duplicated sections): only the first occurrence is a distinct
        // episode, otherwise the series would replay the same item forever.
        if (!seen.add(item.url)) continue;
        final nums = _numbers(item, inheritedSeason);
        out.add(EpisodeRef(
            title: item.title,
            url: item.url,
            durationSec: item.durationSec,
            season: nums.season,
            episode: nums.episode));
        onProgress?.call(out.length);
      }
    }
  }
}
