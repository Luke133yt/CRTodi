import 'dart:math';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/i18n.dart';
import '../core/links.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import '../yourtv/models.dart';
import '../yourtv/yourtv_player_screen.dart';
import '../yourtv/yourtv_store.dart';
import 'channel_editor_screen.dart';
import 'guide_screen.dart';

/// YourTV: the user's own television channels.
class YourTvScreen extends StatelessWidget {
  const YourTvScreen({super.key});

  void _watch(BuildContext c, Channel ch) => Navigator.of(c).push(
      MaterialPageRoute(builder: (_) => YourTvPlayerScreen(channelId: ch.id)));

  void _edit(BuildContext c, Channel? ch) => Navigator.of(c).push(
      MaterialPageRoute(builder: (_) => ChannelEditorScreen(channelId: ch?.id)));

  @override
  Widget build(BuildContext context) {
    final store = context.watch<YourTvStore>();
    final list = store.channels;
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: const Text('YourTV'),
        actions: [
          if (list.isNotEmpty)
            IconButton(
              tooltip: context.tr('Random channel'),
              icon: const Icon(Icons.casino),
              onPressed: () => _watch(context, list[Random().nextInt(list.length)]),
            ),
          IconButton(
            tooltip: context.tr('Backup and restore'),
            icon: const Icon(Icons.backup),
            onPressed: () => showGuideBackupSheet(context),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(context, null),
        icon: const Icon(Icons.add),
        label: Text(context.tr('New channel')),
      ),
      body: list.isEmpty
          ? EmptyState(
              icon: Icons.tv,
              title: context.tr('Hey! There is nothing here yet'),
              message: context.tr(
                  "If you don't feel like creating your own channel, take a look at the repository with the community shows."),
              actions: [
                FilledButton.icon(
                    autofocus: true,
                    onPressed: () => _edit(context, null),
                    icon: const Icon(Icons.add),
                    label: Text(context.tr('New channel'))),
                ExternalLink(
                  url: kCommunityUrl,
                  label: context.tr('Open the community shows repository'),
                  icon: Icons.groups_outlined,
                ),
              ],
            )
          : GridView.builder(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 320, mainAxisExtent: 150, crossAxisSpacing: 14, mainAxisSpacing: 14),
              itemCount: list.length,
              itemBuilder: (_, i) {
                final c = list[i];
                return FocusCard(
                  autofocus: i == 0,
                  onTap: () => _watch(context, c),
                  onLongPress: () => _edit(context, c),
                  builder: (_, __) => Container(
                    color: CrtColors.surface,
                    padding: const EdgeInsets.all(14),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                          decoration: BoxDecoration(
                              color: Color(c.color),
                              borderRadius: BorderRadius.circular(7)),
                          child: Text('${c.number}',
                              style: const TextStyle(
                                  color: Colors.black, fontWeight: FontWeight.w900)),
                        ),
                        const Spacer(),
                        IconButton(
                          tooltip: context.tr('Edit'),
                          icon: const Icon(Icons.edit, size: 20),
                          onPressed: () => _edit(context, c),
                        ),
                      ]),
                      const Spacer(),
                      Text(c.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 18, fontWeight: FontWeight.w800)),
                      Text(
                          context.tr('{n} shows', {'n': '${c.shows.length}'}) +
                              (c.ads.isEmpty
                                  ? ''
                                  : ' · ${context.tr('{n} adverts', {'n': '${c.ads.length}'})}'),
                          style: const TextStyle(color: CrtColors.textDim, fontSize: 12)),
                    ]),
                  ),
                );
              },
            ),
    );
  }
}
