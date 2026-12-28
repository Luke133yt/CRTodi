import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/i18n.dart';
import '../core/links.dart';
import '../core/settings.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import '../yourtv/models.dart';
import '../yourtv/scheduler.dart';
import '../yourtv/yourtv_player_screen.dart';
import '../yourtv/yourtv_store.dart';
import 'channel_editor_screen.dart';
import 'guide_screen.dart';

/// YourTV: the user's own retro television station directory. Every channel
/// card shows what is on air right now and what is coming up next; tap to
/// tune in, long-press (or the pencil) to edit the channel.
class YourTvScreen extends StatefulWidget {
  const YourTvScreen({super.key});

  @override
  State<YourTvScreen> createState() => _YourTvScreenState();
}

class _YourTvScreenState extends State<YourTvScreen> {
  bool _favoritesOnly = false;
  String _query = '';
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 20), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  void _watch(Channel c) => Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => YourTvPlayerScreen(channelId: c.id)));

  void _edit(Channel? c) => Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => ChannelEditorScreen(channelId: c?.id)));

  List<Channel> _ordered(List<Channel> all) {
    final list = List<Channel>.of(all);
    list.sort((a, b) {
      if (a.favorite != b.favorite) return a.favorite ? -1 : 1;
      return a.number.compareTo(b.number);
    });
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<YourTvStore>();
    final settings = context.watch<AppSettings>();
    final all = store.visibleChannels(hideMature: settings.hideMature);
    final filtered =
        _favoritesOnly ? all.where((c) => c.favorite).toList() : all;
    final query = _query.trim().toLowerCase();
    final list = _ordered(filtered
        .where((c) =>
            query.isEmpty ||
            c.name.toLowerCase().contains(query) ||
            '${c.number}'.contains(query))
        .toList());

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: const Text('YourTV'),
        actions: [
          IconButton(
            tooltip: context.tr('Open GuideTV'),
            icon: const Icon(Icons.view_timeline_outlined),
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const GuideScreen())),
          ),
          if (all.isNotEmpty)
            IconButton(
              tooltip: _favoritesOnly
                  ? context.tr('Show all channels')
                  : context.tr('Favorites only'),
              icon: Icon(_favoritesOnly ? Icons.star : Icons.star_border),
              color: _favoritesOnly ? CrtColors.amber : null,
              onPressed: () => setState(() => _favoritesOnly = !_favoritesOnly),
            ),
          if (list.isNotEmpty)
            IconButton(
              tooltip: context.tr('Random channel'),
              icon: const Icon(Icons.casino),
              onPressed: () => _watch(list[Random().nextInt(list.length)]),
            ),
          IconButton(
            tooltip: context.tr('Backup and restore'),
            icon: const Icon(Icons.backup),
            onPressed: () => showGuideBackupSheet(context),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(null),
        icon: const Icon(Icons.add),
        label: Text(context.tr('New channel')),
      ),
      body: store.channels.isEmpty
          ? EmptyState(
              icon: Icons.tv,
              title: context.tr('Hey! There is nothing here yet'),
              message: context.tr(
                  "If you don't feel like creating your own channel, take a look at the repository with the community shows."),
              actions: [
                FilledButton.icon(
                    autofocus: true,
                    onPressed: () => _edit(null),
                    icon: const Icon(Icons.add),
                    label: Text(context.tr('New channel'))),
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
                  actions: [
                    FilledButton.tonal(
                      onPressed: () =>
                          settings.update(() => settings.hideMature = false),
                      child: Text(context.tr('Show mature channels')),
                    ),
                  ],
                )
              : list.isEmpty
                  ? EmptyState(
                      icon: query.isNotEmpty
                          ? Icons.search_off
                          : Icons.star_border,
                      title: context.tr(query.isNotEmpty
                          ? 'No channels found'
                          : 'No favorite channels'),
                      message: context.tr(query.isNotEmpty
                          ? 'Try another channel name or number.'
                          : 'Star a channel in YourTV or its editor to see it here.'),
                      actions: [
                        FilledButton.tonal(
                          onPressed: () => setState(() {
                            _favoritesOnly = false;
                            _query = '';
                          }),
                          child: Text(context.tr(query.isNotEmpty
                              ? 'Clear search'
                              : 'Show all channels')),
                        ),
                      ],
                    )
                  : Column(children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                        child: TextField(
                          onChanged: (value) => setState(() => _query = value),
                          textInputAction: TextInputAction.search,
                          decoration: InputDecoration(
                            prefixIcon: const Icon(Icons.search),
                            hintText:
                                context.tr('Search channels by name or number'),
                            suffixIcon: query.isEmpty
                                ? null
                                : IconButton(
                                    tooltip: context.tr('Clear search'),
                                    onPressed: () =>
                                        setState(() => _query = ''),
                                    icon: const Icon(Icons.close),
                                  ),
                            isDense: true,
                          ),
                        ),
                      ),
                      Expanded(
                        child: GridView.builder(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                          gridDelegate:
                              const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 360,
                            mainAxisExtent: 164,
                            crossAxisSpacing: 14,
                            mainAxisSpacing: 14,
                          ),
                          itemCount: list.length,
                          itemBuilder: (_, i) => _channelCard(
                              store, list[i], settings,
                              autofocus: i == 0),
                        ),
                      ),
                    ]),
    );
  }

  Widget _channelCard(YourTvStore store, Channel c, AppSettings settings,
      {bool autofocus = false}) {
    final now = DateTime.now();
    NowPlaying? np;
    if (c.shows.isNotEmpty) {
      try {
        np = Scheduler.at(c, store.sessionFor(c, settings), now);
      } catch (_) {
        np = null;
      }
    }
    String nowText;
    String nextText;
    double? progress;
    if (np == null) {
      nowText = context.tr('No shows');
      nextText = context.tr('Add some shows in the channel editor.');
    } else if (np.kind == SlotKind.show) {
      final show = np.show;
      final ep = np.episode;
      nowText = show == null
          ? context.tr('No shows')
          : (ep != null && ep.title.trim().isNotEmpty
              ? '${show.title} · ${ep.title}'
              : show.title);
      nextText = '${context.tr('Next')} ${formatClock(np.nextStart)}';
      final total = np.showEnd.difference(np.showStart).inMilliseconds;
      if (total > 0) {
        progress = (now.difference(np.showStart).inMilliseconds / total)
            .clamp(0.0, 1.0);
      }
    } else if (np.kind == SlotKind.ads) {
      nowText = context.tr('Adverts');
      nextText = '${context.tr('Next')} ${formatClock(np.nextStart)}';
    } else {
      nowText = context.tr('Off air');
      nextText = context
          .tr('Back on air at {time}', {'time': formatClock(np.nextStart)});
    }

    return FocusCard(
      autofocus: autofocus,
      onTap: () => _watch(c),
      onLongPress: () => _edit(c),
      builder: (_, focused) => Container(
        decoration: BoxDecoration(
          color: focused ? CrtColors.surfaceHigh : CrtColors.surface,
          borderRadius: BorderRadius.circular(10),
        ),
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              constraints: const BoxConstraints(minWidth: 38),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Color(c.color),
                borderRadius: BorderRadius.circular(7),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text('${c.number}',
                    style: const TextStyle(
                        color: Colors.black,
                        fontSize: 15,
                        fontWeight: FontWeight.w900)),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(c.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 17, fontWeight: FontWeight.w800)),
            ),
            if (c.mature)
              Container(
                margin: const EdgeInsets.only(right: 2),
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                decoration: BoxDecoration(
                    color: CrtColors.danger.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(4)),
                child: const Text('TV-MA',
                    style: TextStyle(
                        color: CrtColors.danger,
                        fontSize: 9,
                        fontWeight: FontWeight.w900)),
              ),
            IconButton(
              tooltip: c.favorite
                  ? context.tr('Remove from favorites')
                  : context.tr('Add to favorites'),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 32, height: 32),
              iconSize: 20,
              icon: Icon(c.favorite ? Icons.star : Icons.star_border,
                  color: c.favorite ? CrtColors.amber : CrtColors.textDim),
              onPressed: () => store.setFavorite(c, !c.favorite),
            ),
            IconButton(
              tooltip: context.tr('Edit'),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 32, height: 32),
              iconSize: 19,
              icon: const Icon(Icons.edit, color: CrtColors.textDim),
              onPressed: () => _edit(c),
            ),
          ]),
          const Spacer(),
          Row(children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: np?.kind == SlotKind.show
                    ? CrtColors.accent
                    : (np?.kind == SlotKind.ads
                        ? CrtColors.amber
                        : CrtColors.textDim),
              ),
            ),
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                color: (np?.kind == SlotKind.show
                        ? CrtColors.accent
                        : CrtColors.textDim)
                    .withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(context.tr('Now'),
                  style: const TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.5)),
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Text(nowText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600)),
            ),
          ]),
          const SizedBox(height: 5),
          Text(nextText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: CrtColors.textDim, fontSize: 11.5)),
          if (progress != null) ...[
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(value: progress, minHeight: 3),
            ),
          ],
          const SizedBox(height: 6),
          Text(
            context.tr('{n} shows', {'n': '${c.shows.length}'}) +
                (c.ads.isEmpty
                    ? ''
                    : ' · ${context.tr('{n} adverts', {
                            'n': '${c.ads.length}'
                          })}'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: CrtColors.textDim, fontSize: 10.5),
          ),
        ]),
      ),
    );
  }
}
