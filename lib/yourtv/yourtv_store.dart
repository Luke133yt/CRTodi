import 'package:flutter/foundation.dart';

import '../core/settings.dart';
import '../core/storage.dart';
import 'models.dart';
import 'scheduler.dart';

class YourTvStore extends ChangeNotifier {
  List<Channel> channels = [];
  final Map<String, BroadcastSession> _sessions = {};

  static const backupFormat = 'crtodi-yourtv';

  Future<void> load() async {
    final j = await Storage.readJson('yourtv.json');
    if (j is Map) {
      channels = [
        for (final c in (j['channels'] as List? ?? const []))
          Channel.fromJson(Map<String, dynamic>.from(c as Map))
      ];
      final s = j['sessions'];
      if (s is Map) {
        s.forEach((k, v) {
          _sessions[k.toString()] =
              BroadcastSession.fromJson(Map<String, dynamic>.from(v as Map));
        });
      }
    }
    channels.sort((a, b) => a.number.compareTo(b.number));
  }

  Future<void> _save() => Storage.writeJson('yourtv.json', {
        'channels': channels.map((c) => c.toJson()).toList(),
        'sessions': {for (final e in _sessions.entries) e.key: e.value.toJson()},
      });

  Channel? byId(String id) {
    for (final c in channels) {
      if (c.id == id) return c;
    }
    return null;
  }

  /// Channels shown to the current profile (optionally hiding mature ones).
  List<Channel> visibleChannels({bool hideMature = false}) =>
      hideMature ? channels.where((c) => !c.mature).toList() : List<Channel>.of(channels);

  /// Pins or unpins a channel as a viewer favourite.
  void setFavorite(Channel c, bool favorite) {
    if (c.favorite == favorite) return;
    c.favorite = favorite;
    upsert(c);
  }

  int nextNumber() {
    final used = channels.map((c) => c.number).toSet();
    var n = 1;
    while (used.contains(n)) {
      n++;
    }
    return n;
  }

  /// Adds or replaces a channel (matched by id).
  void upsert(Channel c) {
    c.updatedAt = DateTime.now().millisecondsSinceEpoch;
    final i = channels.indexWhere((x) => x.id == c.id);
    if (i >= 0) {
      channels[i] = c;
    } else {
      channels.add(c);
    }
    channels.sort((a, b) => a.number.compareTo(b.number));
    notifyListeners();
    _save();
  }

  /// Persists in-place edits made to a channel object (shows learned lengths...).
  void touch(Channel c) {
    c.updatedAt = DateTime.now().millisecondsSinceEpoch;
    _save();
  }

  void delete(String id) {
    channels.removeWhere((c) => c.id == id);
    _sessions.remove(id);
    notifyListeners();
    _save();
  }

  // --------------------------------------------------------------- sessions
  /// The wall-clock schedule of a channel. It is created once (anchored to the
  /// current time) and then kept forever, so reopening the app days or months
  /// later lands exactly where the programming would be by now. A fresh one is
  /// only created on demand (shuffle / forceNew).
  BroadcastSession sessionFor(Channel c, AppSettings settings,
      {bool forceNew = false}) {
    var s = _sessions[c.id];
    if (s == null || forceNew) {
      s = Scheduler.newSession(c,
          randomStart: forceNew ? true : settings.randomStartOnLaunch);
      _sessions[c.id] = s;
      _save();
    }
    return s;
  }

  BroadcastSession? peekSession(String channelId) => _sessions[channelId];

  void saveSession(Channel c, BroadcastSession s) {
    s.updatedAt = DateTime.now().millisecondsSinceEpoch;
    _sessions[c.id] = s;
    _save();
  }

  // ----------------------------------------------------------------- backup
  Map<String, dynamic> exportBackup() => {
        'format': backupFormat,
        'version': 1,
        'exportedAt': DateTime.now().toIso8601String(),
        'channels': channels.map((c) => c.toJson()).toList(),
      };

  /// Parses and validates the channels of a backup file.
  List<Channel> parseBackupChannels(Map<String, dynamic> data) {
    if (data['format'] != backupFormat) {
      throw const FormatException('This is not a CRTodi YourTV backup.');
    }
    return [
      for (final c in (data['channels'] as List? ?? const []))
        Channel.fromJson(Map<String, dynamic>.from(c as Map))
    ];
  }

  /// Names the incoming channels would get when added next to the current
  /// ones: duplicates become "Name (1)", "Name (2)", ...
  List<String> suggestUniqueNames(List<String> names) {
    final used = <String>{for (final c in channels) c.name.trim().toLowerCase()};
    final out = <String>[];
    for (final raw in names) {
      final name = raw.trim().isEmpty ? 'Channel' : raw.trim();
      if (!used.contains(name.toLowerCase())) {
        out.add(name);
        used.add(name.toLowerCase());
        continue;
      }
      var i = 1;
      String cand;
      do {
        cand = '$name ($i)';
        i++;
      } while (used.contains(cand.toLowerCase()));
      out.add(cand);
      used.add(cand.toLowerCase());
    }
    return out;
  }

  /// Imports a backup.
  ///
  /// With [replace] every existing channel is discarded. Otherwise the backup
  /// channels are ADDED next to the existing ones: duplicate names are
  /// auto-renamed "Name (1)", "Name (2)"... unless [names] gives an explicit
  /// name for an incoming channel (keyed by its index in the backup).
  /// Returns the number of channels imported.
  int importBackup(Map<String, dynamic> data,
      {bool replace = false, Map<int, String>? names}) {
    final incoming = parseBackupChannels(data);
    if (replace) {
      channels = [];
      _sessions.clear();
    }
    final auto = suggestUniqueNames([for (final c in incoming) c.name]);
    final used = <String>{for (final c in channels) c.name.trim().toLowerCase()};
    var n = 0;
    for (var i = 0; i < incoming.length; i++) {
      var c = incoming[i];
      final chosen = names?[i]?.trim();
      final wanted = (chosen != null && chosen.isNotEmpty) ? chosen : auto[i];
      var unique = wanted;
      var k = 1;
      while (used.contains(unique.toLowerCase())) {
        unique = '$wanted ($k)';
        k++;
      }
      used.add(unique.toLowerCase());
      if (byId(c.id) != null) {
        final j = c.toJson();
        j['id'] = newId();
        c = Channel.fromJson(j);
      }
      if (channels.any((x) => x.number == c.number)) c.number = nextNumber();
      c.name = unique;
      channels.add(c);
      n++;
    }
    channels.sort((a, b) => a.number.compareTo(b.number));
    notifyListeners();
    _save();
    return n;
  }

  /// Add-on ids used by the channels (to warn about missing add-ons).
  Set<String> usedAddonIds() {
    final ids = <String>{};
    for (final c in channels) {
      for (final s in c.shows) {
        if (s.source.isAddon) ids.add(s.source.addonId);
      }
      for (final a in c.ads) {
        if (a.source.isAddon) ids.add(a.source.addonId);
      }
    }
    return ids;
  }
}
