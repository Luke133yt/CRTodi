import 'dart:convert';

import 'package:http/http.dart' as http;

import '../yourtv/models.dart';

/// Result of a TMDB match for a show/movie.
class TmdbMatch {
  final int id;
  final String type; // 'tv' or 'movie'
  final String title;
  final String overview;
  final String? poster;
  final String? backdrop;
  final double voteAverage;
  final String? releaseDate;
  const TmdbMatch({
    required this.id,
    required this.type,
    required this.title,
    required this.overview,
    this.poster,
    this.backdrop,
    this.voteAverage = 0,
    this.releaseDate,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type,
        'title': title,
        'overview': overview,
        'poster': poster,
        'backdrop': backdrop,
        'voteAverage': voteAverage,
        'releaseDate': releaseDate,
      };

  factory TmdbMatch.fromJson(Map<String, dynamic> j) => TmdbMatch(
        id: (j['id'] as num).toInt(),
        type: (j['type'] as String?) ?? 'movie',
        title: (j['title'] as String?) ?? '',
        overview: (j['overview'] as String?) ?? '',
        poster: j['poster'] as String?,
        backdrop: j['backdrop'] as String?,
        voteAverage: ((j['voteAverage'] as num?) ?? 0).toDouble(),
        releaseDate: j['releaseDate'] as String?,
      );
}

/// Minimal TMDB v3/v4 client: search, details, episode overviews, trending.
class TmdbClient {
  final String apiKey;
  final String language;
  final http.Client _http;
  TmdbClient(this.apiKey, {this.language = 'en-US', http.Client? client})
      : _http = client ?? http.Client();

  bool get hasKey => apiKey.trim().isNotEmpty;
  bool get _isBearer {
    final k = apiKey.trim();
    return k.startsWith('eyJ') || k.length > 80;
  }

  static String localeFor(String appLanguage) => switch (appLanguage) {
        'it' => 'it-IT',
        'fr' => 'fr-FR',
        'de' => 'de-DE',
        'es' => 'es-ES',
        'pt' => 'pt-BR',
        'nl' => 'nl-NL',
        'ru' => 'ru-RU',
        'ja' => 'ja-JP',
        'zh' => 'zh-CN',
        _ => 'en-US',
      };

  static String imageUrl(String? path, {String size = 'w500'}) =>
      path == null || path.isEmpty ? '' : 'https://image.tmdb.org/t/p/$size$path';

  Future<Map<String, dynamic>> _get(
      String path, Map<String, String> query) async {
    final q = Map<String, String>.from(query);
    final headers = <String, String>{'accept': 'application/json'};
    if (_isBearer) {
      headers['Authorization'] = 'Bearer ${apiKey.trim()}';
    } else {
      q['api_key'] = apiKey.trim();
    }
    final uri = Uri.https('api.themoviedb.org', '/3$path', q);
    final r = await _http
        .get(uri, headers: headers)
        .timeout(const Duration(seconds: 15));
    if (r.statusCode == 401) {
      throw 'TMDB rejected the API key (401). Check it in Settings.';
    }
    if (r.statusCode != 200) {
      throw 'TMDB error ${r.statusCode}';
    }
    return Map<String, dynamic>.from(jsonDecode(utf8.decode(r.bodyBytes)) as Map);
  }

  List<TmdbMatch> _parseList(Map<String, dynamic> j, String type,
      {int limit = 20}) {
    final out = <TmdbMatch>[];
    for (final raw in (j['results'] as List? ?? const [])) {
      if (raw is! Map) continue;
      final isTv = type == 'tv';
      final title = '${raw[isTv ? 'name' : 'title'] ?? raw['title'] ?? raw['name'] ?? ''}';
      if (title.isEmpty) continue;
      out.add(TmdbMatch(
        id: (raw['id'] as num).toInt(),
        type: type,
        title: title,
        overview: '${raw['overview'] ?? ''}',
        poster: raw['poster_path'] as String?,
        backdrop: raw['backdrop_path'] as String?,
        voteAverage: ((raw['vote_average'] as num?) ?? 0).toDouble(),
        releaseDate: (raw[isTv ? 'first_air_date' : 'release_date'] as String?),
      ));
      if (out.length >= limit) break;
    }
    return out;
  }

  /// Removes Kodi markup and tags such as "(ITA)" or "- Stagione 1".
  static String cleanTitle(String raw) {
    var t = raw
        .replaceAll(RegExp(r'\[/?(?:B|I|U|COLOR[^\]]*|LIGHT|LOWERCASE|UPPERCASE|CAPITALIZE)\]',
            caseSensitive: false), ' ')
        .replaceAll(RegExp(r'\{[^}]*\}'), ' ');
    t = t.replaceAll(RegExp(r'\((?:[A-Z]{2,3}|SUB[- ]?ITA|ITA)\)', caseSensitive: false), ' ');
    t = t.replaceAll(RegExp(r'\s+'), ' ').trim();
    // Drop a trailing year in parentheses for the search query.
    t = t.replaceAll(RegExp(r'\s*\(\d{4}\)\s*$'), '').trim();
    return t;
  }

  Future<List<TmdbMatch>> search(String title, String type,
      {bool includeAdult = false}) {
    return _get('/search/$type', {
      'query': title,
      'language': language,
      'include_adult': includeAdult ? 'true' : 'false',
    }).then((j) => _parseList(j, type));
  }

  Future<TmdbMatch?> findByTitle(String rawTitle, String preferredType) async {
    final title = cleanTitle(rawTitle);
    if (title.isEmpty) return null;
    final order = preferredType == 'movie' ? ['movie', 'tv'] : ['tv', 'movie'];
    for (final type in order) {
      final list = await search(title, type);
      if (list.isNotEmpty) {
        // Prefer an exact (case-insensitive) title match if present.
        final exact = list.where((m) => m.title.toLowerCase() == title.toLowerCase());
        return exact.isNotEmpty ? exact.first : list.first;
      }
    }
    return null;
  }

  Future<TmdbMatch?> details(int id, String type) async {
    final j = await _get('/$type/$id', {'language': language});
    final isTv = type == 'tv';
    return TmdbMatch(
      id: id,
      type: type,
      title: '${j[isTv ? 'name' : 'title'] ?? ''}',
      overview: '${j['overview'] ?? ''}',
      poster: j['poster_path'] as String?,
      backdrop: j['backdrop_path'] as String?,
      voteAverage: ((j['vote_average'] as num?) ?? 0).toDouble(),
      releaseDate: (j[isTv ? 'first_air_date' : 'release_date'] as String?),
    );
  }

  /// Overviews of one season keyed by episode number.
  Future<Map<int, String>> seasonOverviews(int tvId, int season) async {
    final j = await _get('/tv/$tvId/season/$season', {'language': language});
    final out = <int, String>{};
    for (final raw in (j['episodes'] as List? ?? const [])) {
      if (raw is! Map) continue;
      final n = (raw['episode_number'] as num?)?.toInt();
      final o = '${raw['overview'] ?? ''}';
      if (n != null && o.isNotEmpty) out[n] = o;
    }
    return out;
  }

  Future<List<TmdbMatch>> trending({String window = 'week', int limit = 20}) async {
    final all = <TmdbMatch>[];
    final tv = await _get('/trending/tv/$window', {'language': language});
    all.addAll(_parseList(tv, 'tv', limit: limit));
    final movies = await _get('/trending/movie/$window', {'language': language});
    all.addAll(_parseList(movies, 'movie', limit: limit));
    // Interleave films and series, best rated first inside each page.
    final out = <TmdbMatch>[];
    final a = all.where((m) => m.type == 'tv').toList();
    final b = all.where((m) => m.type == 'movie').toList();
    final hi = a.length > b.length ? a.length : b.length;
    for (var i = 0; i < hi && out.length < limit; i++) {
      if (i < a.length) out.add(a[i]);
      if (i < b.length && out.length < limit) out.add(b[i]);
    }
    return out;
  }

  /// Enriches a YourTV show with the TMDB overview and episode overviews.
  /// Returns true when something useful was found.
  Future<bool> enrichShow(ShowEntry show) async {
    var id = show.tmdbId;
    var type = show.tmdbType;
    String? overview;
    if (id != null) {
      try {
        final d = await details(id, type);
        overview = d?.overview;
      } catch (_) {}
    }
    if (id == null || (overview == null || overview.isEmpty)) {
      final match = await findByTitle(
          show.title, show.mode == ShowMode.single ? 'movie' : 'tv');
      if (match != null) {
        id = match.id;
        type = match.type;
        show.tmdbId = id;
        show.tmdbType = type;
        var o = match.overview;
        if (o.isEmpty) {
          try {
            o = (await details(id, type))?.overview ?? '';
          } catch (_) {}
        }
        overview = o;
      }
    }
    if (overview != null && overview.trim().isNotEmpty) {
      show.synopsis = overview.trim();
    }
    var found = overview != null && overview.trim().isNotEmpty;
    if (id != null && type == 'tv' && show.episodes.isNotEmpty) {
      final seasons = <int>{
        for (final e in show.episodes)
          if (e.season > 0) e.season,
      };
      for (final s in seasons) {
        try {
          final map = await seasonOverviews(id, s);
          for (final e in show.episodes) {
            if (e.season == s && e.episode > 0) {
              final o = map[e.episode];
              if (o != null && o.isNotEmpty) {
                e.overview = o;
                found = true;
              }
            }
          }
        } catch (_) {}
      }
    }
    return found;
  }
}
