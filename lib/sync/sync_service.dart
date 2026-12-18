import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/platform_info.dart';
import '../core/settings.dart';
import '../library/history.dart';
import '../yourtv/yourtv_store.dart';

class SyncDevice {
  final String id;
  final String name;
  final String host;
  final int port;
  final String platform;
  SyncDevice(
      {required this.id,
      required this.name,
      required this.host,
      required this.port,
      this.platform = ''});

  Uri uri(String path) => Uri.parse('http://$host:$port$path');
}

class SyncResult {
  final bool ok;
  final String message;
  final int historyChanged;
  final int channelsChanged;
  SyncResult(this.ok, this.message, {this.historyChanged = 0, this.channelsChanged = 0});
}

/// Syncs watch history (and optionally the YourTV guide) between two CRTodi
/// apps on the same Wi-Fi/LAN.
///
/// The server only runs while the Sync screen is open, so BOTH devices must be
/// on that screen. Every device shows a 4 digit code; whoever wants to send or
/// fetch data must type the code of the OTHER device.
class SyncService extends ChangeNotifier {
  static const httpPort = 48765;
  static const udpPort = 48766;

  final HistoryStore history;
  final YourTvStore yourtv;
  final AppSettings settings;
  SyncService(this.history, this.yourtv, this.settings);

  HttpServer? _http;
  RawDatagramSocket? _udp;
  bool running = false;
  String? error;
  String code = '';
  List<SyncDevice> devices = [];
  List<String> localAddresses = [];
  bool scanning = false;
  String lastEvent = '';

  // ----------------------------------------------------------------- server
  Future<void> start() async {
    if (running) return;
    error = null;
    code = (1000 + Random.secure().nextInt(9000)).toString();
    try {
      _http = await HttpServer.bind(InternetAddress.anyIPv4, httpPort, shared: false);
      _http!.listen(_onRequest, onError: (_) {});
    } catch (e) {
      error = 'Could not open port $httpPort: $e';
      notifyListeners();
      return;
    }
    try {
      _udp = await RawDatagramSocket.bind(InternetAddress.anyIPv4, udpPort,
          reuseAddress: true);
      _udp!.broadcastEnabled = true;
      _udp!.listen(_onDatagram);
    } catch (_) {
      // discovery is optional: devices can still be added by IP address
      _udp = null;
    }
    running = true;
    await _refreshAddresses();
    notifyListeners();
  }

  Future<void> stop() async {
    running = false;
    _udp?.close();
    _udp = null;
    await _http?.close(force: true);
    _http = null;
    devices = [];
    scanning = false;
  }

  Future<void> _refreshAddresses() async {
    try {
      final ifs = await NetworkInterface.list(
          type: InternetAddressType.IPv4, includeLoopback: false);
      localAddresses = [for (final i in ifs) for (final a in i.addresses) a.address];
    } catch (_) {
      localAddresses = [];
    }
  }

  Map<String, dynamic> _hello() => {
        'app': 'crtodi',
        'id': settings.deviceId,
        'name': settings.deviceName,
        'port': httpPort,
        'platform': PlatformInfo.isTv
            ? 'tv'
            : (Platform.isAndroid ? 'phone' : 'computer'),
      };

  void _onDatagram(RawSocketEvent e) {
    if (e != RawSocketEvent.read) return;
    final d = _udp?.receive();
    if (d == null) return;
    if (utf8.decode(d.data, allowMalformed: true).trim() != 'CRTODI?') return;
    _udp?.send(utf8.encode(jsonEncode(_hello())), d.address, d.port);
  }

  Future<void> _onRequest(HttpRequest req) async {
    final res = req.response;
    try {
      if (req.method == 'GET' && req.uri.path == '/hello') {
        _json(res, 200, _hello());
        return;
      }
      if (req.headers.value('x-sync-code') != code) {
        _json(res, 403, {'error': 'wrong code'});
        return;
      }
      if (req.method == 'GET' && req.uri.path == '/export') {
        _json(res, 200, _payload());
        lastEvent = 'Another device fetched your data';
        notifyListeners();
        return;
      }
      if (req.method == 'POST' && req.uri.path == '/import') {
        final body = await utf8.decoder.bind(req).join();
        final data = Map<String, dynamic>.from(jsonDecode(body) as Map);
        final r = _apply(data);
        lastEvent = 'Received: ${r.historyChanged} history entries, '
            '${r.channelsChanged} channels';
        notifyListeners();
        _json(res, 200, {
          'history': r.historyChanged,
          'channels': r.channelsChanged,
        });
        return;
      }
      _json(res, 404, {'error': 'not found'});
    } catch (e) {
      try {
        _json(res, 500, {'error': '$e'});
      } catch (_) {}
    }
  }

  void _json(HttpResponse res, int status, Object body) {
    res.statusCode = status;
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(body));
    res.close();
  }

  Map<String, dynamic> _payload() => {
        'from': settings.deviceName,
        'history': history.exportJson(),
        if (settings.syncYourTv) 'yourtv': yourtv.exportBackup(),
      };

  SyncResult _apply(Map<String, dynamic> data) {
    final h = history.merge((data['history'] as List?) ?? const []);
    var c = 0;
    final y = data['yourtv'];
    if (settings.syncYourTv && y is Map) {
      try {
        c = yourtv.importBackup(Map<String, dynamic>.from(y));
      } catch (_) {}
    }
    return SyncResult(true, 'ok', historyChanged: h, channelsChanged: c);
  }

  // --------------------------------------------------------------- discovery
  Future<void> discover() async {
    if (scanning) return;
    scanning = true;
    notifyListeners();
    final found = <String, SyncDevice>{};
    RawDatagramSocket? sock;
    try {
      sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      sock.broadcastEnabled = true;
      sock.listen((e) {
        if (e != RawSocketEvent.read) return;
        final d = sock?.receive();
        if (d == null) return;
        try {
          final j = Map<String, dynamic>.from(
              jsonDecode(utf8.decode(d.data)) as Map);
          if (j['app'] != 'crtodi' || j['id'] == settings.deviceId) return;
          found[j['id'] as String] = SyncDevice(
            id: j['id'] as String,
            name: (j['name'] as String?) ?? d.address.address,
            host: d.address.address,
            port: (j['port'] as num?)?.toInt() ?? httpPort,
            platform: (j['platform'] as String?) ?? '',
          );
        } catch (_) {}
      });
      final msg = utf8.encode('CRTODI?');
      sock.send(msg, InternetAddress('255.255.255.255'), udpPort);
      // directed broadcast of every local /24, some routers drop 255.255.255.255
      for (final a in localAddresses) {
        final p = a.split('.');
        if (p.length == 4) {
          sock.send(msg, InternetAddress('${p[0]}.${p[1]}.${p[2]}.255'), udpPort);
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 2500));
    } catch (_) {
      // ignore: discovery is best effort
    } finally {
      sock?.close();
    }
    for (final d in devices) {
      found.putIfAbsent(d.id, () => d); // keep manually added devices
    }
    devices = found.values.toList()..sort((a, b) => a.name.compareTo(b.name));
    scanning = false;
    notifyListeners();
  }

  /// Adds a device typed in by IP address (when broadcast is blocked).
  Future<String?> addByAddress(String address) async {
    final a = address.trim();
    if (a.isEmpty) return 'Enter an address';
    final host = a.contains(':') ? a.split(':').first : a;
    final port = a.contains(':') ? int.tryParse(a.split(':').last) ?? httpPort : httpPort;
    try {
      final r = await http
          .get(Uri.parse('http://$host:$port/hello'))
          .timeout(const Duration(seconds: 4));
      final j = Map<String, dynamic>.from(jsonDecode(r.body) as Map);
      if (j['app'] != 'crtodi') return 'That is not a CRTodi device';
      devices = [
        ...devices.where((d) => d.id != j['id']),
        SyncDevice(
          id: j['id'] as String,
          name: (j['name'] as String?) ?? host,
          host: host,
          port: port,
          platform: (j['platform'] as String?) ?? '',
        ),
      ];
      notifyListeners();
      return null;
    } catch (_) {
      return 'No CRTodi device found at $host (is its Sync screen open?)';
    }
  }

  // ------------------------------------------------------------------ actions
  /// Send this device's data to [d] (it merges it, newest entry wins).
  Future<SyncResult> push(SyncDevice d, String theirCode) async {
    try {
      final r = await http
          .post(d.uri('/import'),
              headers: {'X-Sync-Code': theirCode.trim(), 'Content-Type': 'application/json'},
              body: jsonEncode(_payload()))
          .timeout(const Duration(seconds: 30));
      if (r.statusCode == 403) return SyncResult(false, 'Wrong code');
      if (r.statusCode != 200) return SyncResult(false, 'Error ${r.statusCode}');
      final j = Map<String, dynamic>.from(jsonDecode(r.body) as Map);
      return SyncResult(true, 'ok',
          historyChanged: (j['history'] as num?)?.toInt() ?? 0,
          channelsChanged: (j['channels'] as num?)?.toInt() ?? 0);
    } catch (e) {
      return SyncResult(false, 'Could not reach ${d.name}');
    }
  }

  /// Fetch [d]'s data and merge it here.
  Future<SyncResult> pull(SyncDevice d, String theirCode) async {
    try {
      final r = await http
          .get(d.uri('/export'), headers: {'X-Sync-Code': theirCode.trim()})
          .timeout(const Duration(seconds: 30));
      if (r.statusCode == 403) return SyncResult(false, 'Wrong code');
      if (r.statusCode != 200) return SyncResult(false, 'Error ${r.statusCode}');
      final data = Map<String, dynamic>.from(
          jsonDecode(utf8.decode(r.bodyBytes)) as Map);
      return _apply(data);
    } catch (e) {
      return SyncResult(false, 'Could not reach ${d.name}');
    }
  }
}
