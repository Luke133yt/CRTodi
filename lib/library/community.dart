import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/storage.dart';

/// A show/movie suggested by a community list.
class CommunityShow {
  final String title;
  final String type; // 'tv' or 'movie'
  final int? year;
  final String note;
  const CommunityShow({
    required this.title,
    this.type = 'tv',
    this.year,
    this.note = '',
  });

  factory CommunityShow.fromJson(Map<String, dynamic> j) => CommunityShow(
        title: '${j['title'] ?? ''}'.trim(),
        type: '${j['type'] ?? 'tv'}'.toLowerCase() == 'movie' ? 'movie' : 'tv',
        year: (j['year'] as num?)?.toInt(),
        note: '${j['note'] ?? ''}'.trim(),
      );

  Map<String, dynamic> toJson() =>
      {'title': title, 'type': type, 'year': year, 'note': note};
}

/// One community list stored in the repository under
/// `CommunityTV/<Country>/<Username>/<ListName>.json`
class CommunityList {
  final String country;
  final String username;
  final String name;
  final String description;
  final String path;
  final List<CommunityShow> shows;
  const CommunityList({
    required this.country,
    required this.username,
    required this.name,
    this.description = '',
    this.path = '',
    this.shows = const [],
  });

  factory CommunityList.fromJson(Map<String, dynamic> j, {String path = ''}) =>
      CommunityList(
        country: '${j['country'] ?? ''}',
        username: '${j['author'] ?? j['username'] ?? ''}',
        name: '${j['name'] ?? ''}',
        description: '${j['description'] ?? ''}',
        path: path,
        shows: [
          for (final s in (j['shows'] as List? ?? const []))
            if (s is Map) CommunityShow.fromJson(Map<String, dynamic>.from(s))
        ].where((s) => s.title.isNotEmpty).toList(),
      );

  Map<String, dynamic> toJson() => {
        'country': country,
        'author': username,
        'name': name,
        'description': description,
        'path': path,
        'shows': shows.map((s) => s.toJson()).toList(),
      };
}

String _rawUrl(String path) =>
    'https://raw.githubusercontent.com/Luke133yt/CRTodi/main/${path.split('/').map(Uri.encodeComponent).join('/')}';

/// Downloads every CommunityTV/country/user/list.json file from the public
/// GitHub repository.
Future<List<CommunityList>> fetchCommunityLists({http.Client? client}) async {
  final c = client ?? http.Client();
  try {
    final r = await c
        .get(
          Uri.https(
              'api.github.com', '/repos/Luke133yt/CRTodi/git/trees/main',
              {'recursive': '1'}),
          headers: {
            'Accept': 'application/vnd.github+json',
            'User-Agent': 'CRTodi',
          },
        )
        .timeout(const Duration(seconds: 15));
    if (r.statusCode == 404) return [];
    if (r.statusCode != 200) {
      throw 'GitHub answered HTTP ${r.statusCode}';
    }
    final decoded = jsonDecode(utf8.decode(r.bodyBytes));
    final tree = (decoded is Map ? decoded['tree'] : null) as List? ?? const [];
    final paths = <String>[];
    for (final e in tree) {
      if (e is! Map) continue;
      if (e['type'] != 'blob') continue;
      final p = '${e['path'] ?? ''}';
      final parts = p.split('/');
      if (parts.length == 4 &&
          parts[0] == 'CommunityTV' &&
          parts[3].toLowerCase().endsWith('.json') &&
          !parts[3].startsWith('_')) {
        paths.add(p);
      }
      if (paths.length >= 60) break;
    }
    final lists = <CommunityList>[];
    await Future.wait(paths.map((p) async {
      try {
        final d = await c
            .get(Uri.parse(_rawUrl(p)), headers: {'User-Agent': 'CRTodi'})
            .timeout(const Duration(seconds: 12));
        if (d.statusCode != 200) return;
        final j = jsonDecode(utf8.decode(d.bodyBytes));
        final parts = p.split('/');
        final map = j is Map
            ? Map<String, dynamic>.from(j)
            : <String, dynamic>{'shows': j};
        map['country'] = (map['country'] ?? '').toString().trim().isEmpty
            ? parts[1]
            : map['country'];
        map['author'] = (map['author'] ?? map['username'] ?? '')
                .toString()
                .trim()
                .isEmpty
            ? parts[2]
            : (map['author'] ?? map['username']);
        if ((map['name'] ?? '').toString().trim().isEmpty) {
          map['name'] = parts[3].replaceFirst(
              RegExp(r'\.json$', caseSensitive: false), '');
        }
        final list = CommunityList.fromJson(map, path: p);
        if (list.shows.isNotEmpty) lists.add(list);
      } catch (_) {}
    }));
    lists.sort((a, b) {
      final c = a.country.toLowerCase().compareTo(b.country.toLowerCase());
      return c != 0 ? c : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return lists;
  } finally {
    if (client == null) c.close();
  }
}

/// Community lists with local caching for offline viewing.
class CommunityService extends ChangeNotifier {
  List<CommunityList> lists = [];
  bool loading = false;
  String? error;
  bool _loaded = false;

  Future<void> load({bool force = false}) async {
    if (loading) return;
    if (_loaded && !force) return;
    if (!_loaded) {
      final cached = await Storage.readJson('community.json');
      if (cached is List) {
        try {
          lists = [
            for (final e in cached)
              if (e is Map)
                CommunityList.fromJson(Map<String, dynamic>.from(e),
                    path: '${e['path'] ?? ''}')
          ];
        } catch (_) {}
      }
    }
    loading = true;
    error = null;
    notifyListeners();
    try {
      lists = await fetchCommunityLists();
      _loaded = true;
      await Storage.writeJson(
          'community.json', [for (final l in lists) l.toJson()]);
    } catch (e) {
      error = '$e';
    } finally {
      loading = false;
      notifyListeners();
    }
  }
}
