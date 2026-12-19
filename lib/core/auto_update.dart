import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import 'updater.dart';

/// Stage of an in-app update installation.
enum UpdateStage { checking, downloading, installing, done }

/// Progress reported while the in-app updater runs.
class UpdateProgress {
  final UpdateStage stage;
  final int received;
  final int total;
  final String assetName;

  const UpdateProgress({
    required this.stage,
    this.received = 0,
    this.total = 0,
    this.assetName = '',
  });

  /// 0..1 while downloading with a known size, null for indeterminate phases.
  double? get fraction {
    if (stage != UpdateStage.downloading || total <= 0) return null;
    return (received / total).clamp(0.0, 1.0).toDouble();
  }
}

/// Handles automatic download and installation of updates on desktop platforms.
class AutoUpdater {
  static const _owner = 'Luke133yt';
  static const _repo = 'CRTodi';

  /// Downloads and installs [update] (or the latest update when omitted).
  ///
  /// On Windows, streams the Inno Setup installer to a temp file, runs it
  /// silently and lets it relaunch the updated app. On Linux/macOS it streams
  /// and extracts the release archive. [onProgress] reports download bytes,
  /// install stages and errors are thrown as exceptions.
  static Future<bool> downloadAndInstall({
    http.Client? client,
    UpdateInfo? update,
    void Function(UpdateProgress progress)? onProgress,
  }) async {
    if (!Platform.isWindows && !Platform.isLinux && !Platform.isMacOS) {
      return false; // Auto-update only supported on desktop
    }

    onProgress?.call(const UpdateProgress(stage: UpdateStage.checking));
    final target = update ?? await fetchLatestUpdate(client: client);
    if (target == null) return false;

    final c = client ?? http.Client();
    try {
      if (Platform.isWindows) {
        return await _installWindows(target, c, onProgress);
      } else if (Platform.isLinux) {
        return await _installLinux(target, c, onProgress);
      } else if (Platform.isMacOS) {
        return await _installMacOS(target, c, onProgress);
      }
    } finally {
      if (client == null) c.close();
    }
    return false;
  }

  static Future<bool> _installWindows(UpdateInfo update, http.Client c,
      void Function(UpdateProgress)? onProgress) async {
    final assets = await _fetchReleaseAssets(update.tag, c);
    final installerAsset = _firstAsset(assets, '-windows-x64-setup.exe');
    if (installerAsset == null) {
      throw 'No Windows installer was found for ${update.tag}.';
    }

    final tempDir = await getTemporaryDirectory();
    final installerPath = path.join(tempDir.path, installerAsset.name);
    await downloadAsset(installerAsset.url, installerPath, c,
        assetName: installerAsset.name, onProgress: onProgress);

    onProgress?.call(UpdateProgress(
        stage: UpdateStage.installing, assetName: installerAsset.name));

    // Silent Inno Setup install, closing the running app; its [Run] entry
    // relaunches the freshly installed app after the update completes.
    final result = await Process.run(installerPath, [
      '/VERYSILENT',
      '/SUPPRESSMSGBOXES',
      '/NORESTART',
      '/CLOSEAPPLICATIONS',
      '/FORCECLOSEAPPLICATIONS',
    ], runInShell: true);
    if (result.exitCode != 0) {
      throw 'The installer exited with code ${result.exitCode}.';
    }
    onProgress?.call(UpdateProgress(
        stage: UpdateStage.done, assetName: installerAsset.name));
    return true;
  }

  static Future<bool> _installLinux(UpdateInfo update, http.Client c,
      void Function(UpdateProgress)? onProgress) async {
    final assets = await _fetchReleaseAssets(update.tag, c);
    final asset = _firstAsset(assets, '-linux-x64.tar.gz');
    if (asset == null) {
      throw 'No Linux build was found for ${update.tag}.';
    }

    final tempDir = await getTemporaryDirectory();
    final archivePath = path.join(tempDir.path, asset.name);
    await downloadAsset(asset.url, archivePath, c,
        assetName: asset.name, onProgress: onProgress);

    onProgress?.call(
        UpdateProgress(stage: UpdateStage.installing, assetName: asset.name));
    final exeDir = path.dirname(Platform.resolvedExecutable);
    final result = await Process.run(
        'tar', ['-xzf', archivePath, '-C', exeDir, '--strip-components=1']);
    if (result.exitCode != 0) {
      throw 'Could not extract the update archive (code ${result.exitCode}).';
    }
    onProgress?.call(
        UpdateProgress(stage: UpdateStage.done, assetName: asset.name));
    return true;
  }

  static Future<bool> _installMacOS(UpdateInfo update, http.Client c,
      void Function(UpdateProgress)? onProgress) async {
    final assets = await _fetchReleaseAssets(update.tag, c);
    final asset = _firstAsset(assets, '-macos.zip');
    if (asset == null) {
      throw 'No macOS build was found for ${update.tag}.';
    }

    final tempDir = await getTemporaryDirectory();
    final archivePath = path.join(tempDir.path, asset.name);
    await downloadAsset(asset.url, archivePath, c,
        assetName: asset.name, onProgress: onProgress);

    onProgress?.call(
        UpdateProgress(stage: UpdateStage.installing, assetName: asset.name));
    final exeDir = path.dirname(Platform.resolvedExecutable);
    final result = await Process.run('ditto', ['-x', '-k', archivePath, exeDir]);
    if (result.exitCode != 0) {
      throw 'Could not extract the update archive (code ${result.exitCode}).';
    }
    onProgress?.call(
        UpdateProgress(stage: UpdateStage.done, assetName: asset.name));
    return true;
  }

  /// Streams [url] into [destPath], reporting download progress.
  static Future<void> downloadAsset(
    String url,
    String destPath,
    http.Client c, {
    String assetName = '',
    void Function(UpdateProgress progress)? onProgress,
  }) async {
    final req = http.Request('GET', Uri.parse(url));
    req.headers['Accept'] = 'application/octet-stream';
    req.headers['User-Agent'] = 'CRTodi-Update';
    final resp = await c.send(req).timeout(const Duration(seconds: 30));
    if (resp.statusCode != 200) {
      try {
        await resp.stream.drain<void>();
      } catch (_) {}
      throw 'Download failed (HTTP ${resp.statusCode}).';
    }
    final total = resp.contentLength ?? 0;
    var received = 0;
    final file = File(destPath);
    final raf = await file.open(mode: FileMode.write);
    var lastReport = DateTime.fromMillisecondsSinceEpoch(0);
    try {
      await for (final chunk in resp.stream.timeout(const Duration(seconds: 60))) {
        await raf.writeFrom(chunk);
        received += chunk.length;
        final now = DateTime.now();
        if (now.difference(lastReport) >= const Duration(milliseconds: 100)) {
          lastReport = now;
          onProgress?.call(UpdateProgress(
            stage: UpdateStage.downloading,
            received: received,
            total: total,
            assetName: assetName,
          ));
        }
      }
      await raf.flush();
      await raf.close();
      onProgress?.call(UpdateProgress(
        stage: UpdateStage.downloading,
        received: received,
        total: total,
        assetName: assetName,
      ));
    } catch (_) {
      try {
        await raf.close();
      } catch (_) {}
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {}
      rethrow;
    }
  }

  static _Asset? _firstAsset(List<_Asset> assets, String suffix) {
    for (final a in assets) {
      if (a.name.endsWith(suffix)) return a;
    }
    return null;
  }

  static Future<List<_Asset>> _fetchReleaseAssets(String tag, http.Client c) async {
    final r = await c.get(
      Uri.https('api.github.com', '/repos/$_owner/$_repo/releases/tags/$tag'),
      headers: {'Accept': 'application/vnd.github+json'},
    );
    if (r.statusCode != 200) throw 'Failed to fetch release assets';
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    final assets = (j['assets'] as List? ?? const []).cast<Map>();
    return assets
        .map((a) => _Asset(
              name: a['name'] as String,
              url: a['browser_download_url'] as String,
            ))
        .toList();
  }
}

class _Asset {
  final String name;
  final String url;
  const _Asset({required this.name, required this.url});
}
