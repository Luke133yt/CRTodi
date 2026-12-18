import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Tiny JSON file store living in the application support directory.
class Storage {
  static late Directory dir;

  static Future<void> init() async {
    final base = await getApplicationSupportDirectory();
    dir = Directory(p.join(base.path, 'crtodi'));
    await dir.create(recursive: true);
  }

  static String get kodiDataPath => p.join(dir.path, 'kodi');

  static File file(String name) => File(p.join(dir.path, name));

  static Future<dynamic> readJson(String name) async {
    try {
      final f = file(name);
      if (!await f.exists()) return null;
      return jsonDecode(await f.readAsString());
    } catch (_) {
      return null;
    }
  }

  /// Writes are queued so rapid saves (sliders, imports, session updates)
  /// never race each other for the same temp file.
  static Future<void> _writeQueue = Future<void>.value();
  static int _tmpSeq = 0;

  /// Atomic write (temp file + rename) so a crash never leaves half a file.
  static Future<void> writeJson(String name, Object data) {
    final encoded = jsonEncode(data);
    final job = _writeQueue.catchError((_) {}).then((_) async {
      final f = file(name);
      final tmp = File('${f.path}.${_tmpSeq++}.tmp');
      await tmp.writeAsString(encoded, flush: true);
      await tmp.rename(f.path);
    });
    _writeQueue = job;
    return job;
  }
}
