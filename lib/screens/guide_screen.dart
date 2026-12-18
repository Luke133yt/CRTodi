import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../addons/addon_host.dart';
import '../core/file_io.dart';
import '../core/i18n.dart';
import '../core/links.dart';
import '../core/settings.dart';
import '../ui/dialogs.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import '../yourtv/models.dart';
import '../yourtv/scheduler.dart';
import '../yourtv/yourtv_player_screen.dart';
import '../yourtv/yourtv_store.dart';

/// GuideTV: a classic EPG grid of what is on every YourTV channel.
class GuideScreen extends StatefulWidget {
  const GuideScreen({super.key});

  @override
  State<GuideScreen> createState() => _GuideScreenState();
}

class _GuideScreenState extends State<GuideScreen> {
  static const double nameW = 120;
  static const double pxPerMin = 3.2;
  int _hours = 6;
  final ScrollController _h = ScrollController();

  @override
  void dispose() {
    _h.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<YourTvStore>();
    final now = DateTime.now();
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: Text(context.tr('GuideTV')),
        actions: [
          PopupMenuButton<int>(
            tooltip: context.tr('Time range'),
            icon: const Icon(Icons.schedule),
            onSelected: (v) => setState(() => _hours = v),
            itemBuilder: (_) => [
              for (final h in const [3, 6, 12, 24])
                PopupMenuItem(value: h, child: Text('$h h')),
            ],
          ),
          IconButton(
            tooltip: context.tr('Backup and restore'),
            icon: const Icon(Icons.backup),
            onPressed: () => showGuideBackupSheet(context),
          ),
        ],
      ),
      body: store.channels.isEmpty
          ? EmptyState(
              icon: Icons.live_tv,
              title: context.tr('Hey! There is nothing here yet'),
              message: context.tr(
                  "If you don't feel like creating your own shows, take a look at the repository with the community shows: you can restore a ready-made guide from there."),
              actions: [
                ExternalLink(
                  url: kCommunityUrl,
                  label: context.tr('Open the community shows repository'),
                  icon: Icons.groups_outlined,
                ),
              ],
            )
          : _grid(store, now),
    );
  }

  Widget _grid(YourTvStore store, DateTime now) {
    final start = DateTime(now.year, now.month, now.day, now.hour,
        now.minute >= 30 ? 30 : 0);
    final totalW = _hours * 60 * pxPerMin;
    return Column(children: [
      // time ruler
      Row(children: [
        const SizedBox(width: nameW),
        Expanded(
          child: SingleChildScrollView(
            controller: _h,
            scrollDirection: Axis.horizontal,
            physics: const NeverScrollableScrollPhysics(),
            child: SizedBox(
              width: totalW,
              height: 28,
              child: Stack(children: [
                for (var m = 0; m < _hours * 60; m += 30)
                  Positioned(
                    left: m * pxPerMin,
                    child: Text(formatClock(start.add(Duration(minutes: m))),
                        style: const TextStyle(
                            color: CrtColors.textDim, fontSize: 12)),
                  ),
              ]),
            ),
          ),
        ),
      ]),
      Expanded(
        child: ListView(children: [
          for (final c in store.channels) _channelRow(store, c, start, now, totalW),
        ]),
      ),
    ]);
  }

  Widget _channelRow(YourTvStore store, Channel c, DateTime start, DateTime now,
      double totalW) {
    final session = c.shows.isEmpty
        ? null
        : store.sessionFor(c, context.read<AppSettings>());
    final slots = session == null
        ? const <ProgramSlot>[]
        : Scheduler.timeline(
            c, session, now, horizon: Duration(hours: _hours + 1), maxSlots: 80);
    return SizedBox(
      height: 64,
      child: Row(children: [
        SizedBox(
          width: nameW,
          child: InkWell(
            onTap: () => _watch(c),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                      color: Color(c.color), borderRadius: BorderRadius.circular(5)),
                  child: Text('${c.number}',
                      style: const TextStyle(
                          color: Colors.black,
                          fontWeight: FontWeight.w900,
                          fontSize: 12)),
                ),
                const SizedBox(width: 6),
                Expanded(
                    child: Text(c.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600))),
              ]),
            ),
          ),
        ),
        Expanded(
          child: NotificationListener<ScrollNotification>(
            onNotification: (n) {
              if (_h.hasClients && n.metrics.axis == Axis.horizontal) {
                _h.jumpTo(n.metrics.pixels.clamp(0, _h.position.maxScrollExtent));
              }
              return false;
            },
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: totalW,
                child: Stack(children: [
                  if (slots.isEmpty)
                    Positioned.fill(
                      child: Center(
                        child: Text(
                            c.shows.isEmpty
                                ? context.tr('No shows')
                                : context.tr('Not started yet - tune in to begin'),
                            style: const TextStyle(color: CrtColors.textDim)),
                      ),
                    ),
                  for (final s in slots) _slot(c, s, start),
                ]),
              ),
            ),
          ),
        ),
      ]),
    );
  }

  String _slotTitle(ProgramSlot s) {
    if (s.kind == SlotKind.offAir) return context.tr('Off air');
    if (s.kind == SlotKind.ads) return context.tr('Adverts');
    return s.title;
  }

  Widget _slot(Channel c, ProgramSlot s, DateTime start) {
    final left = s.start.difference(start).inSeconds / 60 * pxPerMin;
    final w = s.length.inSeconds / 60 * pxPerMin;
    final l = left < 0 ? 0.0 : left;
    final width = (w - (l - left) - 3).clamp(18.0, 100000.0);
    Color bg;
    switch (s.kind) {
      case SlotKind.ads:
        bg = CrtColors.amber.withValues(alpha: 0.20);
        break;
      case SlotKind.offAir:
        bg = Colors.black38;
        break;
      case SlotKind.show:
        bg = s.isCurrent
            ? CrtColors.accent.withValues(alpha: 0.28)
            : CrtColors.surfaceHigh;
        break;
    }
    return Positioned(
      left: l,
      top: 4,
      bottom: 4,
      width: width,
      child: FocusCard(
        radius: 8,
        focusScale: 1.0,
        onTap: () => _details(c, s),
        builder: (_, __) => Container(
          color: bg,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_slotTitle(s),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
            Text('${formatClock(s.start)} - ${formatClock(s.end)}',
                maxLines: 1,
                overflow: TextOverflow.clip,
                style: const TextStyle(color: CrtColors.textDim, fontSize: 11)),
          ]),
        ),
      ),
    );
  }

  void _watch(Channel c) => Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => YourTvPlayerScreen(channelId: c.id)));

  Future<void> _details(Channel c, ProgramSlot s) async {
    final show = s.show;
    final ep = s.episode;
    final epOverview = ep?.overview.trim() ?? '';
    final showSynopsis = show?.synopsis.trim() ?? '';
    final text = StringBuffer(
        '${c.number} ${c.name}\n${formatClock(s.start)} - ${formatClock(s.end)}');
    if (s.subtitle.isNotEmpty) text.write('\n${s.subtitle}');
    if (s.kind == SlotKind.show) {
      if (epOverview.isNotEmpty) {
        text.write('\n\n${context.tr('Episode synopsis')}\n$epOverview');
      }
      if (showSynopsis.isNotEmpty && showSynopsis != epOverview) {
        final label = epOverview.isEmpty
            ? context.tr('Synopsis')
            : context.tr('Series synopsis');
        text.write('\n\n$label\n$showSynopsis');
      }
      if (epOverview.isEmpty && showSynopsis.isEmpty) {
        text.write(
            '\n\n${context.tr('No synopsis yet. Add one in YourTV or fetch it from TMDB (set a TMDB API key in Settings).')}');
      }
    } else if (s.kind == SlotKind.ads) {
      text.write(
          '\n\n${context.tr('Adverts fill the break; the next show starts on schedule.')}');
    }
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(_slotTitle(s)),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: SingleChildScrollView(child: Text(text.toString())),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(context.tr('Back'))),
          FilledButton(
              autofocus: true,
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(context.tr('Watch channel'))),
        ],
      ),
    );
    if (go == true && mounted) _watch(c);
  }
}

/// Export / import of the TV guide (all channels), so it can be copied to
/// another device or kept as a backup.
Future<void> showGuideBackupSheet(BuildContext context) async {
  final store = context.read<YourTvStore>();
  final host = context.read<AddonHost>();
  final messenger = ScaffoldMessenger.of(context);
  void say(String m) => messenger.showSnackBar(SnackBar(content: Text(m)));

  final choice = await pickOne(context, context.tr('Backup and restore'), [
    context.tr('Save backup to a file'),
    context.tr('Copy backup to clipboard'),
    context.tr('Restore from a file'),
    context.tr('Restore from clipboard'),
  ]);
  if (choice == null || !context.mounted) return;

  final text = const JsonEncoder.withIndent('  ').convert(store.exportBackup());
  try {
    switch (choice) {
      case 0:
        final p = await FileIo.saveText('crtodi-yourtv-backup.json', text,
            dialogTitle: context.tr('Save backup'));
        if (p != null) say(context.tr('Backup saved'));
        return;
      case 1:
        await FileIo.copy(text);
        say(context.tr('Backup copied to the clipboard'));
        return;
    }
    final raw =
        choice == 2 ? await FileIo.pickText(extensions: ['json']) : await FileIo.paste();
    if (raw == null || raw.trim().isEmpty) return;
    final data = jsonDecode(raw);
    if (data is! Map) throw const FormatException('Not a backup');
    if (!context.mounted) return;
    final backup = Map<String, dynamic>.from(data);
    final mode = await pickOne(context, context.tr('How to restore?'), [
      context.tr('Add to my channels'),
      context.tr('Replace everything'),
    ]);
    if (mode == null || !context.mounted) return;
    final int n;
    if (mode == 1) {
      if (store.channels.isNotEmpty) {
        final ok = await confirm(
            context, context.tr('Replace all your channels with the backup?'));
        if (!ok || !context.mounted) return;
      }
      n = store.importBackup(backup, replace: true);
    } else {
      final incoming = store.parseBackupChannels(backup);
      final auto = store.suggestUniqueNames([for (final c in incoming) c.name]);
      final duplicates = <int>{};
      for (var i = 0; i < incoming.length; i++) {
        final original = incoming[i].name.trim().isEmpty
            ? 'Channel'
            : incoming[i].name.trim();
        if (auto[i].toLowerCase() != original.toLowerCase()) duplicates.add(i);
      }
      Map<int, String>? names;
      if (duplicates.isNotEmpty) {
        names = await showDialog<Map<int, String>>(
          context: context,
          builder: (_) => _ImportRenameDialog(
              channels: incoming, autoNames: auto, duplicates: duplicates),
        );
        if (names == null || !context.mounted) return;
      }
      n = store.importBackup(backup, names: names);
    }
    final missing = store.usedAddonIds().where((id) => host.byId(id) == null).toList();
    say(context.tr('{n} channels restored', {'n': '$n'}));
    if (missing.isNotEmpty && context.mounted) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(context.tr('Add-ons missing')),
          content: Text(
              '${context.tr('This guide uses add-ons that are not installed here:')}\n\n${missing.join('\n')}'),
          actions: [
            FilledButton(
                autofocus: true,
                onPressed: () => Navigator.pop(ctx),
                child: const Text('OK'))
          ],
        ),
      );
    }
  } on FormatException catch (e) {
    say(e.message);
  } catch (e) {
    say('$e');
  }
}

/// Shown when adding a backup that contains channels with names already in
/// use. Suggested names ("Name (1)") are prefilled and can be edited inline.
class _ImportRenameDialog extends StatefulWidget {
  final List<Channel> channels;
  final List<String> autoNames;
  final Set<int> duplicates;
  const _ImportRenameDialog({
    required this.channels,
    required this.autoNames,
    required this.duplicates,
  });

  @override
  State<_ImportRenameDialog> createState() => _ImportRenameDialogState();
}

class _ImportRenameDialogState extends State<_ImportRenameDialog> {
  late final Map<int, TextEditingController> _ctrl = {
    for (final i in widget.duplicates)
      i: TextEditingController(text: widget.autoNames[i]),
  };

  @override
  void dispose() {
    for (final c in _ctrl.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final idx = widget.duplicates.toList()..sort();
    return AlertDialog(
      title: Text(context.tr('Rename duplicate channels')),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(
              context.tr(
                  'Some channels already exist. Edit their names or keep the suggested ones.'),
              style: const TextStyle(color: CrtColors.textDim, fontSize: 12.5),
            ),
            const SizedBox(height: 10),
            for (final i in idx)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: TextField(
                  controller: _ctrl[i],
                  decoration: InputDecoration(
                    labelText: widget.channels[i].name,
                    helperText: context.tr('New name'),
                  ),
                ),
              ),
          ]),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.tr('Cancel')),
        ),
        FilledButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context, {
            for (final e in _ctrl.entries) e.key: e.value.text,
          }),
          child: Text(context.tr('Add to my channels')),
        ),
      ],
    );
  }
}
