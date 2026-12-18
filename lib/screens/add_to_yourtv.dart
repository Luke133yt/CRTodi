import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../addons/models.dart';
import '../core/i18n.dart';
import '../ui/dialogs.dart';
import '../ui/widgets.dart';
import '../yourtv/models.dart';
import '../yourtv/yourtv_store.dart';

/// Long-press menu on any add-on item: put it on one of the YourTV channels.
Future<void> showAddToYourTvSheet(
    BuildContext context, KodiItem item, String addonId) async {
  final store = context.read<YourTvStore>();

  // 1) what is it for?
  final kinds = item.folder
      ? [
          context.tr('Series on my TV: next episode each time'),
          context.tr('Series on my TV: random episode'),
        ]
      : [
          context.tr('Show / movie on my TV'),
          context.tr('Advert (plays between shows)'),
        ];
  final kind = await pickOne(context, context.tr('Add to YourTV'), kinds);
  if (kind == null || !context.mounted) return;

  // 2) which channel?
  final names = [
    for (final c in store.channels) '${c.number}  ${c.name}',
    context.tr('+ New channel'),
  ];
  final ch = await pickOne(context, context.tr('Choose a channel'), names);
  if (ch == null || !context.mounted) return;

  Channel channel;
  if (ch == store.channels.length) {
    final name = await promptText(context,
        title: context.tr('Channel name'), initial: context.tr('My channel'));
    if (name == null || name.trim().isEmpty) return;
    channel = Channel(number: store.nextNumber(), name: name.trim());
  } else {
    channel = store.channels[ch];
  }

  final source =
      ShowSource(addonId: addonId, url: item.url, isFolder: item.folder);
  final isAd = !item.folder && kind == 1;
  if (isAd) {
    channel.ads.add(AdEntry(
        title: item.title, source: source, durationSec: item.durationSec));
  } else {
    channel.shows.add(ShowEntry(
      title: item.title,
      art: item.thumb,
      source: source,
      mode: item.folder
          ? (kind == 0 ? ShowMode.nextEpisode : ShowMode.randomEpisode)
          : ShowMode.single,
      knownDurationSec: item.folder ? 0 : item.durationSec,
      randomStartPending: item.folder && kind == 1,
    ));
  }
  store.upsert(channel);
  if (context.mounted) {
    showNotice(
        context,
        context.tr('Added to {channel}', {'channel': channel.name}));
  }
}
