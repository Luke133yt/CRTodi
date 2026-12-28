import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:serious_python/serious_python.dart';

import '../core/platform_info.dart';
import '../core/storage.dart';
import 'models.dart';

typedef DialogHandler = Future<dynamic> Function(Map<String, dynamic> dialog);
typedef NoticeHandler = void Function(String heading, String message);

class AddonException implements Exception {
  final String message;
  AddonException(this.message);
  @override
  String toString() => message;
}

/// Cancels a running add-on call (back button while an add-on is thinking).
class CancelToken {
  bool cancelled = false;
  void cancel() => cancelled = true;
}

/// Talks to the embedded Python add-on host (a tiny HTTP server on 127.0.0.1).
class AddonHost extends ChangeNotifier {
  late int _port;
  late String _token;
  final http.Client _client = http.Client();
  Process? _devProcess;

  bool ready = false;
  String? startError;
  List<AddonInfo> addons = [];

  /// Set by the UI: shows add-on dialogs (select / input / yes-no ...).
  DialogHandler? dialogHandler;
  NoticeHandler? noticeHandler;

  List<AddonInfo> get videoAddons => addons
      .where((a) => a.runnable && (a.provides.isEmpty || a.provides.contains('video')))
      .toList();

  AddonInfo? byId(String id) {
    for (final a in addons) {
      if (a.id == id) return a;
    }
    return null;
  }

  // ------------------------------------------------------------------ start
    String _devLog = '';

  Future<void> start() async {
    final ext = Platform.environment['CRTODI_EXTERNAL_PORT'];
    if (ext != null) {
      // Debug mode: a host started by hand (python python_host\main.py) with
      // CRTODI_PORT=<ext> and CRTODI_TOKEN=<token> in its environment.
      _port = int.parse(ext);
      _token = Platform.environment['CRTODI_TOKEN'] ?? 'dev';
      ready = await _waitForPing(const Duration(seconds: 8));
      if (ready) {
        await refreshAddons();
      } else {
        startError = 'No add-on host answered on port $ext.';
      }
      notifyListeners();
      return;
    }

    final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _port = s.port;
    await s.close();
    final rnd = Random.secure();
    _token = List.generate(24, (_) => rnd.nextInt(16).toRadixString(16)).join();
    final env = {
      'CRTODI_DATA': Storage.kodiDataPath,
      'CRTODI_PORT': '$_port',
      'CRTODI_TOKEN': _token,
      // Some add-ons show a Kodi-only "report this issue" prompt after a
      // recoverable source failure. On a phone this modal can obscure the
      // player even when the add-on successfully falls back to another source.
      'CRTODI_MOBILE': PlatformInfo.isPhone ? '1' : '0',
    };

    var tried = '';
    // Desktop: if python_host/ is next to the project, use the system Python.
    if (PlatformInfo.isDesktop && await _startDevHost(env)) {
      ready = await _waitForPing(const Duration(seconds: 30));
      tried = 'system Python';
    }
    if (!ready) {
      try {
        // Not awaited on purpose: the Python program blocks (HTTP server).
        unawaited(SeriousPython.run(appFileName: 'main.py', environmentVariables: env)
            .catchError((Object e) {
          debugPrint('serious_python: $e');
          _devLog += '\nserious_python: $e';
          return null;
        }));
      } catch (e) {
        _devLog += '\nserious_python unavailable: $e';
      }
      ready = await _waitForPing(const Duration(seconds: 25));
      tried = tried.isEmpty ? 'embedded Python' : '$tried + embedded Python';
    }
    if (!ready) {
      startError = 'The add-on engine did not start (tried: $tried).'
          '${_devLog.trim().isEmpty ? '' : '\n${_devLog.trim()}'}';
      debugPrint(startError);
    } else {
      await refreshAddons();
    }
    notifyListeners();
  }

  /// Desktop development: run python_host/main.py with the system Python.
  Future<bool> _startDevHost(Map<String, String> env) async {
    final candidates = <String>[
      if (Platform.environment['CRTODI_HOST_DIR'] != null)
        Platform.environment['CRTODI_HOST_DIR']!,
      'python_host',
      '../python_host',
      '${File(Platform.resolvedExecutable).parent.path}/python_host',
    ];
    String? script;
    for (final c in candidates) {
      final f = File('$c/main.py');
      if (await f.exists()) {
        script = f.absolute.path;
        break;
      }
    }
    if (script == null) {
      _devLog += '\npython_host/main.py not found (cwd: ${Directory.current.path})';
      return false;
    }
    for (final py in Platform.isWindows ? ['python', 'py'] : ['python3', 'python']) {
      try {
        final proc = await Process.start(py, [script], environment: env);
        _devProcess = proc;
        void grab(List<int> d) {
          if (_devLog.length < 4000) _devLog += utf8.decode(d, allowMalformed: true);
        }
        proc.stdout.listen(grab);
        proc.stderr.listen(grab);
        proc.exitCode.then((c) => _devLog += '\n[$py exited with code $c]');
        return true;
      } catch (e) {
        _devLog += '\ncannot run "$py": $e';
      }
    }
    return false;
  }

  Future<bool> _waitForPing(Duration timeout) async {
    final end = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(end)) {
      try {
        await _get('/ping', timeout: const Duration(seconds: 2));
        return true;
      } catch (_) {
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
    }
    return false;
  }

  void stop() {
    _devProcess?.kill();
  }

  // ------------------------------------------------------------------- http
  Map<String, String> get _headers =>
      {'X-CRTodi-Token': _token, 'Content-Type': 'application/json'};

  Future<Map<String, dynamic>> _get(String path,
      {Duration timeout = const Duration(seconds: 60)}) async {
    final r = await _client
        .get(Uri.parse('http://127.0.0.1:$_port$path'), headers: _headers)
        .timeout(timeout);
    return _decode(r);
  }

  Future<Map<String, dynamic>> _post(String path, Map<String, dynamic> body,
      {Duration timeout = const Duration(minutes: 5)}) async {
    final r = await _client
        .post(Uri.parse('http://127.0.0.1:$_port$path'),
            headers: _headers, body: jsonEncode(body))
        .timeout(timeout);
    return _decode(r);
  }

  Map<String, dynamic> _decode(http.Response r) {
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    if (r.statusCode != 200) {
      throw AddonException(
          (j is Map ? j['error'] : null)?.toString() ?? 'HTTP ${r.statusCode}');
    }
    return Map<String, dynamic>.from(j as Map);
  }

  // ----------------------------------------------------------------- addons
  Future<void> refreshAddons() async {
    final j = await _get('/addons');
    addons = [
      for (final a in (j['addons'] as List))
        AddonInfo.fromJson(Map<String, dynamic>.from(a as Map))
    ];
    notifyListeners();
  }

  /// Installs a zip (add-on or repository). Returns the installed add-on's name
  /// plus any dependencies that are still missing.
  Future<({String name, List<String> missing, bool isRepo})> installZip(
      {String? path, String? url}) async {
    final j = await _post('/addons/install_zip', {
      if (path != null) 'path': path,
      if (url != null) 'url': url,
    });
    await refreshAddons();
    final a = Map<String, dynamic>.from(j['addon'] as Map);
    return (
      name: (a['name'] as String?) ?? (a['id'] as String),
      missing: List<String>.from(j['missing'] ?? const []),
      isRepo: j['repo'] != null,
    );
  }

  Future<void> removeAddon(String id) async {
    await _post('/addons/remove', {'id': id});
    await refreshAddons();
  }

  Future<List<SettingDef>> settingDefs(String id) async {
    final j = await _get('/addons/$id/settings');
    return [
      for (final d in (j['definitions'] as List))
        SettingDef.fromJson(Map<String, dynamic>.from(d as Map))
    ];
  }

  Future<Map<String, String>> settingValues(String id) async {
    final j = await _get('/addons/$id/settings');
    return {
      for (final e in (j['values'] as Map).entries)
        e.key.toString(): e.value.toString()
    };
  }

  Future<void> saveSettings(String id, Map<String, String> values) =>
      _post('/addons/$id/settings', {'values': values});

  // ----------------------------------------------------------- repositories
  Future<List<RepoInfo>> repos() async {
    final j = await _get('/repos');
    return [
      for (final r in (j['repos'] as List))
        RepoInfo.fromJson(Map<String, dynamic>.from(r as Map))
    ];
  }

  Future<void> addRepoZip({String? path, String? url}) async {
    await _post('/repos/add', {
      if (path != null) 'path': path,
      if (url != null) 'url': url,
    });
    await refreshAddons();
  }

  Future<void> addRepoManual(String name, String infoUrl, String dataDir) =>
      _post('/repos/add', {'name': name, 'info': infoUrl, 'datadir': dataDir});

  Future<void> removeRepo(String id) => _post('/repos/remove', {'id': id});

  Future<({List<RepoAddon> results, List<String> errors})> searchRepos(
      String query, String kind) async {
    final j = await _get(
        '/repos/search?q=${Uri.encodeQueryComponent(query)}&kind=$kind',
        timeout: const Duration(minutes: 3));
    return (
      results: [
        for (final r in (j['results'] as List))
          RepoAddon.fromJson(Map<String, dynamic>.from(r as Map))
      ],
      errors: List<String>.from(j['errors'] ?? const []),
    );
  }

  Future<({List<String> installed, List<String> unresolved})> installFromRepo(
      String id) async {
    final j = await _post('/repos/install', {'id': id});
    await refreshAddons();
    return (
      installed: List<String>.from(j['installed'] ?? const []),
      unresolved: List<String>.from(j['unresolved'] ?? const []),
    );
  }

  Future<List<String>> hostLog() async {
    final j = await _get('/log');
    return List<String>.from(j['lines'] ?? const []);
  }

  // ------------------------------------------------------------ plugin calls
  /// Runs a plugin:// URL. Add-on dialogs are forwarded to [dialogHandler]
  /// unless [dialogAuto] answers them programmatically (background searches).
  Future<AddonResult> open(String url,
      {CancelToken? cancel,
      Future<dynamic> Function(Map<String, dynamic>)? dialogAuto}) async {
    final String sid;
    try {
      sid = (await _post('/plugin/open', {'url': url},
          timeout: const Duration(seconds: 20)))['session'] as String;
    } catch (e) {
      return AddonResult.error('$e');
    }
    final started = DateTime.now();
    while (true) {
      if (cancel?.cancelled ?? false) {
        unawaited(_post('/session/$sid/cancel', {}).catchError((Object _) => <String, dynamic>{}));
        return AddonResult.error('Cancelled', 'cancelled');
      }
      Map<String, dynamic> snap;
      try {
        snap = await _get('/session/$sid/poll?wait=3',
            timeout: const Duration(seconds: 20));
      } catch (e) {
        if (DateTime.now().difference(started).inMinutes > 20) {
          return AddonResult.error('$e');
        }
        continue;
      }
      for (final n in (snap['notifications'] as List? ?? const [])) {
        final m = Map<String, dynamic>.from(n as Map);
        noticeHandler?.call('${m['heading'] ?? ''}', '${m['message'] ?? ''}');
      }
      final state = snap['state'];
      if (state == 'done') {
        return AddonResult.fromJson(
            Map<String, dynamic>.from(snap['result'] as Map));
      }
      if (state == 'dialog') {
        final d = Map<String, dynamic>.from(snap['dialog'] as Map);
        dynamic answer;
        try {
          if (dialogAuto != null) {
            answer = await dialogAuto(d);
          } else {
            answer = await dialogHandler?.call(d);
          }
        } catch (_) {}
        await _post('/session/$sid/answer',
            {'dialog_id': d['id'], 'value': answer});
      }
    }
  }
}
