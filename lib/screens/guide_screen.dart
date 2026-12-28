import 'dart:async';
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

/// GuideTV: a classic full-day EPG grid of every channel, with a live NOW
/// marker, date navigation and direct TUNE IN from any channel or programme.
class GuideScreen extends StatefulWidget {
  const GuideScreen({super.key});

  @override
  State<GuideScreen> createState() => _GuideScreenState();
}

class _GuideScreenState extends State<GuideScreen> {
  static const double nameW = 164;
  static const double rulerH = 34;
  static const double rowH = 82;
  static const int maxDayOffset = 3;

  int _dayOffset = 0;
  bool _favoritesOnly = false;
  double _pxPerMin = 2.4;
  final ScrollController _h = ScrollController();
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
    _scheduleJump(animate: false);
  }

  @override
  void dispose() {
    _tick?.cancel();
    _h.dispose();
    super.dispose();
  }

  DateTime _dayStart(int offset) {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day + offset);
  }

  void _scheduleJump({bool animate = true}) {
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _jumpToNow(animate: animate));
  }

  void _jumpToNow({bool animate = true}) {
    if (!mounted || !_h.hasClients) return;
    var target = 0.0;
    if (_dayOffset == 0) {
      final now = DateTime.now();
      final day = _dayStart(0);
      final mins = now.difference(day).inSeconds / 60;
      target = (mins * _pxPerMin - 80).clamp(0.0, _h.position.maxScrollExtent);
    }
    if (animate) {
      _h.animateTo(target,
          duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
    } else {
      _h.jumpTo(target);
    }
  }

  void _changeDay(int offset) {
    setState(() => _dayOffset = offset.clamp(0, maxDayOffset));
    _scheduleJump();
  }

  String _dayTitle(BuildContext context, DateTime day) {
    final date =
        '${day.day.toString().padLeft(2, '0')}/${day.month.toString().padLeft(2, '0')}';
    if (_dayOffset == 0) return '${context.tr('Today')} · $date';
    if (_dayOffset == 1) return '${context.tr('Tomorrow')} · $date';
    const weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return '${context.tr(weekdays[day.weekday - 1])} · $date';
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<YourTvStore>();
    final settings = context.watch<AppSettings>();
    final now = DateTime.now();
    final all = store.visibleChannels(hideMature: settings.hideMature);
    final channels =
        _favoritesOnly ? all.where((c) => c.favorite).toList() : all;
    final day = _dayStart(_dayOffset);

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: Text(context.tr('GuideTV')),
        actions: [
          IconButton(
            tooltip: context.tr('Zoom out'),
            onPressed: _pxPerMin > 0.8
                ? () => setState(() =>
                    _pxPerMin = (_pxPerMin - 0.4).clamp(0.8, 4.0).toDouble())
                : null,
            icon: const Icon(Icons.zoom_out),
          ),
          IconButton(
            tooltip: context.tr('Zoom in'),
            onPressed: _pxPerMin < 4.0
                ? () => setState(() =>
                    _pxPerMin = (_pxPerMin + 0.4).clamp(0.8, 4.0).toDouble())
                : null,
            icon: const Icon(Icons.zoom_in),
          ),
          IconButton(
            tooltip: _favoritesOnly
                ? context.tr('Show all channels')
                : context.tr('Favorites only'),
            icon: Icon(_favoritesOnly ? Icons.star : Icons.star_border),
            color: _favoritesOnly ? CrtColors.amber : null,
            onPressed: () => setState(() => _favoritesOnly = !_favoritesOnly),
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
                  'Create a channel in YourTV and add shows to see the programme here.'),
              actions: [
                ExternalLink(
                  url: kCommunityUrl,
                  label: context.tr('Open the community shows repository'),
                  icon: Icons.groups_outlined,
                ),
              ],
            )
          : all.isEmpty
              ? EmptyState(
                  icon: Icons.visibility_off_outlined,
                  title: context.tr('No channels to show'),
                  message: context.tr(
                      'All channels are hidden by the mature filter. Turn off "Hide mature channels (TV-MA)" in Settings to see them.'),
                )
              : Column(children: [
                  _toolbar(context, day, channels.length),
                  Expanded(
                    child: channels.isEmpty
                        ? EmptyState(
                            icon: Icons.star_border,
                            title: context.tr('No favorite channels'),
                            message: context.tr(
                                'Star a channel in YourTV or its editor to see it here.'),
                            actions: [
                              FilledButton.tonal(
                                onPressed: () =>
                                    setState(() => _favoritesOnly = false),
                                child: Text(context.tr('Show all channels')),
                              ),
                            ],
                          )
                        : _guideGrid(
                            context, store, settings, channels, day, now),
                  ),
                ]),
    );
  }

  Widget _toolbar(BuildContext context, DateTime day, int channelCount) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: Row(children: [
        IconButton.filledTonal(
          tooltip: context.tr('Previous day'),
          onPressed: _dayOffset > 0 ? () => _changeDay(_dayOffset - 1) : null,
          icon: const Icon(Icons.chevron_left),
        ),
        const SizedBox(width: 8),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_dayTitle(context, day),
                style:
                    const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
            Text(context.tr('{n} channels', {'n': '$channelCount'}),
                style:
                    const TextStyle(color: CrtColors.textDim, fontSize: 11.5)),
          ]),
        ),
        TextButton.icon(
          onPressed: () {
            if (_dayOffset != 0) {
              _changeDay(0);
            } else {
              _jumpToNow();
            }
          },
          icon: const Icon(Icons.my_location, size: 17),
          label:
              Text(_dayOffset == 0 ? context.tr('Now') : context.tr('Today')),
        ),
        const SizedBox(width: 4),
        IconButton.filledTonal(
          tooltip: context.tr('Next day'),
          onPressed: _dayOffset < maxDayOffset
              ? () => _changeDay(_dayOffset + 1)
              : null,
          icon: const Icon(Icons.chevron_right),
        ),
      ]),
    );
  }

  List<ProgramSlot> _slotsFor(
      Channel c, YourTvStore store, AppSettings settings, DateTime day) {
    if (c.shows.isEmpty) return const [];
    final session = store.sessionFor(c, settings);
    final dayEnd = day.add(const Duration(days: 1));
    final anchor = DateTime.fromMillisecondsSinceEpoch(session.anchorMs);
    // Do not invent schedule blocks before a session's wall-clock anchor.
    final from = anchor.isAfter(day) ? anchor : day;
    if (!from.isBefore(dayEnd)) return const [];
    return Scheduler.timeline(c, session, from,
        horizon: dayEnd.difference(from), maxSlots: 300);
  }

  Widget _guideGrid(
      BuildContext context,
      YourTvStore store,
      AppSettings settings,
      List<Channel> channels,
      DateTime day,
      DateTime now) {
    final totalW = 24 * 60 * _pxPerMin;
    final dayEnd = day.add(const Duration(days: 1));
    final nowInDay = !now.isBefore(day) && now.isBefore(dayEnd);
    final nowX =
        nowInDay ? now.difference(day).inSeconds / 60 * _pxPerMin : 0.0;
    final rows = <({Channel channel, List<ProgramSlot> slots})>[
      for (final c in channels)
        (channel: c, slots: _slotsFor(c, store, settings, day)),
    ];
    final gridHeight = rulerH + channels.length * rowH;

    return SingleChildScrollView(
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // Fixed channel column.
        SizedBox(
          width: nameW,
          child: Column(children: [
            SizedBox(
              height: rulerH,
              child: Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(left: 12),
                  child: Text(context.tr('Channels'),
                      style: const TextStyle(
                          color: CrtColors.textDim,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.6)),
                ),
              ),
            ),
            for (final row in rows)
              _channelCell(store, row.channel, row.slots, now),
          ]),
        ),
        // Horizontally scrolling EPG grid.
        Expanded(
          child: SingleChildScrollView(
            controller: _h,
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: totalW,
              child: Stack(clipBehavior: Clip.none, children: [
                CustomPaint(
                  painter:
                      _GuideGridPainter(pxPerMin: _pxPerMin, rulerH: rulerH),
                  size: Size(totalW, gridHeight),
                ),
                Column(children: [
                  SizedBox(height: rulerH, child: _ruler(day, totalW)),
                  for (final row in rows)
                    _channelRow(row.channel, row.slots, day, dayEnd, now),
                ]),
                if (nowInDay)
                  Positioned(
                    left: nowX - 1,
                    top: 0,
                    bottom: 0,
                    child: IgnorePointer(
                        child: Container(
                            width: 2, color: const Color(0xFFFF5A5A))),
                  ),
                if (nowInDay)
                  Positioned(
                    left: (nowX - 23).clamp(2.0, totalW - 50),
                    top: 6,
                    child: IgnorePointer(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFF5A5A),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const Text('NOW',
                            style: TextStyle(
                                color: Colors.black,
                                fontSize: 10,
                                fontWeight: FontWeight.w900)),
                      ),
                    ),
                  ),
              ]),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _ruler(DateTime day, double totalW) {
    return SizedBox(
      width: totalW,
      child: Stack(children: [
        for (var m = 0; m < 1440; m += _pxPerMin < 1.6 ? 60 : 30)
          Positioned(
            left: m * _pxPerMin + (m == 0 ? 4 : 3),
            top: 8,
            child: Text(
              m % 60 == 0 ? formatClock(day.add(Duration(minutes: m))) : ':30',
              style: TextStyle(
                color: m % 60 == 0
                    ? CrtColors.textDim
                    : CrtColors.textDim.withValues(alpha: 0.55),
                fontSize: m % 60 == 0 ? 11.5 : 9.5,
                fontWeight: m % 60 == 0 ? FontWeight.w700 : FontWeight.w400,
              ),
            ),
          ),
      ]),
    );
  }

  Widget _channelCell(
      YourTvStore store, Channel c, List<ProgramSlot> slots, DateTime now) {
    ProgramSlot? current;
    if (_dayOffset == 0) {
      for (final s in slots) {
        if (!now.isBefore(s.start) && now.isBefore(s.end)) {
          current = s;
          break;
        }
      }
    }
    String status;
    if (c.shows.isEmpty) {
      status = context.tr('No shows');
    } else if (_dayOffset == 0) {
      if (current == null) {
        status = context.tr('Off air');
      } else if (current.kind == SlotKind.ads) {
        status = context.tr('Adverts');
      } else if (current.kind == SlotKind.offAir) {
        status = context.tr('Off air');
      } else {
        status = current.title;
      }
    } else {
      status = context.tr('{n} shows', {'n': '${c.shows.length}'});
    }

    return SizedBox(
      height: rowH,
      child: Padding(
        padding: const EdgeInsets.only(right: 4, bottom: 3),
        child: FocusCard(
          radius: 8,
          focusScale: 1.0,
          onTap: () => _watch(c),
          builder: (_, focused) => Container(
            height: rowH - 3,
            padding: const EdgeInsets.symmetric(horizontal: 7),
            color: focused ? CrtColors.surfaceHigh : CrtColors.surface,
            child: Row(children: [
              Container(
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                    color: Color(c.color),
                    borderRadius: BorderRadius.circular(7)),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: Text('${c.number}',
                        style: const TextStyle(
                            color: Colors.black,
                            fontWeight: FontWeight.w900,
                            fontSize: 16)),
                  ),
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Flexible(
                        child: Text(c.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontWeight: FontWeight.w800, fontSize: 13.5)),
                      ),
                      if (c.mature) ...[
                        const SizedBox(width: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 3, vertical: 1),
                          decoration: BoxDecoration(
                              color: CrtColors.danger.withValues(alpha: 0.25),
                              borderRadius: BorderRadius.circular(3)),
                          child: const Text('TV-MA',
                              style: TextStyle(
                                  color: CrtColors.danger,
                                  fontSize: 8,
                                  fontWeight: FontWeight.w900)),
                        ),
                      ],
                    ]),
                    const SizedBox(height: 2),
                    Text(status,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: CrtColors.textDim, fontSize: 10.5)),
                  ],
                ),
              ),
              IconButton(
                tooltip: c.favorite
                    ? context.tr('Remove from favorites')
                    : context.tr('Add to favorites'),
                padding: EdgeInsets.zero,
                constraints:
                    const BoxConstraints.tightFor(width: 28, height: 28),
                iconSize: 18,
                icon: Icon(c.favorite ? Icons.star : Icons.star_border,
                    color: c.favorite ? CrtColors.amber : CrtColors.textDim),
                onPressed: () => store.setFavorite(c, !c.favorite),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _channelRow(Channel c, List<ProgramSlot> slots, DateTime day,
      DateTime dayEnd, DateTime now) {
    final totalW = 24 * 60 * _pxPerMin;
    return SizedBox(
      height: rowH,
      width: totalW,
      child: Stack(clipBehavior: Clip.hardEdge, children: [
        for (final s in slots) ..._slotPositioned(c, s, day, dayEnd, now),
      ]),
    );
  }

  List<Widget> _slotPositioned(
      Channel c, ProgramSlot s, DateTime day, DateTime dayEnd, DateTime now) {
    final a = s.start.isBefore(day) ? day : s.start;
    final b = s.end.isAfter(dayEnd) ? dayEnd : s.end;
    if (!b.isAfter(a)) return const [];
    final left = a.difference(day).inSeconds / 60 * _pxPerMin;
    final width = b.difference(a).inSeconds / 60 * _pxPerMin;
    final cardW = (width - 3).clamp(4.0, 100000.0);
    final isNow = !now.isBefore(s.start) && now.isBefore(s.end);
    return [
      Positioned(
        left: left,
        top: 5,
        bottom: 6,
        width: cardW,
        child: _slotCard(c, s, isNow, cardW),
      ),
    ];
  }

  String _slotTitle(ProgramSlot s) {
    if (s.kind == SlotKind.offAir) return context.tr('Off air');
    if (s.kind == SlotKind.ads) return context.tr('Adverts');
    return s.title;
  }

  Widget _slotCard(Channel c, ProgramSlot s, bool isNow, double cardW) {
    final chColor = Color(c.color);
    Color bg;
    var border = Colors.transparent;
    switch (s.kind) {
      case SlotKind.ads:
        bg = CrtColors.amber.withValues(alpha: isNow ? 0.34 : 0.17);
        if (isNow) border = CrtColors.amber;
        break;
      case SlotKind.offAir:
        bg = Colors.black.withValues(alpha: 0.35);
        break;
      case SlotKind.show:
        bg = Color.lerp(CrtColors.surfaceHigh, chColor, isNow ? 0.40 : 0.16)!;
        if (isNow) border = CrtColors.accent;
        break;
    }
    final compact = cardW < 68;
    final title = _slotTitle(s);
    final ep = s.subtitle.trim();
    final time = formatClock(s.start);
    return FocusCard(
      radius: 8,
      focusScale: 1.0,
      onTap: () => _details(c, s),
      builder: (_, focused) => Container(
        decoration: BoxDecoration(
          color: focused ? Color.lerp(bg, Colors.white, 0.08) : bg,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
              color: border == Colors.transparent && !focused
                  ? Colors.transparent
                  : border == Colors.transparent
                      ? CrtColors.accent
                      : border,
              width: isNow || focused ? 1.5 : 1),
        ),
        child: cardW < 22
            ? const SizedBox.expand()
            : Padding(
                padding: EdgeInsets.symmetric(
                    horizontal: compact ? 4 : 8, vertical: 5),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(children: [
                      if (s.kind == SlotKind.ads && !compact)
                        const Padding(
                          padding: EdgeInsets.only(right: 4),
                          child: Icon(Icons.campaign,
                              size: 13, color: CrtColors.amber),
                        ),
                      if (isNow && !compact)
                        const Padding(
                          padding: EdgeInsets.only(right: 4),
                          child: Icon(Icons.circle,
                              size: 8, color: CrtColors.accent),
                        ),
                      Expanded(
                        child: Text(title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                fontWeight:
                                    isNow ? FontWeight.w900 : FontWeight.w700,
                                fontSize: compact ? 10.5 : 12.5)),
                      ),
                    ]),
                    if (!compact) ...[
                      const SizedBox(height: 2),
                      Text(
                        ep.isNotEmpty
                            ? '$ep · $time'
                            : s.kind == SlotKind.show
                                ? time
                                : '${formatClock(s.start)}-${formatClock(s.end)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: CrtColors.textDim, fontSize: 10.5),
                      ),
                    ],
                  ],
                ),
              ),
      ),
    );
  }

  void _watch(Channel c) => Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => YourTvPlayerScreen(channelId: c.id)));

  Future<void> _details(Channel c, ProgramSlot s) async {
    final now = DateTime.now();
    final isLive = !now.isBefore(s.start) && now.isBefore(s.end);
    final show = s.show;
    final ep = s.episode;
    final epOverview = ep?.overview.trim() ?? '';
    final showSynopsis = show?.synopsis.trim() ?? '';
    final text = StringBuffer(
        '${c.number} ${c.name}\n${formatClock(s.start)} - ${formatClock(s.end)}');
    if (isLive) text.write(' · ${context.tr('On air now')}');
    if (s.subtitle.isNotEmpty) {
      final label = (ep != null && (ep.season > 0 || ep.episode > 0))
          ? 'S${ep.season.toString().padLeft(2, '0')}E${ep.episode.toString().padLeft(2, '0')} · ${s.subtitle}'
          : s.subtitle;
      text.write('\n$label');
    }
    if (s.cut) {
      text.write('\n${context.tr('Cut at the end of its reserved slot.')}');
    }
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
    } else {
      text.write('\n\n${context.tr('This channel is off air in this slot.')}');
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
              child: Text(context.tr('Tune in'))),
        ],
      ),
    );
    if (go == true && mounted) _watch(c);
  }
}

class _GuideGridPainter extends CustomPainter {
  final double pxPerMin;
  final double rulerH;

  const _GuideGridPainter({required this.pxPerMin, required this.rulerH});

  @override
  void paint(Canvas canvas, Size size) {
    final hour = Paint()
      ..color = CrtColors.surfaceHigh
      ..strokeWidth = 1;
    final half = Paint()
      ..color = CrtColors.surfaceHigh.withValues(alpha: 0.45)
      ..strokeWidth = 1;
    for (var m = 0; m <= 1440; m += 30) {
      final x = m * pxPerMin;
      canvas.drawLine(
          Offset(x, rulerH), Offset(x, size.height), m % 60 == 0 ? hour : half);
    }
    canvas.drawLine(
        Offset(0, rulerH - 0.5),
        Offset(size.width, rulerH - 0.5),
        Paint()
          ..color = CrtColors.surfaceHigh
          ..strokeWidth = 1);
  }

  @override
  bool shouldRepaint(_GuideGridPainter old) =>
      old.pxPerMin != pxPerMin || old.rulerH != rulerH;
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
    final raw = choice == 2
        ? await FileIo.pickText(extensions: ['json'])
        : await FileIo.paste();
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
    final missing =
        store.usedAddonIds().where((id) => host.byId(id) == null).toList();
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
