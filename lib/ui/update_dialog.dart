import 'package:flutter/material.dart';

import '../core/i18n.dart';
import '../core/links.dart';
import '../core/updater.dart';
import 'theme.dart';

/// Shows the "new release available" popup. When accepted, opens the GitHub
/// release page in the system browser (or shows the URL if that fails).
Future<void> showUpdateDialog(BuildContext context, UpdateInfo u) async {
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
