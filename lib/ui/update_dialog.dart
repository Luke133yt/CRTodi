import 'dart:io';

import 'package:flutter/material.dart';

import '../core/auto_update.dart';
import '../core/i18n.dart';
import '../core/links.dart';
import '../core/platform_info.dart';
import '../core/updater.dart';
import 'theme.dart';

/// Shows the "new release available" popup.
///
/// On desktop the update is downloaded and installed in place with a live
/// progress bar. On mobile it opens the GitHub release page in the browser.
Future<void> showUpdateDialog(BuildContext context, UpdateInfo u,
    {bool autoStart = false}) async {
  if (PlatformInfo.isDesktop) {
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _DesktopUpdateDialog(update: u, autoStart: autoStart),
    );
    return;
  }
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(ctx.tr('A new version is available: {v}', {'v': u.version})),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (u.name.trim().isNotEmpty)
                Text(u.name.trim(),
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w700)),
              if (u.notes.trim().isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(u.notes.trim(),
                    style: const TextStyle(color: CrtColors.textDim)),
              ],
              const SizedBox(height: 12),
              Text(
                ctx.tr(
                    'Download the new version from the release page. Choose the full release if you need the ZIP add-on package.'),
                style: const TextStyle(color: CrtColors.textDim, fontSize: 12.5),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(ctx.tr('Later')),
        ),
        FilledButton.icon(
          autofocus: true,
          onPressed: () => Navigator.pop(ctx, true),
          icon: const Icon(Icons.download),
          label: Text(ctx.tr('Open release page')),
        ),
      ],
    ),
  );
  if (go != true || !context.mounted) return;
  final ok = await openExternalUrl(u.url);
  if (!ok && context.mounted) {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.tr('Open release page')),
        content: SelectableText(u.url),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(ctx),
            child: Text(ctx.tr('Close')),
          ),
        ],
      ),
    );
  }
}

class _DesktopUpdateDialog extends StatefulWidget {
  final UpdateInfo update;
  final bool autoStart;
  const _DesktopUpdateDialog({required this.update, required this.autoStart});

  @override
  State<_DesktopUpdateDialog> createState() => _DesktopUpdateDialogState();
}

class _DesktopUpdateDialogState extends State<_DesktopUpdateDialog> {
  bool _started = false;
  bool _done = false;
  String? _error;
  UpdateProgress? _progress;

  @override
  void initState() {
    super.initState();
    if (widget.autoStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _start();
      });
    }
  }

  Future<void> _start() async {
    if (_started) return;
    setState(() {
      _started = true;
      _done = false;
      _error = null;
      _progress = const UpdateProgress(stage: UpdateStage.checking);
    });
    try {
      final ok = await AutoUpdater.downloadAndInstall(
        update: widget.update,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      if (!mounted) return;
      if (!ok) {
        setState(() {
          _started = false;
          _error = context.tr('No update is available for this platform.');
        });
        return;
      }
      setState(() {
        _done = true;
        _progress = const UpdateProgress(stage: UpdateStage.done);
      });
      if (Platform.isWindows) {
        // The installer relaunches CRTodi; make sure the old instance exits
        // if it was not closed by the installer's Restart Manager.
        await Future<void>.delayed(const Duration(milliseconds: 900));
        exit(0);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _started = false;
        _error = '$e';
      });
    }
  }

  String _mb(int bytes) => '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';

  Widget _progressBlock(BuildContext context, UpdateProgress? p) {
    final stage = p?.stage ?? UpdateStage.checking;
    final downloading = stage == UpdateStage.downloading;
    final done = _done || stage == UpdateStage.done;
    final installing = stage == UpdateStage.installing;
    String label;
    if (done) {
      label = Platform.isWindows
          ? context.tr('Update installed. Restarting...')
          : context.tr('Update installed. Restart CRTodi to use the new version.');
    } else if (installing) {
      label = context.tr('Installing the update... The app will restart.');
    } else if (downloading) {
      label = context.tr('Downloading the update...');
    } else {
      label = context.tr('Checking for the update...');
    }
    final frac = p?.fraction;
    final received = p?.received ?? 0;
    final total = p?.total ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 10),
        Text(label,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
        const SizedBox(height: 10),
        LinearProgressIndicator(value: done ? 1.0 : frac, minHeight: 8),
        if (downloading && (received > 0 || total > 0)) ...[
          const SizedBox(height: 8),
          Text(
            total > 0
                ? '${_mb(received)} / ${_mb(total)} (${((received / total) * 100).clamp(0, 100).toStringAsFixed(0)}%)'
                : _mb(received),
            style: const TextStyle(color: CrtColors.textDim, fontSize: 12),
          ),
        ],
        if ((p?.assetName ?? '').isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(p!.assetName,
              style: const TextStyle(color: CrtColors.textDim, fontSize: 11)),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final busy = _started && !_done && _error == null;
    final p = _progress;
    final u = widget.update;
    final actions = <Widget>[];
    if (busy) {
      // Installation in progress: no dismiss action.
    } else if (_error != null) {
      actions.add(TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.tr('Close')),
      ));
      actions.add(FilledButton.icon(
        autofocus: true,
        onPressed: _start,
        icon: const Icon(Icons.refresh),
        label: Text(context.tr('Retry')),
      ));
    } else if (_done) {
      actions.add(FilledButton(
        autofocus: true,
        onPressed: () => Navigator.pop(context),
        child: Text(context.tr('Close')),
      ));
    } else if (!_started) {
      actions.add(TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.tr('Later')),
      ));
      actions.add(FilledButton.icon(
        autofocus: true,
        onPressed: _start,
        icon: const Icon(Icons.system_update),
        label: Text(context.tr('Update now')),
      ));
    }
    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        title: Text(
            context.tr('A new version is available: {v}', {'v': u.version})),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (u.name.trim().isNotEmpty)
                  Text(u.name.trim(),
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w700)),
                if (u.notes.trim().isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(u.notes.trim(),
                      style: const TextStyle(color: CrtColors.textDim)),
                ],
                if (!_started && !_done) ...[
                  const SizedBox(height: 12),
                  Text(
                    context.tr(
                        'Click Update now to download and install the new version. The app will restart automatically.'),
                    style: const TextStyle(color: CrtColors.textDim, fontSize: 12.5),
                  ),
                ],
                if (_started || _done) _progressBlock(context, p),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(_error!,
                      style: const TextStyle(color: CrtColors.danger)),
                ],
              ],
            ),
          ),
        ),
        actions: actions,
      ),
    );
  }
}
