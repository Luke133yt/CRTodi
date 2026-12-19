import 'text_clean.dart';

class AddonInfo {
  final String id;
  final String name;
  final String version;
  final String type;
  final List<String> provides;
  final String icon;
  final String fanart;
  final String summary;
  final String description;
  final String author;
  final bool runnable;
  final bool py2;
  final bool hasSettings;
  final List<String> missing;

  AddonInfo.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        name = cleanKodiText((j['name'] as String?) ?? j['id'] as String),
        version = (j['version'] as String?) ?? '',
        type = (j['type'] as String?) ?? 'other',
        provides = List<String>.from(j['provides'] ?? const []),
        icon = (j['icon'] as String?) ?? '',
        fanart = (j['fanart'] as String?) ?? '',
        summary = cleanKodiText((j['summary'] as String?) ?? ''),
        description = cleanKodiText((j['description'] as String?) ?? ''),
        author = cleanKodiText((j['author'] as String?) ?? ''),
        runnable = (j['runnable'] as bool?) ?? false,
        py2 = (j['py2'] as bool?) ?? false,
        hasSettings = (j['has_settings'] as bool?) ?? false,
        missing = List<String>.from(j['missing'] ?? const []);

  /// Root plugin URL of the add-on.
  String get rootUrl => 'plugin://$id/';
}

/// One entry of a Kodi directory listing.
class KodiItem {
  final String label;
  final String label2;
  final String url;
  final bool folder;
  final bool playable;
  final Map<String, String> art;
  final Map<String, dynamic> info;

  KodiItem({
    required this.label,
    this.label2 = '',
    required this.url,
    this.folder = false,
    this.playable = false,
    this.art = const {},
    this.info = const {},
  });

  factory KodiItem.fromJson(Map<String, dynamic> j) {
    final rawInfo = Map<String, dynamic>.from((j['info'] as Map?) ?? const {});
    return KodiItem(
      label: cleanKodiText((j['label'] as String?) ?? ''),
      label2: cleanKodiText((j['label2'] as String?) ?? ''),
      url: (j['url'] as String?) ?? '',
      folder: (j['folder'] as bool?) ?? false,
      playable: (j['playable'] as bool?) ?? false,
      art: {
        for (final e in ((j['art'] as Map?) ?? const {}).entries)
          e.key.toString(): e.value.toString()
      },
      info: {
        for (final e in rawInfo.entries) e.key: cleanKodiValue(e.value),
      },
    );
  }

  Map<String, dynamic> toJson() => {
        'label': label,
        'label2': label2,
        'url': url,
        'folder': folder,
        'playable': playable,
        'art': art,
        'info': info,
      };

  String? get thumb => art['poster'] ?? art['thumb'] ?? art['icon'];
  String? get fanart => art['fanart'] ?? art['landscape'] ?? art['thumb'];
  int get durationSec => (info['duration'] as num?)?.toInt() ?? 0;
  String get plot => (info['plot'] as String?) ?? '';
  String get mediaType => (info['mediatype'] as String?) ?? '';
  int? get season => (info['season'] as num?)?.toInt();
  int? get episode => (info['episode'] as num?)?.toInt();
  String get title =>
      label.isNotEmpty ? label : ((info['title'] as String?) ?? '');

  /// Kodi treats every non-folder item as something to play.
  bool get isPlayableItem => !folder;
}

class ResolvedStream {
  final String url;
  final Map<String, String> headers;
  final String label;
  final Map<String, String> art;
  final List<String> subtitles;
  final bool drm;
  final int durationSec;

  ResolvedStream({
    required this.url,
    this.headers = const {},
    this.label = '',
    this.art = const {},
    this.subtitles = const [],
    this.drm = false,
    this.durationSec = 0,
  });

  factory ResolvedStream.fromJson(Map<String, dynamic> j) => ResolvedStream(
        url: j['url'] as String,
        headers: {
          for (final e in ((j['headers'] as Map?) ?? const {}).entries)
            e.key.toString(): e.value.toString()
        },
        label: cleanKodiText((j['label'] as String?) ?? ''),
        art: {
          for (final e in ((j['art'] as Map?) ?? const {}).entries)
            e.key.toString(): e.value.toString()
        },
        subtitles: List<String>.from(j['subtitles'] ?? const []),
        drm: (j['drm'] as bool?) ?? false,
        durationSec:
            (((j['info'] as Map?) ?? const {})['duration'] as num?)?.toInt() ??
                0,
      );
}

enum ResultType { directory, resolved, redirect, error }

class AddonResult {
  final ResultType type;
  final List<KodiItem> items;
  final ResolvedStream? stream;
  final String? redirectUrl;
  final String message;
  final String code;
  final List<String> missing;
  final String content;
  final List<String> logs;

  AddonResult({
    required this.type,
    this.items = const [],
    this.stream,
    this.redirectUrl,
    this.message = '',
    this.code = '',
    this.missing = const [],
    this.content = '',
    this.logs = const [],
  });

  factory AddonResult.error(String message, [String code = 'error']) =>
      AddonResult(type: ResultType.error, message: message, code: code);

  factory AddonResult.fromJson(Map<String, dynamic> j) {
    final logs = List<String>.from(j['logs'] ?? const []);
    switch (j['type']) {
      case 'directory':
        return AddonResult(
          type: ResultType.directory,
          items: [
            for (final i in (j['items'] as List? ?? const []))
              KodiItem.fromJson(Map<String, dynamic>.from(i as Map))
          ],
          content: (j['content'] as String?) ?? '',
          logs: logs,
        );
      case 'resolved':
        return AddonResult(
          type: ResultType.resolved,
          stream: ResolvedStream.fromJson(j),
          logs: logs,
        );
      case 'redirect':
        return AddonResult(
            type: ResultType.redirect,
            redirectUrl: j['url'] as String?,
            logs: logs);
      default:
        return AddonResult(
          type: ResultType.error,
          message: (j['message'] as String?) ?? 'Unknown error',
          code: (j['code'] as String?) ?? 'error',
          missing: List<String>.from(j['missing'] ?? const []),
          logs: List<String>.from(j['logs'] ?? logs),
        );
    }
  }

  bool get isError => type == ResultType.error;
}

class SettingDef {
  final String id;
  final String type; // header | text | password | bool | number | select
  final String label;
  final String defaultValue;
  final List<MapEntry<String, String>> options; // value -> label

  SettingDef.fromJson(Map<String, dynamic> j)
      : id = (j['id'] as String?) ?? '',
        type = (j['type'] as String?) ?? 'text',
        label = cleanKodiText((j['label'] as String?) ?? ''),
        defaultValue = (j['default'] as String?) ?? '',
        options = [
          for (final o in (j['options'] as List? ?? const []))
            MapEntry((o as Map)['value'].toString(), o['label'].toString())
        ];
}

/// An add-on offered by a Kodi repository.
class RepoAddon {
  final String id;
  final String name;
  final String version;
  final String summary;
  final String provider;
  final bool installed;

  RepoAddon.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        name = cleanKodiText((j['name'] as String?) ?? j['id'] as String),
        version = (j['version'] as String?) ?? '',
        summary = cleanKodiText((j['summary'] as String?) ?? ''),
        provider = (j['provider'] as String?) ?? '',
        installed = (j['installed'] as bool?) ?? false;
}

class RepoInfo {
  final String id;
  final String name;
  RepoInfo.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        name = (j['name'] as String?) ?? j['id'] as String;
}
