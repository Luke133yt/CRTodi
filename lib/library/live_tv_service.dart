import 'package:flutter/foundation.dart';

import '../addons/addon_host.dart';
import '../addons/models.dart';
import '../core/storage.dart';

class LiveSection {
  final String addonId;
  final String addonName;
  final String label;
  final String url;
  final String? art;
  LiveSection(this.addonId, this.addonName, this.label, this.url, this.art);

  Map<String, dynamic> toJson() => {
        'addonId': addonId,
        'addonName': addonName,
        'label': label,
        'url': url,
        'art': art,
      };

  factory LiveSection.fromJson(Map<String, dynamic> j) => LiveSection(
        j['addonId'] as String,
        (j['addonName'] as String?) ?? '',
        (j['label'] as String?) ?? '',
        j['url'] as String,
        j['art'] as String?,
      );
}

final _liveWords = RegExp(
    r'live|\btv\b|channel|canali|canale|diretta|on ?air|onair|in onda|iptv|direct|en vivo|kan[aä]le|cha[iî]ne|канал|直播',
    caseSensitive: false);

/// Bump when the detection rules change so existing installs rescan once.
const _liveScanVersion = 2;
final _notLive = RegExp(
    r'tv ?show|tv ?series|serie ?tv|series|shows|programmi|recorded|replay|catch|archive',
    caseSensitive: false);

/// Looks at the top level menu of every video add-on and keeps the folders that
/// look like live channel lists. The LiveTV tab only appears when there is one.
class LiveTvService extends ChangeNotifier {
  List<LiveSection> sections = [];
  final Map<String, String> _scanned = {}; // addonId -> version
  bool scanning = false;

  Future<void> load() async {
    final j = await Storage.readJson('livetv.json');
    if (j is Map) {
      try {
        sections = [
          for (final s in (j['sections'] as List? ?? const []))
            LiveSection.fromJson(Map<String, dynamic>.from(s as Map))
        ];
        _scanned.addAll(Map<String, String>.from(j['scanned'] as Map? ?? const {}));
      } catch (_) {}
      if (j['version'] != _liveScanVersion) _scanned.clear();
    }
  }

  Future<void> _save() => Storage.writeJson('livetv.json', {
        'version': _liveScanVersion,
        'sections': sections.map((s) => s.toJson()).toList(),
        'scanned': _scanned,
      });

  /// Scans add-ons that are new or updated since the last scan (or all of them
  /// when [force] is true).
  Future<void> scan(AddonHost host, {bool force = false}) async {
    if (scanning || !host.ready) return;
    scanning = true;
    notifyListeners();
    final ids = host.videoAddons.map((a) => a.id).toSet();
    sections.removeWhere((s) => !ids.contains(s.addonId));
    _scanned.removeWhere((k, _) => !ids.contains(k));
    for (final a in host.videoAddons) {
      if (!force && _scanned[a.id] == a.version) continue;
      sections.removeWhere((s) => s.addonId == a.id);
      try {
        final r = await host.open(a.rootUrl);
        if (r.type == ResultType.directory) {
          for (final item in r.items) {
            if (!item.folder) continue;
            final label = item.title;
            if (_liveWords.hasMatch(label) && !_notLive.hasMatch(label)) {
              sections.add(LiveSection(a.id, a.name, label, item.url, item.thumb));
            }
          }
        }
      } catch (_) {}
      _scanned[a.id] = a.version;
      notifyListeners();
    }
    scanning = false;
    notifyListeners();
    await _save();
  }
}
