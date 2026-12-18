import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/i18n.dart';
import '../core/settings.dart';
import '../sync/sync_service.dart';
import '../ui/dialogs.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

/// Sync watch history between devices on the same network. The service only
/// runs while this screen is open, so both devices must be here at once.
class SyncScreen extends StatefulWidget {
  const SyncScreen({super.key});

  @override
  State<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends State<SyncScreen> {
  late final SyncService _sync;
  String _status = '';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _sync = context.read<SyncService>();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _sync.start();
      await _sync.discover();
    });
  }

  @override
  void dispose() {
    _sync.stop();
    super.dispose();
  }

  Future<void> _do(SyncDevice d, bool send) async {
    final code = await promptText(context,
        title: context.tr('Code shown on {name}', {'name': d.name}),
        hint: '1234',
        numeric: true);
    if (code == null || code.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _status = '';
    });
    final r = send ? await _sync.push(d, code.trim()) : await _sync.pull(d, code.trim());
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = r.ok
          ? context.tr('Done: {h} history items, {c} channels updated',
              {'h': '${r.historyChanged}', 'c': '${r.channelsChanged}'})
          : r.message;
    });
  }

  Future<void> _manual() async {
    final a = await promptText(context,
        title: context.tr('Other device address'), hint: '192.168.1.20');
    if (a == null) return;
    final err = await _sync.addByAddress(a);
    if (err != null && mounted) showNotice(context, err);
  }

  @override
  Widget build(BuildContext context) {
    final sync = context.watch<SyncService>();
    final settings = context.watch<AppSettings>();
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('Sync history'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
              color: CrtColors.surface, borderRadius: BorderRadius.circular(16)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(settings.deviceName,
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text(sync.localAddresses.join('  ·  '),
                style: const TextStyle(color: CrtColors.textDim)),
            const SizedBox(height: 10),
            Text(context.tr('Your code'),
                style: const TextStyle(color: CrtColors.textDim)),
            Text(sync.running ? sync.code : '----',
                style: const TextStyle(
                    fontSize: 38,
                    letterSpacing: 8,
                    fontWeight: FontWeight.w900,
                    color: CrtColors.accent)),
            if (sync.error != null)
              Text(sync.error!, style: const TextStyle(color: CrtColors.danger)),
          ]),
        ),
        const SizedBox(height: 10),
        Text(
            context.tr(
                'Open this screen on both devices. Pick a device below, type the code shown on THAT device, and choose the direction.'),
            style: const TextStyle(color: CrtColors.textDim)),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(
              child: Text(context.tr('Devices on this network'),
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800))),
          sync.scanning
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : IconButton(
                  tooltip: context.tr('Scan'),
                  onPressed: _sync.discover,
                  icon: const Icon(Icons.radar)),
          IconButton(
              tooltip: context.tr('Add by IP address'),
              onPressed: _manual,
              icon: const Icon(Icons.add_link)),
        ]),
        if (sync.devices.isEmpty)
          Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Text(context.tr('No other device found yet.'),
                  style: const TextStyle(color: CrtColors.textDim))),
        for (final d in sync.devices)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(d.name,
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                Text('${d.host}  ${d.platform}',
                    style: const TextStyle(color: CrtColors.textDim, fontSize: 12)),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  FilledButton.icon(
                      onPressed: _busy ? null : () => _do(d, true),
                      icon: const Icon(Icons.arrow_forward),
                      label: Text(context.tr('Send my progress'))),
                  OutlinedButton.icon(
                      onPressed: _busy ? null : () => _do(d, false),
                      icon: const Icon(Icons.arrow_back),
                      label: Text(context.tr('Get their progress'))),
                ]),
              ]),
            ),
          ),
        if (_busy) const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator()),
        if (_status.isNotEmpty)
          Padding(padding: const EdgeInsets.all(12), child: Text(_status)),
        SwitchListTile(
          title: Text(context.tr('Also sync my YourTV channels')),
          value: settings.syncYourTv,
          onChanged: (v) => settings.update(() => settings.syncYourTv = v),
        ),
      ]),
    );
  }
}
