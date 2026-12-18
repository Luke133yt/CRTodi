import 'package:flutter/foundation.dart';

import '../addons/addon_host.dart';
import '../addons/models.dart';
import '../core/storage.dart';
import 'history.dart';

/// A suggested item with the add-on it comes from.
class Suggestion {
  final KodiItem item;
  final String addonId;
  final String parentUrl;
  final String parentTitle;
  Suggestion(this.item, this.addonId, this.parentUrl, this.parentTitle);

  Map<String, dynamic> toJson() => {
        'item': item.toJson(),
        'addonId': addonId,
        'parentUrl': parentUrl,
        'parentTitle': parentTitle,
      };

  factory Suggestion.fromJson(Map<String, dynamic> j) => Suggestion(
        KodiItem.fromJson(Map<String, dynamic>.from(j['item'] as Map)),
        j['addonId'] as String,
        j['parentUrl'] as String,
        (j['parentTitle'] as String?) ?? '',
      );
}

/// "Up next" and "More like this", derived from what was watched and from the
/// SAME add-on source it was watched through (the listing it was opened from).
class RecommendationService extends ChangeNotifier {
  List<Suggestion> upNext = [];
  String moreTitle = '';
  List<Suggestion> more = [];
  bool loading = false;
  int _updated = 0;

  Future<void> load() async {
    final j = await Storage.readJson('recommendations.json');
    if (j is Map) {
      try {
        _updated = (j['updated'] as num?)?.toInt() ?? 0;
        upNext = [
          for (final s in (j['upNext'] as List? ?? const []))
            Suggestion.fromJson(Map<String, dynamic>.from(s as Map))
        ];
        moreTitle = (j['moreTitle'] as String?) ?? '';
        more = [
          for (final s in (j['more'] as List? ?? const []))
            Suggestion.fromJson(Map<String, dynamic>.from(s as Map))
        ];
      } catch (_) {}
    }
  }

  Future<void> _save() => Storage.writeJson('recommendations.json', {
        'updated': _updated,
        'upNext': upNext.map((s) => s.toJson()).toList(),
        'moreTitle': moreTitle,
        'more': more.map((s) => s.toJson()).toList(),
      });

  /// Re-reads the source listings of the most recently watched items.
  Future<void> refresh(HistoryStore history, AddonHost host,
      {bool force = false}) async {
    if (loading || !host.ready) return;
    final age = DateTime.now().millisecondsSinceEpoch - _updated;
    if (!force && age < 6 * 3600 * 1000 && upNext.isNotEmpty) return;

    final seen = <String>{};
    final recent = <HistoryEntry>[];
    for (final e in history.all) {
      if (e.parentUrl == null || host.byId(e.addonId) == null) continue;
      if (seen.add(e.parentUrl!)) recent.add(e);
      if (recent.length >= 4) break;
    }
    if (recent.isEmpty) return;

    loading = true;
    notifyListeners();
    final nextList = <Suggestion>[];
    var moreList = <Suggestion>[];
    var moreHeading = '';
    for (var i = 0; i < recent.length; i++) {
      final e = recent[i];
      final res = await host.open(e.parentUrl!);
      if (res.type != ResultType.directory || res.items.isEmpty) continue;
      final items = res.items;
      var idx = items.indexWhere((x) => x.url == e.itemUrl);
      if (idx < 0) idx = items.indexWhere((x) => x.title == e.title);
      final parentTitle = e.parentTitle ?? '';
      if (idx >= 0) {
        // next playable item after the one watched (skip folders)
        for (var k = idx + 1; k < items.length; k++) {
          if (!items[k].folder) {
            nextList.add(Suggestion(items[k], e.addonId, e.parentUrl!, parentTitle));
            break;
          }
        }
      }
      if (i == 0) {
        moreHeading = parentTitle;
        moreList = [
          for (final x in items.where((x) => x.url != e.itemUrl).take(18))
            Suggestion(x, e.addonId, e.parentUrl!, parentTitle)
        ];
      }
    }
    upNext = nextList;
    more = moreList;
    moreTitle = moreHeading;
    _updated = DateTime.now().millisecondsSinceEpoch;
    loading = false;
    notifyListeners();
    await _save();
  }
}
