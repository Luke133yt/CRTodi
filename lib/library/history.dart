import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/storage.dart';
import '../addons/text_clean.dart';

/// One watched item. Entries are merged between devices by [updatedAt].
class HistoryEntry {
  final String id; // the plugin:// (or direct) URL of the item
  String title;
  String? subtitle;
  String? art;
  String? fanart;
  String addonId;
  String itemUrl;
  String? parentUrl; // listing the item was opened from (used for "up next")
  String? parentTitle;
  int positionMs;
  int durationMs;
  int updatedAt;
  bool finished;
  bool deleted;
  String? mediaType;
  int? season;
  int? episode;
  String device;

  HistoryEntry({
    required this.id,
    required this.title,
    this.subtitle,
    this.art,
    this.fanart,
    required this.addonId,
    required this.itemUrl,
    this.parentUrl,
    this.parentTitle,
    this.positionMs = 0,
    this.durationMs = 0,
    required this.updatedAt,
    this.finished = false,
    this.deleted = false,
    this.mediaType,
    this.season,
    this.episode,
    this.device = '',
  });

  double get progress =>
      durationMs <= 0 ? 0 : (positionMs / durationMs).clamp(0.0, 1.0);

  factory HistoryEntry.fromJson(Map<String, dynamic> j) => HistoryEntry(
        id: j['id'] as String,
        title: cleanKodiText((j['title'] as String?) ?? ''),
        subtitle: j['subtitle'] == null
            ? null
            : cleanKodiText(j['subtitle'] as String),
        art: j['art'] as String?,
        fanart: j['fanart'] as String?,
        addonId: (j['addonId'] as String?) ?? '',
        itemUrl: (j['itemUrl'] as String?) ?? (j['id'] as String),
        parentUrl: j['parentUrl'] as String?,
        parentTitle: j['parentTitle'] == null
            ? null
            : cleanKodiText(j['parentTitle'] as String),
        positionMs: (j['positionMs'] as num?)?.toInt() ?? 0,
        durationMs: (j['durationMs'] as num?)?.toInt() ?? 0,
        updatedAt: (j['updatedAt'] as num?)?.toInt() ?? 0,
        finished: (j['finished'] as bool?) ?? false,
        deleted: (j['deleted'] as bool?) ?? false,
        mediaType: j['mediaType'] as String?,
        season: (j['season'] as num?)?.toInt(),
        episode: (j['episode'] as num?)?.toInt(),
        device: (j['device'] as String?) ?? '',
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'subtitle': subtitle,
        'art': art,
        'fanart': fanart,
        'addonId': addonId,
        'itemUrl': itemUrl,
        'parentUrl': parentUrl,
        'parentTitle': parentTitle,
        'positionMs': positionMs,
        'durationMs': durationMs,
        'updatedAt': updatedAt,
        'finished': finished,
        'deleted': deleted,
        'mediaType': mediaType,
        'season': season,
        'episode': episode,
        'device': device,
      };
}

class HistoryStore extends ChangeNotifier {
  final Map<String, HistoryEntry> _entries = {};
  Timer? _saveTimer;

  Future<void> load() async {
    final j = await Storage.readJson('history.json');
    if (j is List) {
      for (final e in j) {
        try {
          final h = HistoryEntry.fromJson(Map<String, dynamic>.from(e as Map));
          _entries[h.id] = h;
        } catch (_) {}
      }
    }
  }

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 2), saveNow);
  }

  Future<void> saveNow() async {
    _saveTimer?.cancel();
    await Storage.writeJson(
        'history.json', _entries.values.map((e) => e.toJson()).toList());
  }

  HistoryEntry? find(String id) {
    final e = _entries[id];
    return (e == null || e.deleted) ? null : e;
  }

  /// Visible entries, most recent first.
  List<HistoryEntry> get all {
    final l = _entries.values.where((e) => !e.deleted).toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return l;
  }

  List<HistoryEntry> get continueWatching => all
      .where((e) => !e.finished && e.positionMs > 15000 && e.progress < 0.95)
      .toList();

  /// Creates or updates the entry for [id]. Progress is stored in milliseconds.
  void record({
    required String id,
    required String title,
    String? subtitle,
    String? art,
    String? fanart,
    required String addonId,
    String? parentUrl,
    String? parentTitle,
    required int positionMs,
    required int durationMs,
    String? mediaType,
    int? season,
    int? episode,
    required String device,
  }) {
    final finished = durationMs > 0 &&
        (positionMs >= durationMs * 0.92 || durationMs - positionMs < 60000);
    final e = _entries[id];
    if (e == null) {
      _entries[id] = HistoryEntry(
        id: id,
        title: cleanKodiText(title),
        subtitle: subtitle == null ? null : cleanKodiText(subtitle),
        art: art,
        fanart: fanart,
        addonId: addonId,
        itemUrl: id,
        parentUrl: parentUrl,
        parentTitle: parentTitle == null ? null : cleanKodiText(parentTitle),
        positionMs: positionMs,
        durationMs: durationMs,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        finished: finished,
        mediaType: mediaType,
        season: season,
        episode: episode,
        device: device,
      );
    } else {
      e
        ..title = cleanKodiText(title)
        ..subtitle = subtitle == null ? e.subtitle : cleanKodiText(subtitle)
        ..art = art ?? e.art
        ..fanart = fanart ?? e.fanart
        ..parentUrl = parentUrl ?? e.parentUrl
        ..parentTitle = parentTitle ?? e.parentTitle
        ..positionMs = positionMs
        ..durationMs = durationMs > 0 ? durationMs : e.durationMs
        ..finished = finished
        ..deleted = false
        ..updatedAt = DateTime.now().millisecondsSinceEpoch
        ..device = device;
    }
    notifyListeners();
    _scheduleSave();
  }

  void remove(String id) {
    final e = _entries[id];
    if (e == null) return;
    e
      ..deleted = true
      ..updatedAt = DateTime.now().millisecondsSinceEpoch;
    notifyListeners();
    _scheduleSave();
  }

  void clear() {
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final e in _entries.values) {
      e
        ..deleted = true
        ..updatedAt = now;
    }
    notifyListeners();
    _scheduleSave();
  }

  List<Map<String, dynamic>> exportJson() =>
      _entries.values.map((e) => e.toJson()).toList();

  /// Newest [updatedAt] wins per item. Returns how many entries changed here.
  int merge(List<dynamic> remote) {
    var changed = 0;
    for (final r in remote) {
      try {
        final n = HistoryEntry.fromJson(Map<String, dynamic>.from(r as Map));
        final mine = _entries[n.id];
        if (mine == null || n.updatedAt > mine.updatedAt) {
          _entries[n.id] = n;
          changed++;
        }
      } catch (_) {}
    }
    if (changed > 0) {
      notifyListeners();
      _scheduleSave();
    }
    return changed;
  }
}
