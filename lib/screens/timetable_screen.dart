import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/i18n.dart';
import '../ui/dialogs.dart';
import '../ui/theme.dart';
import '../yourtv/models.dart';
import '../yourtv/scheduler.dart';
import '../yourtv/yourtv_store.dart';

const _blockColors = <int>[
  0xFF4FE3C1, 0xFF7AA2FF, 0xFFFFB454, 0xFFC792EA,
  0xFFA3E635, 0xFFF472B6, 0xFFFF6B6B, 0xFFFFFFFF,
];

/// Visual 24h guide editor: each show with a fixed daily slot is a block on a
/// 24-hour timeline. Drag blocks to move them (5 minute snapping), tap a block
/// for exact times / removal.
class TimetableScreen extends StatefulWidget {
  final String channelId;
  const TimetableScreen({super.key, required this.channelId});

  @override
  State<TimetableScreen> createState() => _TimetableScreenState();
}

class _TimetableScreenState extends State<TimetableScreen> {
  static const double hourW = 48;

  final ScrollController _h = ScrollController();
  final Map<String, double> _dragBase = {};
  final Map<String, double> _dragAccum = {};
  bool _quarterSnap = false;

  @override
  void dispose() {
    _h.dispose();
    super.dispose();
  }

  YourTvStore get _store => context.read<YourTvStore>();

  Channel? get _channel => _store.byId(widget.channelId);

  String _hm(int m) {
    final v = ((m % 1440) + 1440) % 1440;
    return '${(v ~/ 60).toString().padLeft(2, '0')}:${(v % 60).toString().padLeft(2, '0')}';
  }

  void _persist() {
    final c = _channel;
    if (c != null) _store.touch(c);
  }

  Future<void> _editTimes(ShowEntry s) async {
    final start = s.fixedStartMinute >= 0 ? s.fixedStartMinute : 20 * 60;
    final end = s.fixedEndMinute >= 0 ? s.fixedEndMinute : (start + 60) % 1440;
    final a = await showTimePicker(
        context: context,
        initialTime: TimeOfDay(hour: start ~/ 60, minute: start % 60),
        helpText: context.tr('Starts at'));
    if (a == null || !mounted) return;
    final b = await showTimePicker(
        context: context,
        initialTime: TimeOfDay(hour: end ~/ 60, minute: end % 60),
        helpText: context.tr('Ends at'));
    if (b == null || !mounted) return;
    setState(() {
      s.fixedStartMinute = a.hour * 60 + a.minute;
      s.fixedEndMinute = b.hour * 60 + b.minute;
    });
    _persist();
  }

  Future<void> _placeShow(ShowEntry s) async {
    final a = await showTimePicker(
        context: context,
        initialTime: const TimeOfDay(hour: 20, minute: 0),
        helpText: context.tr('Starts at'));
    if (a == null || !mounted) return;
    final start = a.hour * 60 + a.minute;
    final b = await showTimePicker(
        context: context,
        initialTime: TimeOfDay(hour: (start + 60) % 1440 ~/ 60, minute: (start + 60) % 60),
        helpText: context.tr('Ends at'));
    if (b == null || !mounted) return;
    setState(() {
      s.fixedStartMinute = start;
      s.fixedEndMinute = b.hour * 60 + b.minute;
    });
    _persist();
  }

  Future<void> _blockMenu(ShowEntry s) async {
    final i = await pickOne(context, s.title, [
      context.tr('Change start and end time'),
      context.tr('Remove from the timetable'),
      context.tr('Cancel'),
    ]);
    if (i == 0) {
      await _editTimes(s);
    } else if (i == 1) {
      setState(() {
        s.fixedStartMinute = -1;
        s.fixedEndMinute = -1;
      });
      _persist();
    }
  }

  void _onDragStart(ShowEntry s) {
    _dragBase[s.id] = (s.fixedStartMinute >= 0 ? s.fixedStartMinute : 0).toDouble();
    _dragAccum[s.id] = 0;
    setState(() {});
  }

  void _onDragUpdate(ShowEntry s, DragUpdateDetails d) {
    final base = _dragBase[s.id] ?? s.fixedStartMinute.toDouble();
    final acc = (_dragAccum[s.id] ?? 0) + d.delta.dx / hourW * 60;
    _dragAccum[s.id] = acc;
    final step = _quarterSnap ? 15 : 5;
    var start = ((base + acc) / step).round() * step;
    start = start % 1440;
    if (start < 0) start += 1440;
    final len = s.hasFixedSlot ? Scheduler.fixedSlotLength(s) : 60;
    setState(() {
      s.fixedStartMinute = start;
      s.fixedEndMinute = (start + len) % 1440;
    });
  }

  void _onDragEnd(ShowEntry s) {
    _dragBase.remove(s.id);
    _dragAccum.remove(s.id);
    setState(() {});
    _persist();
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<YourTvStore>();
    final c = store.byId(widget.channelId);
    if (c == null) {
      return Scaffold(
        appBar: AppBar(title: Text(context.tr('Timetable editor'))),
        body: Center(child: Text(context.tr('This channel no longer exists.'))),
      );
    }
    final fixed = c.shows.where((s) => s.hasFixedSlot).toList()
      ..sort((a, b) => a.fixedStartMinute.compareTo(b.fixedStartMinute));
    final unscheduled = c.shows.where((s) => !s.hasFixedSlot).toList();
    final totalW = 24 * hourW;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('Timetable editor'))),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
          child: Row(children: [
            Expanded(
              child: Text(
                fixed.isEmpty
                    ? context.tr('No show has a daily time slot yet. Place a show to switch this channel to the timetable.')
                    : context.tr('Drag a block to move it. Tap a block for exact times or to remove it. Gaps between blocks are off air.'),
                style: const TextStyle(color: CrtColors.textDim, fontSize: 12.5),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              onPressed: () => setState(() => _quarterSnap = !_quarterSnap),
              icon: Icon(_quarterSnap ? Icons.grid_on : Icons.grid_off, size: 18),
              label: Text(context.tr('Quarter hour snap')),
            ),
          ]),
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 30),
            child: SingleChildScrollView(
              controller: _h,
              scrollDirection: Axis.horizontal,
              physics: _dragBase.isEmpty
                  ? null
                  : const NeverScrollableScrollPhysics(),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: SizedBox(
                width: totalW,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  // 24 hour ruler with hours on top.
                  SizedBox(
                    height: 30,
                    child: Stack(children: [
                      for (var h = 0; h < 24; h++)
                        Positioned(
                          left: h * hourW,
                          top: 0,
                          bottom: 0,
                          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                            Container(
                              width: 1,
                              height: h % 6 == 0 ? 14 : 8,
                              color: h % 6 == 0
                                  ? CrtColors.accent
                                  : CrtColors.textDim.withValues(alpha: 0.6),
                            ),
                            const SizedBox(width: 2),
                            Text(h.toString().padLeft(2, '0'),
                                style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight:
                                        h % 6 == 0 ? FontWeight.w800 : FontWeight.w500,
                                    color: h % 6 == 0
                                        ? CrtColors.accent
                                        : CrtColors.textDim)),
                          ]),
                        ),
                    ]),
                  ),
                  const Divider(height: 1),
                  // One lane per scheduled show; blocks line up by wall-clock
                  // time so the whole 24h timetable reads like a guide.
                  if (fixed.isEmpty)
                    Container(
                      height: 64,
                      alignment: Alignment.center,
                      color: Colors.black26,
                      child: Text(context.tr('Off air all day'),
                          style: const TextStyle(color: CrtColors.textDim)),
                    ),
                  for (var i = 0; i < fixed.length; i++)
                    Container(
                      height: 64,
                      decoration: BoxDecoration(
                        color: Colors.black26,
                        border: Border(
                            bottom: BorderSide(color: CrtColors.surfaceHigh)),
                      ),
                      child: Stack(children: [
                        _grid(totalW),
                        ..._blockWidgets(fixed[i], i, totalW),
                      ]),
                    ),
                ]),
              ),
            ),
          ),
        ),
        if (unscheduled.isNotEmpty)
          Container(
            decoration: const BoxDecoration(
              color: CrtColors.surface,
              border: Border(top: BorderSide(color: CrtColors.surfaceHigh)),
            ),
            constraints: const BoxConstraints(maxHeight: 220),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: 6),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                  child: Text(
                    context.tr('Shows without a daily slot').toUpperCase(),
                    style: const TextStyle(
                        color: CrtColors.accent,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.1),
                  ),
                ),
                for (final s in unscheduled)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.tv_outlined, size: 20),
                    title: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: TextButton(
                      onPressed: () => _placeShow(s),
                      child: Text(context.tr('Place on timetable')),
                    ),
                  ),
              ],
            ),
          ),
      ]),
    );
  }

  Widget _grid(double totalW) {
    return Positioned.fill(
      child: CustomPaint(painter: _HourGridPainter(hourW, _quarterSnap)),
    );
  }

  List<Widget> _blockWidgets(ShowEntry s, int index, double totalW) {
    final len = Scheduler.fixedSlotLength(s);
    final start = ((s.fixedStartMinute % 1440) + 1440) % 1440;
    final end = start + len;
    final color = Color(_blockColors[index % _blockColors.length]);
    Widget block(double from, double to, int part) {
      final left = from / 60 * hourW + 1.5;
      final w = ((to - from) / 60 * hourW - 3).clamp(22.0, totalW);
      return Positioned(
        key: ValueKey('${s.id}-$part'),
        left: left,
        top: 8,
        height: 48,
        width: w,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _blockMenu(s),
          onHorizontalDragStart: (_) => _onDragStart(s),
          onHorizontalDragUpdate: (d) => _onDragUpdate(s, d),
          onHorizontalDragEnd: (_) => _onDragEnd(s),
          child: Container(
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.9),
              borderRadius: BorderRadius.circular(8),
              boxShadow: const [BoxShadow(blurRadius: 6, color: Colors.black45)],
            ),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
            child: ClipRect(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(s.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Colors.black,
                          fontWeight: FontWeight.w800,
                          fontSize: 12)),
                  Text('${_hm(start)}–${_hm((start + len) % 1440)}',
                      maxLines: 1,
                      overflow: TextOverflow.clip,
                      style: const TextStyle(
                          color: Colors.black87,
                          fontWeight: FontWeight.w600,
                          fontSize: 10)),
                ],
              ),
            ),
          ),
        ),
      );
    }

    if (end <= 1440) return [block(start.toDouble(), end.toDouble(), 0)];
    return [
      block(start.toDouble(), 1440, 0),
      block(0, (end - 1440).toDouble(), 1),
    ];
  }
}

class _HourGridPainter extends CustomPainter {
  final double hourW;
  final bool quarter;
  _HourGridPainter(this.hourW, this.quarter);

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = CrtColors.textDim.withValues(alpha: 0.16)
      ..strokeWidth = 1;
    for (var h = 0; h <= 24; h++) {
      final x = h * hourW;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), p);
    }
    if (quarter) {
      final q = Paint()
        ..color = CrtColors.textDim.withValues(alpha: 0.06)
        ..strokeWidth = 1;
      for (var m = 0; m < 24 * 60; m += 15) {
        final x = m / 60 * hourW;
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), q);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _HourGridPainter old) =>
      old.hourW != hourW || old.quarter != quarter;
}
