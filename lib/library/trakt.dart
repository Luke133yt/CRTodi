import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/settings.dart';
import '../core/storage.dart';
import 'tmdb.dart';

class TraktException implements Exception {
  final String message;
  TraktException(this.message);
  @override
  String toString() => message;
}

/// OAuth token + account info saved locally.
class TraktAuth {
  String accessToken;
  String refreshToken;
  int expiresAt;
  String username;

  TraktAuth({
    required this.accessToken,
    this.refreshToken = '',
    this.expiresAt = 0,
    this.username = '',
  });

  factory TraktAuth.fromJson(Map<String, dynamic> j) => TraktAuth(
        accessToken: (j['accessToken'] as String?) ?? '',
        refreshToken: (j['refreshToken'] as String?) ?? '',
        expiresAt: (j['expiresAt'] as num?)?.toInt() ?? 0,
        username: (j['username'] as String?) ?? '',
      );

  Map<String, dynamic> toJson() => {
        'accessToken': accessToken,
        'refreshToken': refreshToken,
        'expiresAt': expiresAt,
        'username': username,
      };
}

/// Device login session returned by Trakt.
class TraktDeviceCode {
  final String deviceCode;
  final String userCode;
  final String verificationUrl;
  final int expiresIn;
  final int interval;
  const TraktDeviceCode({
    required this.deviceCode,
    required this.userCode,
    required this.verificationUrl,
    required this.expiresIn,
    required this.interval,
  });
}

/// A recommendation (show or movie) from Trakt, optionally enriched by TMDB.
class TraktRecommendation {
  final String title;
  final String type; // 'tv' or 'movie'
  final int? year;
  final int? tmdbId;
  String overview;
  String poster;
  String backdrop;
  double voteAverage;
  final int rank;

  TraktRecommendation({
    required this.title,
    required this.type,
    this.year,
    this.tmdbId,
    this.overview = '',
    this.poster = '',
    this.backdrop = '',
    this.voteAverage = 0,
    this.rank = 0,
  });

  factory TraktRecommendation.fromJson(Map<String, dynamic> j) =>
      TraktRecommendation(
        title: (j['title'] as String?) ?? '',
        type: (j['type'] as String?) ?? 'movie',
        year: (j['year'] as num?)?.toInt(),
        tmdbId: (j['tmdbId'] as num?)?.toInt(),
        overview: (j['overview'] as String?) ?? '',
        poster: (j['poster'] as String?) ?? '',
        backdrop: (j['backdrop'] as String?) ?? '',
        voteAverage: ((j['voteAverage'] as num?) ?? 0).toDouble(),
        rank: (j['rank'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'title': title,
        'type': type,
        'year': year,
        'tmdbId': tmdbId,
        'overview': overview,
        'poster': poster,
        'backdrop': backdrop,
        'voteAverage': voteAverage,
        'rank': rank,
      };
}

/// Local Trakt integration: device login, on-demand recommendations and
/// optional watched-progress sync. LiveTV and YourTV are never sent here.
class TraktService extends ChangeNotifier {
  final AppSettings settings;
  TraktAuth? auth;
  List<TraktRecommendation> recommendations = [];
  bool loadingRecs = false;
  String? recsError;
  int _recsAt = 0;
  String _recsTmdbKey = '';
  String _recsLang = '';
  bool _disposed = false;
  final http.Client _http;

  TraktService(this.settings, {http.Client? client})
      : _http = client ?? http.Client();

  static const _base = 'api.trakt.tv';
  static const redirectUri = 'urn:ietf:wg:oauth:2.0:oob';

  bool get connected =>
      auth != null && auth!.accessToken.isNotEmpty;

  bool get hasCredentials =>
      settings.traktClientId.trim().isNotEmpty &&
      settings.traktClientSecret.trim().isNotEmpty;

  String get accountName =>
      (auth?.username.isNotEmpty ?? false) ? auth!.username : 'Trakt';

  Future<void> load() async {
    final j = await Storage.readJson('trakt.json');
    if (j is Map) {
      try {
        final a = j['auth'];
        if (a is Map) auth = TraktAuth.fromJson(Map<String, dynamic>.from(a));
        recommendations = [
          for (final r in (j['recommendations'] as List? ?? const []))
            TraktRecommendation.fromJson(Map<String, dynamic>.from(r as Map))
        ];
        _recsAt = (j['recsAt'] as num?)?.toInt() ?? 0;
        _recsTmdbKey = (j['recsTmdbKey'] as String?) ?? '';
        _recsLang = (j['recsLang'] as String?) ?? '';
      } catch (_) {}
    }
  }

  Future<void> _save() => Storage.writeJson('trakt.json', {
        'auth': auth?.toJson(),
        'recommendations': recommendations.map((r) => r.toJson()).toList(),
        'recsAt': _recsAt,
        'recsTmdbKey': _recsTmdbKey,
        'recsLang': _recsLang,
      });

  Future<void> disconnect() async {
    auth = null;
    recommendations = [];
    _recsAt = 0;
    recsError = null;
    await _save();
    notifyListeners();
  }

  Map<String, String> _headers({String? token}) => {
        'Content-Type': 'application/json',
        'trakt-api-version': '2',
        'trakt-api-key': settings.traktClientId.trim(),
        'User-Agent': 'CRTodi',
        if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
      };

  Future<TraktDeviceCode> startDeviceLogin() async {
    if (!hasCredentials) {
      throw TraktException(
          'Enter your Trakt Client ID and Client Secret first.');
    }
    final r = await _http
        .post(Uri.https(_base, '/oauth/device/code'),
            headers: _headers(),
            body: jsonEncode({'client_id': settings.traktClientId.trim()}))
        .timeout(const Duration(seconds: 20));
    final j = _decode(r);
    if (r.statusCode != 200) {
      throw TraktException(_errorFrom(r, j, 'Trakt refused the device login'));
    }
    final code = '${j['device_code'] ?? ''}';
    final user = '${j['user_code'] ?? ''}';
    if (code.isEmpty || user.isEmpty) {
      throw TraktException('Trakt returned an incomplete device code.');
    }
    return TraktDeviceCode(
      deviceCode: code,
      userCode: user,
      verificationUrl:
          '${j['verification_url'] ?? 'https://trakt.tv/activate'}',
      expiresIn: (j['expires_in'] as num?)?.toInt() ?? 600,
      interval: (j['interval'] as num?)?.toInt() ?? 5,
    );
  }

  /// Polls the token endpoint once. Returns null while the user has not
  /// approved the code yet; throws [TraktException] on denial/expiry.
  Future<TraktAuth?> pollDeviceLogin(TraktDeviceCode code) async {
    final r = await _http
        .post(Uri.https(_base, '/oauth/device/token'),
            headers: _headers(),
            body: jsonEncode({
              'code': code.deviceCode,
              'client_id': settings.traktClientId.trim(),
              'client_secret': settings.traktClientSecret.trim(),
            }))
        .timeout(const Duration(seconds: 20));
    if (r.statusCode == 200) {
      final j = _decode(r);
      final a = TraktAuth(
        accessToken: '${j['access_token'] ?? ''}',
        refreshToken: '${j['refresh_token'] ?? ''}',
        expiresAt: DateTime.now().millisecondsSinceEpoch +
            ((j['expires_in'] as num?)?.toInt() ?? 7776000) * 1000,
      );
      if (a.accessToken.isEmpty) {
        throw TraktException('Trakt did not return an access token.');
      }
      auth = a;
      await _loadUsername();
      await _save();
      notifyListeners();
      unawaited(refreshRecommendations(force: true));
      return a;
    }
    // 400 while pending (and 404 before activation is registered).
    if (r.statusCode == 400 || r.statusCode == 404) return null;
    if (r.statusCode == 409) {
      throw TraktException('This code was already used. Start again.');
    }
    if (r.statusCode == 410) {
      throw TraktException('The code expired. Start again.');
    }
    if (r.statusCode == 418) {
      throw TraktException('Login was denied on Trakt.');
    }
    if (r.statusCode == 429) {
      throw TraktException('Slow down: Trakt asked to wait a moment.');
    }
    throw TraktException('Trakt login failed (HTTP ${r.statusCode}).');
  }

  Future<void> _loadUsername() async {
    if (auth == null) return;
    try {
      final r = await _http
          .get(Uri.https(_base, '/users/settings'),
              headers: _headers(token: auth!.accessToken))
          .timeout(const Duration(seconds: 12));
      if (r.statusCode == 200) {
        final j = _decode(r);
        final user = j['user'];
        if (user is Map) {
          auth!.username = '${user['username'] ?? ''}';
        }
      }
    } catch (_) {}
  }

  Map<String, dynamic> _decode(http.Response r) {
    if (r.bodyBytes.isEmpty) return {};
    try {
      final j = jsonDecode(utf8.decode(r.bodyBytes));
      if (j is Map) return Map<String, dynamic>.from(j);
    } catch (_) {}
    return {};
  }

  String _errorFrom(http.Response r, Map<String, dynamic> j, String fallback) {
    final e = j['error'] ?? j['error_description'] ?? j['message'];
    return e != null ? '$e' : '$fallback (HTTP ${r.statusCode})';
  }

  Future<String?> _validToken() async {
    final a = auth;
    if (a == null || a.accessToken.isEmpty) return null;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (a.expiresAt > 0 && now > a.expiresAt - 60000) {
      if (a.refreshToken.isEmpty) return null;
      try {
        await _refreshToken();
      } catch (_) {
        return null;
      }
    }
    return auth?.accessToken;
  }

  Future<void> _refreshToken() async {
    final a = auth;
    if (a == null || a.refreshToken.isEmpty) return;
    final r = await _http
        .post(Uri.https(_base, '/oauth/token'),
            headers: _headers(),
            body: jsonEncode({
              'refresh_token': a.refreshToken,
              'client_id': settings.traktClientId.trim(),
              'client_secret': settings.traktClientSecret.trim(),
              'redirect_uri': redirectUri,
              'grant_type': 'refresh_token',
            }))
        .timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) {
      throw TraktException('Trakt session expired. Please connect again.');
    }
    final j = _decode(r);
    a.accessToken = '${j['access_token'] ?? a.accessToken}';
    if ((j['refresh_token'] as String?)?.isNotEmpty ?? false) {
      a.refreshToken = j['refresh_token'] as String;
    }
    a.expiresAt = DateTime.now().millisecondsSinceEpoch +
        ((j['expires_in'] as num?)?.toInt() ?? 7776000) * 1000;
    await _save();
  }

  Future<http.Response> _api(String method, String path,
      {Map<String, String>? query, Object? body}) async {
    final token = await _validToken();
    if (token == null) throw TraktException('Not connected to Trakt.');
    Future<http.Response> send(String t) {
      final uri = Uri.https(_base, path, query);
      final headers = _headers(token: t);
      switch (method) {
        case 'POST':
          return _http
              .post(uri, headers: headers, body: jsonEncode(body ?? {}))
              .timeout(const Duration(seconds: 20));
        default:
          return _http
              .get(uri, headers: headers)
              .timeout(const Duration(seconds: 20));
      }
    }

    var r = await send(token);
    if (r.statusCode == 401) {
      try {
        await _refreshToken();
        final t = auth?.accessToken;
        if (t != null && t.isNotEmpty) r = await send(t);
      } catch (_) {}
    }
    return r;
  }

  Future<List<TraktRecommendation>> _fetchRecommendations(String kind) async {
    // kind: 'shows' or 'movies'
    final isShow = kind == 'shows';
    final r = await _api('GET', '/recommendations/$kind', query: {
      'limit': '16',
      'ignore_collected': 'false',
      'ignore_watched': 'false',
      'extended': 'full',
    });
    if (r.statusCode != 200) {
      throw TraktException('Trakt recommendations failed (HTTP ${r.statusCode}).');
    }
    final decoded = jsonDecode(utf8.decode(r.bodyBytes));
    if (decoded is! List) return [];
    final out = <TraktRecommendation>[];
    for (final raw in decoded) {
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);
      final nested = map[isShow ? 'show' : 'movie'];
      final obj = nested is Map ? Map<String, dynamic>.from(nested) : map;
      final title = '${obj['title'] ?? ''}'.trim();
      if (title.isEmpty) continue;
      final ids = obj['ids'];
      int? tmdbId;
      if (ids is Map) tmdbId = (ids['tmdb'] as num?)?.toInt();
      out.add(TraktRecommendation(
        title: title,
        type: isShow ? 'tv' : 'movie',
        year: (obj['year'] as num?)?.toInt(),
        tmdbId: tmdbId,
        overview: '${obj['overview'] ?? ''}',
        voteAverage: ((obj['rating'] as num?) ?? 0).toDouble(),
        rank: (map['rank'] as num?)?.toInt() ?? out.length + 1,
      ));
    }
    return out;
  }

  /// Loads Trakt recommendations, enriching them with TMDB artwork and
  /// overviews when a TMDB key is configured. Results are cached locally.
  Future<void> refreshRecommendations({
    bool force = false,
    String? tmdbKey,
    String? language,
  }) async {
    if (!connected || loadingRecs || _disposed) return;
    final key = (tmdbKey ?? settings.tmdbApiKey).trim();
    final lang = language ?? settings.language;
    final age = DateTime.now().millisecondsSinceEpoch - _recsAt;
    if (!force &&
        recommendations.isNotEmpty &&
        age < 6 * 3600 * 1000 &&
        key == _recsTmdbKey &&
        lang == _recsLang) {
      return;
    }
    loadingRecs = true;
    recsError = null;
    notifyListeners();
    try {
      final results = await Future.wait([
        _fetchRecommendations('shows'),
        _fetchRecommendations('movies'),
      ]);
      final shows = results[0];
      final movies = results[1];
      final out = <TraktRecommendation>[];
      final n = shows.length > movies.length ? shows.length : movies.length;
      for (var i = 0; i < n && out.length < 20; i++) {
        if (i < shows.length) out.add(shows[i]);
        if (i < movies.length && out.length < 20) out.add(movies[i]);
      }
      if (key.isNotEmpty && out.isNotEmpty) {
        final tmdb = TmdbClient(key, language: TmdbClient.localeFor(lang));
        Future<void> enrich(TraktRecommendation rec) async {
          final id = rec.tmdbId;
          if (id == null) return;
          try {
            final d = await tmdb.details(id, rec.type);
            if (d == null) return;
            if (d.overview.isNotEmpty) rec.overview = d.overview;
            if (d.poster != null && d.poster!.isNotEmpty) {
              rec.poster = TmdbClient.imageUrl(d.poster, size: 'w500');
            }
            if (d.backdrop != null && d.backdrop!.isNotEmpty) {
              rec.backdrop = TmdbClient.imageUrl(d.backdrop, size: 'w780');
            }
            if (d.voteAverage > 0) rec.voteAverage = d.voteAverage;
          } catch (_) {}
        }

        await Future.wait(out.map(enrich));
      }
      if (_disposed) return;
      recommendations = out;
      _recsAt = DateTime.now().millisecondsSinceEpoch;
      _recsTmdbKey = key;
      _recsLang = lang;
      recsError = null;
      await _save();
    } catch (e) {
      if (!_disposed) recsError = '$e';
    } finally {
      loadingRecs = false;
      if (!_disposed) notifyListeners();
    }
  }

  static String _norm(String s) => TmdbClient.cleanTitle(s)
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim();

  Future<Map<String, dynamic>?> _searchOne(String type, String title) async {
    final clean = TmdbClient.cleanTitle(title);
    if (clean.isEmpty) return null;
    final r = await _api('GET', '/search/$type',
        query: {'query': clean, 'limit': '5', 'extended': 'full'});
    if (r.statusCode != 200) return null;
    final decoded = jsonDecode(utf8.decode(r.bodyBytes));
    if (decoded is! List) return null;
    final wanted = _norm(clean);
    Map<String, dynamic>? fallback;
    for (final raw in decoded) {
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);
      final nested = map[type];
      if (nested is! Map) continue;
      final obj = Map<String, dynamic>.from(nested);
      fallback ??= obj;
      if (_norm('${obj['title'] ?? ''}') == wanted) return obj;
    }
    return fallback;
  }

  /// Marks a finished on-demand item as watched on Trakt. Episodes are only
  /// sent when season and episode numbers are known, so an incomplete match
  /// can never mark a whole series as watched.
  Future<bool> markWatched({
    required String title,
    String? showTitle,
    String? mediaType,
    int? season,
    int? episode,
  }) async {
    if (!connected || !settings.traktSyncProgress) return false;
    try {
      final isEpisode =
          (season != null && season > 0 && episode != null && episode > 0) ||
              mediaType == 'episode';
      if (isEpisode) {
        if (season == null ||
            episode == null ||
            season <= 0 ||
            episode <= 0) {
          return false;
        }
        final series = (showTitle ?? '').trim().isNotEmpty
            ? showTitle!.trim()
            : title;
        final show = await _searchOne('show', series);
        final ids = show?['ids'];
        final traktId = ids is Map ? (ids['trakt'] as num?)?.toInt() : null;
        if (traktId == null) return false;
        final r = await _api('POST', '/sync/history', body: {
          'shows': [
            {
              'ids': {'trakt': traktId},
              'seasons': [
                {
                  'number': season,
                  'episodes': [
                    {'number': episode}
                  ],
                }
              ],
            }
          ]
        });
        return r.statusCode == 201 || r.statusCode == 200;
      }
      final movie = await _searchOne('movie', title);
      final ids = movie?['ids'];
      final traktId = ids is Map ? (ids['trakt'] as num?)?.toInt() : null;
      if (traktId == null) return false;
      final r = await _api('POST', '/sync/history', body: {
        'movies': [
          {
            'ids': {'trakt': traktId}
          }
        ]
      });
      return r.statusCode == 201 || r.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _http.close();
    super.dispose();
  }
}
