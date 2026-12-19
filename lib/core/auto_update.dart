import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import 'updater.dart';

/// Handles automatic download and installation of updates on desktop platforms.
class AutoUpdater {
  static const _owner = 'Luke133yt';
  static const _repo = 'CRTodi';

  /// Downloads and installs the latest update.
  ///
  /// On Windows, downloads the Inno Setup installer and runs it silently.
  /// On Linux/macOS, downloads the archive and replaces the app (requires manual restart).
  /// Returns true if update was started, false if no update available or error.
  static Future<bool> downloadAndInstall({http.Client? client}) async {
    if (!Platform.isWindows && !Platform.isLinux && !Platform.isMacOS) {
      return false; // Auto-update only supported on desktop
    }

    final update = await fetchLatestUpdate(client: client);
    if (update == null) return false;

    final c = client ?? http.Client();
    try {
      if (Platform.isWindows) {
        return await _installWindows(update, c);
      } else if (Platform.isLinux) {
        return await _installLinux(update, c);
      } else if (Platform.isMacOS) {
        return await _installMacOS(update, c);
      }
    } finally {
      if (client == null) c.close();
    }
    return false;
  }

  static Future<bool> _installWindows(UpdateInfo update, http.Client c) async {
    // Find the Windows installer asset
    final assets = await _fetchReleaseAssets(update.tag, c);
    final installerAsset = assets.firstWhere(
      (a) => a.name.endsWith('-windows-x64-setup.exe'),
      orElse: () => assets.firstWhere(
        (a) => a.name.endsWith('-windows-x64.zip'),
        orElse: () => throw 'No Windows asset found',
      ),
    );

    final tempDir = await getTemporaryDirectory();
    final installerPath = path.join(tempDir.path, installerAsset.name);

    // Download installer
    final req = await c.get(Uri.parse(installerAsset.url), headers: {'Accept': 'application/octet-stream'});
    if (req.statusCode != 200) return false;
    await File(installerPath).writeAsBytes(req.bodyBytes);

    // Run Inno Setup installer silently
    // /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /CLOSEAPPLICATIONS /RESTARTAPPLICATIONS
    final result = await Process.run(installerPath, [
      '/VERYSILENT',
      '/SUPPRESSMSGBOXES',
      '/NORESTART',
      '/CLOSEAPPLICATIONS',
      '/RESTARTAPPLICATIONS',
    ], runInShell: true);

    return result.exitCode == 0;
  }

  static Future<bool> _installLinux(UpdateInfo update, http.Client c) async {
    // Download and extract tar.gz, replace current executable
    // This is a simplified version - in production you'd want more robust handling
    final assets = await _fetchReleaseAssets(update.tag, c);
    final asset = assets.firstWhere(
      (a) => a.name.endsWith('-linux-x64.tar.gz'),
      orElse: () => throw 'No Linux asset found',
    );

    final tempDir = await getTemporaryDirectory();
    final archivePath = path.join(tempDir.path, asset.name);

    final req = await c.get(Uri.parse(asset.url), headers: {'Accept': 'application/octet-stream'});
    if (req.statusCode != 200) return false;
    await File(archivePath).writeAsBytes(req.bodyBytes);

    // Extract using tar
    final exeDir = path.dirname(Platform.resolvedExecutable);
    final result = await Process.run('tar', ['-xzf', archivePath, '-C', exeDir, '--strip-components=1']);
    return result.exitCode == 0;
  }

  static Future<bool> _installMacOS(UpdateInfo update, http.Client c) async {
    // Download and extract zip, replace .app
    final assets = await _fetchReleaseAssets(update.tag, c);
    final asset = assets.firstWhere(
      (a) => a.name.endsWith('-macos.zip'),
      orElse: () => throw 'No macOS asset found',
    );

    final tempDir = await getTemporaryDirectory();
    final archivePath = path.join(tempDir.path, asset.name);

    final req = await c.get(Uri.parse(asset.url), headers: {'Accept': 'application/octet-stream'});
    if (req.statusCode != 200) return false;
    await File(archivePath).writeAsBytes(req.bodyBytes);

    // Extract using ditto
    final exeDir = path.dirname(Platform.resolvedExecutable);
    final appName = path.basename(exeDir);
    final result = await Process.run('ditto', ['-x', '-k', archivePath, exeDir]);
    return result.exitCode == 0;
  }

  static Future<List<_Asset>> _fetchReleaseAssets(String tag, http.Client c) async {
    final r = await c.get(
      Uri.https('api.github.com', '/repos/$_owner/$_repo/releases/tags/$tag'),
      headers: {'Accept': 'application/vnd.github+json'},
    );
    if (r.statusCode != 200) throw 'Failed to fetch release assets';
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    final assets = (j['assets'] as List? ?? const []).cast<Map>();
    return assets.map((a) => _Asset(
      name: a['name'] as String,
      url: a['browser_download_url'] as String,
    )).toList();
  }
}

class _Asset {
  final String name;
  final String url;
  const _Asset({required this.name, required this.url});
}