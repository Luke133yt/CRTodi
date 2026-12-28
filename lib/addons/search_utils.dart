import 'dart:async';
import 'dart:convert';

import '../library/tmdb.dart';
import 'addon_host.dart';
import 'models.dart';

final _searchLabel = RegExp(
  r'^(global\s+search|search(\s+(by\s+title|movies?|tv\s*shows?|series|people|person|all))?|cerca(\s+(per\s+titolo|film|serie(\s*tv)?|persone))?|ricerca(\s+(globale|per\s+titolo))?|buscar(\s+por\s+t[ií]tulo)?|rechercher|suche|zoek|поиск|検索|搜索)$',
  caseSensitive: false,
);

final _searchAnywhere = RegExp(
  r'search|cerca|ricerca|recherch|buscar|suche|zoek|поиск|検索|搜索',
  caseSensitive: false,
);

/// Some add-ons (Stream4Me for instance) show search entries as plain
/// non-folder items whose URL runs a search action. They must be opened like
/// a folder (the add-on then asks for the title and lists the results), not
/// picked as if they were the show itself.
bool looksLikeSearchAction(KodiItem item) {
  if (item.folder) return false;
  final url = item.url;
  // Generic Kodi query-string action, e.g. ...?action=search&...
  try {
    final uri = Uri.tryParse(url);
    if (uri != null) {
      for (final e in uri.queryParameters.entries) {
        if (e.key.toLowerCase() == 'action' &&
            e.value.toLowerCase().contains('search')) {
          return true;
        }
      }
      // Stream4Me encodes its whole item (including action) as base64 JSON in
      // the plugin URL query.
      if (uri.scheme == 'plugin') {
        final q = uri.query;
        if (q.isNotEmpty) {
          var raw = q;
          try {
            raw = Uri.decodeComponent(q);
          } catch (_) {}
          try {
            final padded = raw.padRight((raw.length + 3) & ~3, '=');
            final decoded = jsonDecode(utf8.decode(base64Decode(padded)));
            if (decoded is Map) {
              final action = (decoded['action'] ?? '').toString().toLowerCase();
              if (action == 'search' ||
                  action == 'new_search' ||
                  action == 'search_') {
                return true;
              }
            }
          } catch (_) {}
        }
      }
    }
  } catch (_) {}
  final label = item.title.trim();
  return _searchLabel.hasMatch(label);
}

/// Builds Stream4Me's regular title search action. Its Kodi home screen uses a
/// custom global-search window that is not part of the add-on API CRTodi
/// emulates, while `search.new_search` accepts a prefilled query and returns
/// ordinary directory items.
String stream4MeSearchUrl({
  required String addonId,
  required String title,
  String? mediaType,
}) {
  final mode = switch (mediaType?.toLowerCase()) {
    'movie' => 'movie',
    'tv' || 'tvshow' || 'series' => 'tvshow',
    _ => 'all',
  };
  final item = <String, dynamic>{
    'channel': 'search',
    'action': 'new_search',
    'mode': mode,
    'search_text': TmdbClient.cleanTitle(title),
    'title': title,
  };
  final encoded = base64Encode(utf8.encode(jsonEncode(item)));
  return 'plugin://$addonId/?${Uri.encodeComponent(encoded)}';
}

/// Result of looking up a title through the installed add-ons.
class AddonSearchHit {
  final String addonId;
  final String addonName;
  final KodiItem item;
  AddonSearchHit(this.addonId, this.addonName, this.item);
}

String normTitle(String raw) => TmdbClient.cleanTitle(raw)
    .toLowerCase()
    .replaceAll(RegExp(r'[^\w]+', unicode: true), ' ')
    .replaceAll('_', ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

int? _matchScore(KodiItem item, String wanted, String? mediaType, int? year) {
  if (looksLikeSearchAction(item)) return null;
  final t = normTitle(item.title);
  if (t.isEmpty) return null;
  int score;
  if (t == wanted) {
    score = 100;
  } else if (t.startsWith(wanted) && wanted.length >= 3) {
    score = 80;
  } else if ((wanted.startsWith(t) && t.length >= 4) ||
      (wanted.length >= 4 && t.contains(wanted))) {
    score = 60;
  } else {
    return null;
  }
  if (year != null && item.title.contains('$year')) score += 15;
  final mt = item.mediaType.toLowerCase();
  if (mediaType == 'tv' && mt == 'movie') score -= 30;
  if (mediaType == 'movie' &&
      (mt == 'tvshow' || mt == 'tv' || mt == 'episode')) {
    score -= 30;
  }
  if (!item.folder) score += 5;
  if (_searchAnywhere.hasMatch(item.title)) score -= 20;
  return score;
}

KodiItem? _bestHit(
    List<KodiItem> items, String wanted, String? mediaType, int? year) {
  KodiItem? best;
  var bestScore = -1;
  for (final it in items) {
    final s = _matchScore(it, wanted, mediaType, year);
    if (s != null && s > bestScore) {
      best = it;
      bestScore = s;
    }
  }
  return best;
}

Future<dynamic> _autoAnswer(
    Map<String, dynamic> d, String query, String? mediaType) async {
  final kind = '${d['kind'] ?? 'ok'}';
  switch (kind) {
    case 'input':
      return query;
    case 'yesno':
    case 'ok':
      return true;
    case 'select':
      final options = List<String>.from(d['options'] ?? const []);
      if (options.isEmpty) return -1;
      final wants = mediaType == 'movie'
          ? const ['movie', 'film', 'movies', 'films']
          : const ['tv', 'show', 'series', 'serie', 'shows', 'tv shows'];
      for (var i = 0; i < options.length; i++) {
        final o = options[i].toLowerCase();
        if (wants.any((w) => o.contains(w))) return i;
      }
      return 0;
    case 'multiselect':
      return <int>[];
  }
  return null;
}

Future<AddonResult> _openTimed(
  AddonHost host,
  String url,
  Future<dynamic> Function(Map<String, dynamic>) auto,
  Duration timeout,
) async {
  final cancel = CancelToken();
  final timer = Timer(timeout, cancel.cancel);
  try {
    return await host.open(url, cancel: cancel, dialogAuto: auto).timeout(
        timeout + const Duration(seconds: 4),
        onTimeout: () => AddonResult.error('Search timed out'));
  } catch (e) {
    return AddonResult.error('$e');
  } finally {
    timer.cancel();
  }
}

/// Searches every installed video add-on for [title] and follows the first
/// matching add-on search result. Used by the Home screen to resolve trending
/// or Trakt-recommended titles through on-demand add-ons only.
Future<AddonSearchHit?> findTitleInAddons(
  AddonHost host, {
  required String title,
  String? mediaType,
  int? year,
  Duration budget = const Duration(seconds: 25),
  void Function(String addonName)? onTrying,
}) async {
  if (!host.ready) return null;
  final wanted = normTitle(title);
  if (wanted.isEmpty) return null;
  final deadline = DateTime.now().add(budget);
  Duration remaining(Duration cap) {
    final left = deadline.difference(DateTime.now());
    return left < cap ? left : cap;
  }

  for (final addon in host.videoAddons) {
    if (DateTime.now().isAfter(deadline)) break;
    onTrying?.call(addon.name);
    final clean = TmdbClient.cleanTitle(title);
    Future<dynamic> auto(Map<String, dynamic> d) =>
        _autoAnswer(d, clean, mediaType);
    final root = await _openTimed(
        host, addon.rootUrl, auto, remaining(const Duration(seconds: 8)));
    if (root.type != ResultType.directory) continue;

    final direct = _bestHit(root.items, wanted, mediaType, year);
    if (direct != null) return AddonSearchHit(addon.id, addon.name, direct);

    final searches = root.items
        .where((it) =>
            looksLikeSearchAction(it) ||
            (it.folder && _searchAnywhere.hasMatch(it.title)))
        .take(4)
        .toList();
    for (final s in searches) {
      if (DateTime.now().isAfter(deadline)) break;
      final r = await _openTimed(
          host, s.url, auto, remaining(const Duration(seconds: 12)));
      if (r.type != ResultType.directory || r.items.isEmpty) continue;
      final hit = _bestHit(r.items, wanted, mediaType, year);
      if (hit != null) return AddonSearchHit(addon.id, addon.name, hit);
      // The search entry may open a provider/category menu first.
      final nested = r.items
          .where((it) =>
              looksLikeSearchAction(it) ||
              (it.folder && _searchAnywhere.hasMatch(it.title)))
          .take(3)
          .toList();
      for (final s2 in nested) {
        if (DateTime.now().isAfter(deadline)) break;
        final r2 = await _openTimed(
            host, s2.url, auto, remaining(const Duration(seconds: 10)));
        if (r2.type != ResultType.directory) continue;
        final hit2 = _bestHit(r2.items, wanted, mediaType, year);
        if (hit2 != null) return AddonSearchHit(addon.id, addon.name, hit2);
      }
    }
  }
  return null;
}
