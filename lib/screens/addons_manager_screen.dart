import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../addons/addon_host.dart';
import '../addons/models.dart';
import '../core/file_io.dart';
import '../core/i18n.dart';
import '../ui/dialogs.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';

/// Settings > Video add-ons: install from zip / URL / repository, configure,
/// remove.
class AddonsManagerScreen extends StatefulWidget {
  const AddonsManagerScreen({super.key});

  @override
  State<AddonsManagerScreen> createState() => _AddonsManagerScreenState();
}

class _AddonsManagerScreenState extends State<AddonsManagerScreen> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() job) async {
    setState(() => _busy = true);
    try {
      await job();
    } catch (e) {
      if (mounted) showNotice(context, '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _report(
      ({String name, List<String> missing, bool isRepo}) r) async {
    if (!mounted) return;
    var msg = r.isRepo
        ? context.tr('Repository "{n}" added', {'n': r.name})
        : context.tr('"{n}" installed', {'n': r.name});
    if (r.missing.isNotEmpty) {
      msg += '\n${context.tr('Missing dependencies')}: ${r.missing.join(', ')}';
    }
    showNotice(context, msg);
  }

  Future<void> _fromZip() async {
    // Multiple zips can be picked: they are installed in the chosen order
    // (for example a partial add-on zip followed by its complete zip).
    final paths = await FileIo.pickPaths(extensions: ['zip']);
    if (paths == null || paths.isEmpty || !mounted) return;
    final host = context.read<AddonHost>();
    await _run(() async {
      for (final path in paths) {
        final r = await host.installZip(path: path);
        if (mounted) _report(r);
      }
    });
  }

  Future<void> _fromUrl() async {
    final u = await promptText(context,
        title: context.tr('Add-on or repository .zip URL'), hint: 'https://...zip');
    if (u == null || u.trim().isEmpty || !mounted) return;
    final host = context.read<AddonHost>();
    await _run(() async => _report(await host.installZip(url: u.trim())));
  }

  Future<void> _search() async {
    final q = await promptText(context,
        title: context.tr('Search repositories'), hint: context.tr('name (empty = all)'));
    if (q == null || !mounted) return;
    final host = context.read<AddonHost>();
    await _run(() async {
      final r = await host.searchRepos(q.trim(), 'all');
      if (!mounted) return;
      if (r.results.isEmpty) {
        showNotice(
            context,
            r.errors.isNotEmpty
                ? r.errors.first
                : context.tr('Nothing found. Add a repository first.'));
        return;
      }
      final names = [
        for (final a in r.results)
          '${a.name} ${a.version}${a.installed ? '  ✓' : ''}',
      ];
      final i = await pickOne(context, context.tr('Install from repository'), names);
      if (i == null) return;
      final res = await host.installFromRepo(r.results[i].id);
      if (!mounted) return;
      var msg = context.tr('Installed: {l}', {'l': res.installed.join(', ')});
      if (res.unresolved.isNotEmpty) {
        msg += '\n${context.tr('Not found')}: ${res.unresolved.join(', ')}';
      }
      showNotice(context, msg);
    });
  }

  Future<void> _addRepo() async {
    final i = await pickOne(context, context.tr('Add repository'), [
      context.tr('From a .zip file'),
      context.tr('From a .zip URL'),
      context.tr('Manual (addons.xml URL)'),
      context.tr('Show added repositories'),
    ]);
    if (i == null || !mounted) return;
    final host = context.read<AddonHost>();
    switch (i) {
      case 0:
        final p = await FileIo.pickPath(extensions: ['zip']);
        if (p != null) await _run(() => host.addRepoZip(path: p));
        break;
      case 1:
        final u = await promptText(context, title: 'URL', hint: 'https://...zip');
        if (u != null && u.trim().isNotEmpty) {
          await _run(() => host.addRepoZip(url: u.trim()));
        }
        break;
      case 2:
        final name = await promptText(context, title: context.tr('Repository name'));
        if (name == null || !mounted) return;
        final info = await promptText(context, title: 'addons.xml URL');
        if (info == null || !mounted) return;
        final data = await promptText(context,
            title: context.tr('Data/zips base URL'), initial: info.replaceFirst(RegExp(r'addons\.xml$'), ''));
        if (data == null) return;
        await _run(() => host.addRepoManual(name, info, data));
        break;
      case 3:
        await _run(() async {
          final repos = await host.repos();
          if (!mounted) return;
          if (repos.isEmpty) {
            showNotice(context, context.tr('No repositories yet.'));
            return;
          }
          final j = await pickOne(context, context.tr('Tap to remove'),
              [for (final r in repos) r.name]);
          if (j != null) await host.removeRepo(repos[j].id);
        });
        break;
    }
    if (mounted) showNotice(context, context.tr('Done'));
  }

  @override
  Widget build(BuildContext context) {
    final host = context.watch<AddonHost>();
    final all = host.addons;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('Video add-ons'))),
      body: Stack(children: [
        ListView(padding: const EdgeInsets.only(bottom: 40), children: [
          if (!host.ready)
            ListTile(
              leading: const Icon(Icons.warning_amber, color: CrtColors.amber),
              title: Text(context.tr('The add-on engine is not running')),
              subtitle: Text(host.startError ?? ''),
            ),
          ListTile(
            autofocus: true,
            leading: const Icon(Icons.folder_zip),
            title: Text(context.tr('Install from .zip file')),
            onTap: host.ready && !_busy ? _fromZip : null,
          ),
          ListTile(
            leading: const Icon(Icons.link),
            title: Text(context.tr('Install from URL')),
            onTap: host.ready && !_busy ? _fromUrl : null,
          ),
          ListTile(
            leading: const Icon(Icons.search),
            title: Text(context.tr('Search and install from repositories')),
            onTap: host.ready && !_busy ? _search : null,
          ),
          ListTile(
            leading: const Icon(Icons.library_add),
            title: Text(context.tr('Add a repository')),
            onTap: host.ready && !_busy ? _addRepo : null,
          ),
          const Divider(),
          if (all.isEmpty)
            Padding(
                padding: const EdgeInsets.all(20),
                child: Text(context.tr('No add-ons installed.'),
                    style: const TextStyle(color: CrtColors.textDim))),
          for (final a in all) _tile(host, a),
        ]),
        if (_busy) const LinearProgressIndicator(),
      ]),
    );
  }

  Widget _tile(AddonHost host, AddonInfo a) {
    final problems = <String>[
      if (a.py2) context.tr('Python 2 add-on: not supported'),
      if (a.missing.isNotEmpty) '${context.tr('Missing')}: ${a.missing.join(', ')}',
    ];
    return ListTile(
      leading: SizedBox(
          width: 44,
          height: 44,
          child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: ArtImage(a.icon, icon: Icons.extension))),
      title: Text('${a.name}  v${a.version}', maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
          problems.isNotEmpty ? problems.join('\n') : (a.summary.isNotEmpty ? a.summary : a.id),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: problems.isNotEmpty ? CrtColors.amber : null)),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (a.missing.isNotEmpty)
          IconButton(
              tooltip: context.tr('Install missing add-ons'),
              icon: const Icon(Icons.download, color: CrtColors.amber),
              onPressed: () => _run(() async {
                    final failed = <String>[];
                    for (final id in a.missing) {
                      final r = await host.installFromRepo(id);
                      failed.addAll(r.unresolved);
                    }
                    if (!mounted) return;
                    showNotice(
                        context,
                        failed.isEmpty
                            ? context.tr('Done')
                            : context.tr(
                                'Could not install: {list}. Add the repository that provides them in Settings > Add-ons.',
                                {'list': failed.join(', ')}));
                  })),
        if (a.hasSettings)
          IconButton(
              tooltip: context.tr('Add-on settings'),
              icon: const Icon(Icons.tune),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => AddonSettingsScreen(addon: a)))),
        IconButton(
          tooltip: context.tr('Remove'),
          icon: const Icon(Icons.delete_outline),
          onPressed: () async {
            if (await confirm(context, context.tr('Remove "{n}"?', {'n': a.name}))) {
              await _run(() => host.removeAddon(a.id));
            }
          },
        ),
      ]),
    );
  }
}

/// Renders a Kodi add-on's settings.xml (text, password, bool, number, select).
class AddonSettingsScreen extends StatefulWidget {
  final AddonInfo addon;
  const AddonSettingsScreen({super.key, required this.addon});

  @override
  State<AddonSettingsScreen> createState() => _AddonSettingsScreenState();
}

class _AddonSettingsScreenState extends State<AddonSettingsScreen> {
  List<SettingDef>? _defs;
  Map<String, String> _values = {};
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final host = context.read<AddonHost>();
    try {
      final d = await host.settingDefs(widget.addon.id);
      final v = await host.settingValues(widget.addon.id);
      if (mounted) {
        setState(() {
          _defs = d;
          _values = v;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _set(String id, String v) async {
    setState(() => _values[id] = v);
    await context.read<AddonHost>().saveSettings(widget.addon.id, {id: v});
  }

  @override
  Widget build(BuildContext context) {
    final defs = _defs;
    return Scaffold(
      appBar: AppBar(title: Text(widget.addon.name)),
      body: _error != null
          ? Center(child: Text(_error!))
          : defs == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(children: [
                  for (final d in defs) _row(d),
                ]),
    );
  }

  Widget _row(SettingDef d) {
    final cur = _values[d.id] ?? d.defaultValue;
    switch (d.type) {
      case 'hidden':
        return const SizedBox.shrink();
      case 'header':
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 4),
          child: Text(d.label,
              style: const TextStyle(
                  color: CrtColors.accent, fontWeight: FontWeight.w800)),
        );
      case 'bool':
        return SwitchListTile(
          title: Text(d.label),
          value: cur.toLowerCase() == 'true',
          onChanged: (v) => _set(d.id, v ? 'true' : 'false'),
        );
      case 'select':
        final label = d.options
            .where((o) => o.key == cur)
            .map((o) => o.value)
            .firstOrNull;
        return ListTile(
          title: Text(d.label),
          subtitle: Text(label ?? cur),
          onTap: () async {
            final i = await pickOne(context, d.label, [for (final o in d.options) o.value]);
            if (i != null) _set(d.id, d.options[i].key);
          },
        );
      default:
        final secret = d.type == 'password';
        return ListTile(
          title: Text(d.label),
          subtitle: Text(secret && cur.isNotEmpty ? '••••••' : cur),
          onTap: () async {
            final v = await promptText(context,
                title: d.label,
                initial: cur,
                obscure: secret,
                numeric: d.type == 'number');
            if (v != null) _set(d.id, v);
          },
        );
    }
  }
}
