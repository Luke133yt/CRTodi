import 'dart:math';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../addons/addon_host.dart';
import '../addons/models.dart';
import '../addons/search_utils.dart';
import '../core/i18n.dart';
import '../core/platform_info.dart';
import '../player/play_request.dart';
import '../player/player_screen.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'add_to_yourtv.dart';

export '../addons/search_utils.dart' show looksLikeSearchAction;

/// What the source picker (YourTV editor) gets back.
class PickResult {
  final String addonId;
  final String url;
  final String title;
  final String? art;
  final bool isFolder;

  /// Folder listing the picked item came from (when picked inside a listing),
  /// used to start a series from one of its episodes.
  final String? parentUrl;
  final String? parentTitle;

  PickResult(
      {required this.addonId,
      required this.url,
      required this.title,
      this.art,
      required this.isFolder,
      this.parentUrl,
      this.parentTitle});
}

/// Browses a plugin:// listing. In normal mode items play / open; in pick mode
/// (`pick: true`) the user chooses a show or a whole folder as a series.
class DirectoryScreen extends StatefulWidget {
  final String addonId;
  final String url;
  final String title;
  final bool pick;

  /// Search result roots cannot themselves be used as a series folder.
  final bool allowFolderPick;

  const DirectoryScreen({
    super.key,
    required this.addonId,
    required this.url,
    required this.title,
    this.pick = false,
    this.allowFolderPick = true,
  });

  @override
  State<DirectoryScreen> createState() => _DirectoryScreenState();
}

class _DirectoryScreenState extends State<DirectoryScreen> {
  final CancelToken _cancel = CancelToken();
  AddonResult? _result;
  bool _loading = true;
  List<KodiItem> _items = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _cancel.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _result = null;
    });
    final host = context.read<AddonHost>();
    var r = await host.open(widget.url, cancel: _cancel);
    var hops = 0;
    while (r.type == ResultType.redirect && r.redirectUrl != null && hops++ < 3) {
      r = await host.open(r.redirectUrl!, cancel: _cancel);
    }
    if (!mounted) return;
    setState(() {
      _loading = false;
      _result = r;
      _items = r.type == ResultType.directory ? r.items : const [];
    });
    // The add-on answered with a stream instead of a listing: play it.
    if (!widget.pick && r.type == ResultType.resolved && r.stream != null) {
      Navigator.of(context).pushReplacement(MaterialPageRoute(
          builder: (_) => PlayerScreen(
                request: PlayRequest(
                    addonId: widget.addonId, url: widget.url, title: widget.title),
              )));
    }
  }

  Future<void> _open(KodiItem item) async {
    final searchAction = looksLikeSearchAction(item);
    if (item.folder || searchAction) {
      final r = await Navigator.of(context).push<PickResult>(MaterialPageRoute(
        builder: (_) => DirectoryScreen(
            addonId: widget.addonId,
            url: item.url,
            title: item.title,
            pick: widget.pick,
            allowFolderPick: searchAction ? false : true),
      ));
      if (r != null && widget.pick && mounted) Navigator.of(context).pop(r);
      return;
    }
    if (widget.pick) {
      Navigator.of(context).pop(PickResult(
        addonId: widget.addonId,
        url: item.url,
        title: item.title,
        art: item.thumb,
        isFolder: false,
        parentUrl: widget.allowFolderPick ? widget.url : null,
        parentTitle: widget.allowFolderPick ? widget.title : null,
      ));
      return;
    }
    final playable = _items.where((e) => !e.folder).toList();
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PlayerScreen(
        request: PlayRequest.fromItem(item,
            addonId: widget.addonId,
            parentUrl: widget.url,
            parentTitle: widget.title,
            siblings: _items.length <= 300 ? _items : playable),
      ),
    ));
  }

  Future<void> _more(KodiItem item) async {
    if (widget.pick) return;
    await showAddToYourTvSheet(context, item, widget.addonId);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
              tooltip: context.tr('Reload'),
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh)),
        ],
      ),
      bottomNavigationBar: widget.pick && widget.allowFolderPick
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: FilledButton.icon(
                  onPressed: () => Navigator.of(context).pop(PickResult(
                    addonId: widget.addonId,
                    url: widget.url,
                    title: widget.title,
                    isFolder: true,
                  )),
                  icon: const Icon(Icons.folder_special),
                  label: Text(context.tr('Use this folder as a series')),
                ),
              ),
            )
          : null,
      body: _body(context),
    );
  }

  Widget _body(BuildContext context) {
    if (_loading) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 14),
          Text(context.tr('Asking the add-on...'),
              style: const TextStyle(color: CrtColors.textDim)),
        ]),
      );
    }
    final r = _result;
    if (r == null) return const SizedBox.shrink();
    if (r.isError) {
      return EmptyState(
        icon: Icons.error_outline,
        title: context.tr('The add-on reported a problem'),
        message: r.message,
        actions: [
          FilledButton.icon(
              autofocus: true,
              onPressed: _load,
              icon: const Icon(Icons.refresh),
              label: Text(context.tr('Retry'))),
          if (r.missing.isNotEmpty)
            FilledButton.tonalIcon(
                onPressed: () async {
                  final host = context.read<AddonHost>();
                  for (final id in r.missing) {
                    try {
                      await host.installFromRepo(id);
                    } catch (_) {}
                  }
                  if (mounted) _load();
                },
                icon: const Icon(Icons.download),
                label: Text(context.tr('Install missing add-ons'))),
        ],
      );
    }
    if (_items.isEmpty) {
      return EmptyState(
        icon: Icons.inbox_outlined,
        title: context.tr('Nothing here'),
        message: context.tr('This folder is empty.'),
      );
    }
    final withArt = _items.where((e) => e.thumb != null).length;
    if (withArt < _items.length * 0.3) return _list();
    return _grid();
  }

  Widget _list() {
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: _items.length,
      itemBuilder: (ctx, i) {
        final it = _items[i];
        return ListTile(
          autofocus: i == 0,
          leading: SizedBox(
            width: 48,
            height: 48,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: ArtImage(it.thumb,
                  icon: it.folder ? Icons.folder : Icons.play_circle_outline),
            ),
          ),
          title: Text(it.title, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: it.plot.isNotEmpty
              ? Text(it.plot, maxLines: 1, overflow: TextOverflow.ellipsis)
              : (it.durationSec > 0
                  ? Text(formatDuration(Duration(seconds: it.durationSec)))
                  : null),
          trailing: Icon(it.folder ? Icons.chevron_right : Icons.play_arrow,
              color: CrtColors.accent),
          onTap: () => _open(it),
          onLongPress: () => _more(it),
        );
      },
    );
  }

  Widget _grid() {
    return LayoutBuilder(builder: (ctx, cons) {
      final target = PlatformInfo.tvLayout ? 180.0 : 130.0;
      const pad = 16.0;
      const gap = 12.0;
      final avail = cons.maxWidth - pad * 2;
      final cols = max(2, ((avail + gap) / (target + gap)).floor());
      final w = (avail - gap * (cols - 1)) / cols;
      return GridView.builder(
        padding: const EdgeInsets.all(pad),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: cols,
          crossAxisSpacing: gap,
          mainAxisSpacing: gap,
          mainAxisExtent: w * 1.5 + 70,
        ),
        itemCount: _items.length,
        itemBuilder: (ctx, i) {
          final it = _items[i];
          return PosterTile(
            width: w,
            art: it.thumb,
            title: it.title,
            subtitle: it.label2.isNotEmpty ? it.label2 : null,
            folder: it.folder,
            autofocus: i == 0,
            onTap: () => _open(it),
            onLongPress: () => _more(it),
          );
        },
      );
    });
  }
}
