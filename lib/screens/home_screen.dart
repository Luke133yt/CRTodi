import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../addons/addon_host.dart';
import '../addons/search_utils.dart';
import '../core/i18n.dart';
import '../core/links.dart';
import '../core/platform_info.dart';
import '../core/settings.dart';
import '../library/community.dart';
import '../library/history.dart';
import '../library/recommendations.dart';
import '../library/tmdb.dart';
import '../library/trakt.dart';
import '../player/play_request.dart';
import '../player/player_screen.dart';
import '../ui/dialogs.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import '../yourtv/yourtv_player_screen.dart';
import '../yourtv/yourtv_store.dart';
import 'directory_screen.dart';

/// Nuvio / Stremio style home: hero banner, trending from TMDB, personalised
/// Trakt recommendations (when connected), community lists, continue watching
/// and the user's own TV channels.
class HomeScreen extends StatefulWidget {
  final void Function(String tabId) goTo;
  const HomeScreen({super.key, required this.goTo});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _requested = false;
  List<TmdbMatch> _trending = const [];
  bool _trendingLoading = false;
  String? _trendingError;
  String _trendingKey = '';
  String _trendingLang = '';

  Future<void> _play(PlayRequest r) async {
    await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => PlayerScreen(request: r)));
    if (!mounted) return;
    final recs = context.read<RecommendationService>();
    recs.refresh(context.read<HistoryStore>(), context.read<AddonHost>(), force: true);
  }

  void _scheduleLoads(
    AddonHost host,
    RecommendationService recs,
    HistoryStore history,
    TraktService trakt,
    CommunityService community,
  ) {
    if (!host.ready || _requested) return;
    _requested = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      recs.refresh(history, host);
      community.load();
      if (trakt.connected) trakt.refreshRecommendations();
    });
  }

  void _maybeLoadTrending(AppSettings settings) {
    final key = settings.tmdbApiKey.trim();
    final lang = settings.language;
    if (key.isEmpty) return;
    if (_trendingLoading || (key == _trendingKey && lang == _trendingLang)) return;
    _trendingKey = key;
    _trendingLang = lang;
    _trendingLoading = true;
    _trendingError = null;
    final client = TmdbClient(key, language: TmdbClient.localeFor(lang));
    client.trending(limit: 20).then((list) {
      if (!mounted) return;
      setState(() {
        _trending = list;
        _trendingLoading = false;
        _trendingError = null;
      });
    }).catchError((Object e) {
      if (!mounted) return;
      setState(() {
        _trendingError = '$e';
        _trendingLoading = false;
      });
    });
  }

  Future<void> _refresh(AppSettings settings, TraktService trakt,
      CommunityService community, HistoryStore history, AddonHost host) async {
    final recs = context.read<RecommendationService>();
    await Future.wait([
      recs.refresh(history, host, force: true),
      community.load(force: true),
      if (trakt.connected) trakt.refreshRecommendations(force: true),
    ]);
    if (mounted) {
      _trendingKey = '';
      _trendingLang = '';
      _maybeLoadTrending(settings);
    }
  }

  /// Resolves a title (trending / Trakt / community) through the installed
  /// on-demand add-ons and opens its listing or plays it.
  Future<void> _openTitle({
    required String title,
    String? type,
    int? year,
  }) async {
    final host = context.read<AddonHost>();
    if (!host.ready) {
      showNotice(context, context.tr('The add-on engine is not running'));
      return;
    }
    final status = ValueNotifier<String>('');
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        content: Row(children: [
          const CircularProgressIndicator(),
          const SizedBox(width: 16),
          Expanded(
            child: ValueListenableBuilder<String>(
              valueListenable: status,
              builder: (_, v, __) => Text(
                  v.isEmpty
                      ? ctx.tr('Searching in your add-ons...')
                      : ctx.tr('Searching in {addon}...', {'addon': v})),
            ),
          ),
        ]),
      ),
    );
    AddonSearchHit? hit;
    try {
      hit = await findTitleInAddons(host,
          title: title,
          mediaType: type,
          year: year,
          onTrying: (name) => status.value = name);
    } finally {
      if (mounted) Navigator.of(context, rootNavigator: true).pop();
      status.dispose();
    }
    if (!mounted) return;
    if (hit == null) {
      showNotice(
          context,
          context.tr('No add-on found "{t}". Install an add-on that offers it or use its search.',
              {'t': title}));
      return;
    }
    if (hit.item.folder) {
      await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => DirectoryScreen(
              addonId: hit!.addonId, url: hit.item.url, title: hit.item.title)));
    } else {
      await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => PlayerScreen(
              request: PlayRequest.fromItem(hit!.item, addonId: hit.addonId))));
    }
  }

  Future<void> _showTitleDetails({
    required String title,
    required String overview,
    String? meta,
    String? note,
    String? type,
    int? year,
  }) async {
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (meta != null && meta.isNotEmpty) ...[
                  Text(meta,
                      style: const TextStyle(
                          color: CrtColors.accent, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                ],
                Text(
                    overview.trim().isEmpty
                        ? ctx.tr('No description available.')
                        : overview.trim(),
                    style: const TextStyle(height: 1.35)),
                if (note != null && note.trim().isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(note.trim(),
                      style: const TextStyle(color: CrtColors.textDim)),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(ctx.tr('Close'))),
          FilledButton.icon(
              autofocus: true,
              onPressed: () => Navigator.pop(ctx, true),
              icon: const Icon(Icons.play_arrow),
              label: Text(ctx.tr('Play'))),
        ],
      ),
    );
    if (go == true && mounted) {
      await _openTitle(title: title, type: type, year: year);
    }
  }

  Future<void> _openCommunityList(CommunityList list) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(list.name),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520, maxHeight: 460),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (list.description.isNotEmpty) ...[
              Align(
                alignment: Alignment.centerLeft,
                child: Text(list.description,
                    style: const TextStyle(color: CrtColors.textDim)),
              ),
            ],
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                  '${list.country} · ${list.username} · ${ctx.tr('{n} shows', {'n': '${list.shows.length}'})}',
                  style: const TextStyle(
                      color: CrtColors.accent,
                      fontWeight: FontWeight.w700,
                      fontSize: 12)),
            ),
            const SizedBox(height: 8),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final s in list.shows)
                    ListTile(
                      dense: true,
                      leading: Icon(
                          s.type == 'movie'
                              ? Icons.movie_outlined
                              : Icons.tv_outlined,
                          size: 20),
                      title: Text(s.title),
                      subtitle: Text([
                        s.type == 'movie'
                            ? ctx.tr('Movie')
                            : ctx.tr('Series'),
                        if (s.year != null) '${s.year}',
                        if (s.note.isNotEmpty) s.note,
                      ].join(' · ')),
                      trailing: const Icon(Icons.play_arrow, color: CrtColors.accent),
                      onTap: () {
                        Navigator.pop(ctx);
                        _openTitle(
                            title: s.title, type: s.type, year: s.year);
                      },
                    ),
                ],
              ),
            ),
          ]),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(ctx.tr('Close'))),
        ],
      ),
    );
  }

  String _mediaMeta(String type, int? year, double rating) {
    final parts = <String>[
      type == 'movie' ? context.tr('Movie') : context.tr('Series'),
      if (year != null) '$year',
      if (rating > 0) '★ ${rating.toStringAsFixed(1)}',
    ];
    return parts.join(' · ');
  }

  int? _yearOf(String? iso) {
    if (iso == null || iso.length < 4) return null;
    return int.tryParse(iso.substring(0, 4));
  }

  @override
  Widget build(BuildContext context) {
    final host = context.watch<AddonHost>();
    final history = context.watch<HistoryStore>();
    final recs = context.watch<RecommendationService>();
    final yourtv = context.watch<YourTvStore>();
    final settings = context.watch<AppSettings>();
    final trakt = context.watch<TraktService>();
    final community = context.watch<CommunityService>();

    if (host.ready) {
      _scheduleLoads(host, recs, history, trakt, community);
      _maybeLoadTrending(settings);
    }

    if (!host.ready) {
      return Center(
        child: host.startError != null
            ? EmptyState(
                icon: Icons.memory,
                title: context.tr('The add-on engine is not running'),
                message: host.startError)
            : Column(mainAxisSize: MainAxisSize.min, children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 14),
                Text(context.tr('Starting the add-on engine...'),
                    style: const TextStyle(color: CrtColors.textDim)),
              ]),
      );
    }

    final cont = history.continueWatching;
    final recent = history.all.take(20).toList();
    final addons = host.videoAddons;
    final hasTmdbKey = settings.tmdbApiKey.trim().isNotEmpty;
    final trending = hasTmdbKey ? _trending : const <TmdbMatch>[];
    final traktRecs = trakt.connected ? trakt.recommendations : const <TraktRecommendation>[];

    Widget? hero;
    if (cont.isNotEmpty) {
      final e = cont.first;
      hero = _Hero(
        art: e.fanart ?? e.art,
        label: context.tr('Continue watching'),
        title: e.title,
        subtitle: e.subtitle ?? e.parentTitle ?? '',
        progress: e.progress,
        button: context.tr('Resume'),
        onPlay: () => _play(PlayRequest.fromHistory(e)),
      );
    } else if (!trakt.connected && recs.upNext.isNotEmpty) {
      final s = recs.upNext.first;
      hero = _Hero(
        art: s.item.fanart ?? s.item.thumb,
        label: context.tr('Up next'),
        title: s.item.title,
        subtitle: s.parentTitle,
        button: context.tr('Play'),
        onPlay: () => _play(PlayRequest.fromSuggestion(s)),
      );
    } else if (traktRecs.isNotEmpty) {
      final r = traktRecs.first;
      final art = r.backdrop.isNotEmpty ? r.backdrop : (r.poster.isNotEmpty ? r.poster : null);
      hero = _Hero(
        art: art,
        label: context.tr('Recommended by Trakt'),
        title: r.title,
        subtitle: r.overview.isNotEmpty
            ? r.overview
            : _mediaMeta(r.type, r.year, r.voteAverage),
        button: context.tr('Play'),
        onPlay: () => _openTitle(title: r.title, type: r.type, year: r.year),
      );
    } else if (trending.isNotEmpty) {
      final m = trending.first;
      final art = TmdbClient.imageUrl(m.backdrop ?? m.poster, size: 'w780');
      hero = _Hero(
        art: art,
        label: context.tr('Trending now'),
        title: m.title,
        subtitle: m.overview.isNotEmpty
            ? m.overview
            : _mediaMeta(m.type, _yearOf(m.releaseDate), m.voteAverage),
        button: context.tr('Play'),
        onPlay: () => _openTitle(
            title: m.title, type: m.type, year: _yearOf(m.releaseDate)),
      );
    }

    return RefreshIndicator(
      onRefresh: () => _refresh(settings, trakt, community, history, host),
      child: ListView(
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          hero ?? _Welcome(onAddons: () => widget.goTo('addons')),
          SectionRow(
            title: context.tr('Continue watching'),
            height: PosterTile.rowHeight(true),
            children: [
              for (final e in cont)
                PosterTile(
                  wide: true,
                  art: e.fanart ?? e.art,
                  title: e.title,
                  subtitle: e.subtitle ?? e.parentTitle,
                  progress: e.progress,
                  onTap: () => _play(PlayRequest.fromHistory(e)),
                  onLongPress: () => _historyMenu(e),
                ),
            ],
          ),
          // Trending from TMDB (needs a free API key in Settings).
          SectionRow(
            title: context.tr('Trending now'),
            height: PosterTile.rowHeight(false),
            trailing: _trendingLoading
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : (hasTmdbKey
                    ? IconButton(
                        tooltip: context.tr('Reload'),
                        icon: const Icon(Icons.refresh, size: 20),
                        onPressed: () {
                          setState(() {
                            _trendingKey = '';
                            _trendingLang = '';
                          });
                          _maybeLoadTrending(settings);
                        },
                      )
                    : null),
            children: [
              if (!hasTmdbKey)
                _InfoCard(
                  icon: Icons.local_fire_department_outlined,
                  title: context.tr('See what is trending'),
                  message: context.tr(
                      'Add a free TMDB API key in Settings to get trending shows and synopses.'),
                  action: context.tr('Open Settings'),
                  onTap: () => widget.goTo('settings'),
                )
              else if (_trendingError != null && trending.isEmpty)
                _InfoCard(
                  icon: Icons.cloud_off,
                  title: context.tr('Could not load trending'),
                  message: _trendingError!,
                  action: context.tr('Retry'),
                  onTap: () {
                    setState(() {
                      _trendingKey = '';
                      _trendingLang = '';
                    });
                    _maybeLoadTrending(settings);
                  },
                )
              else
                for (final m in trending)
                  PosterTile(
                    art: TmdbClient.imageUrl(m.poster ?? m.backdrop, size: 'w500'),
                    title: m.title,
                    subtitle: _mediaMeta(m.type, _yearOf(m.releaseDate), m.voteAverage),
                    onTap: () => _openTitle(
                        title: m.title,
                        type: m.type,
                        year: _yearOf(m.releaseDate)),
                    onLongPress: () => _showTitleDetails(
                      title: m.title,
                      overview: m.overview,
                      meta: _mediaMeta(
                          m.type, _yearOf(m.releaseDate), m.voteAverage),
                      type: m.type,
                      year: _yearOf(m.releaseDate),
                    ),
                  ),
            ],
          ),
          // Recommendations: when Trakt is connected it replaces the local
          // recommendations derived from the add-on sources.
          if (trakt.connected) ...[
            SectionRow(
              title: context.tr('Recommended by Trakt'),
              height: PosterTile.rowHeight(false),
              trailing: trakt.loadingRecs
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : (traktRecs.isEmpty && trakt.recsError != null
                      ? IconButton(
                          tooltip: context.tr('Retry'),
                          icon: const Icon(Icons.refresh, size: 20),
                          onPressed: () =>
                              trakt.refreshRecommendations(force: true),
                        )
                      : null),
              children: [
                if (traktRecs.isEmpty && !trakt.loadingRecs)
                  _InfoCard(
                    icon: Icons.thumb_up_alt_outlined,
                    title: context.tr('No Trakt recommendations yet'),
                    message: trakt.recsError ??
                        context.tr(
                            'Watch something on Trakt (or rate a few titles) and your personalised suggestions will appear here.'),
                    action: context.tr('Refresh'),
                    onTap: () => trakt.refreshRecommendations(force: true),
                  ),
                for (final r in traktRecs)
                  PosterTile(
                    art: r.poster.isNotEmpty ? r.poster : (r.backdrop.isNotEmpty ? r.backdrop : null),
                    title: r.title,
                    subtitle: _mediaMeta(r.type, r.year, r.voteAverage),
                    onTap: () =>
                        _openTitle(title: r.title, type: r.type, year: r.year),
                    onLongPress: () => _showTitleDetails(
                      title: r.title,
                      overview: r.overview,
                      meta: _mediaMeta(r.type, r.year, r.voteAverage),
                      type: r.type,
                      year: r.year,
                    ),
                  ),
              ],
            ),
          ] else ...[
            SectionRow(
              title: context.tr('Up next'),
              height: PosterTile.rowHeight(true),
              trailing: recs.loading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : null,
              children: [
                for (final s in recs.upNext)
                  PosterTile(
                    wide: true,
                    art: s.item.fanart ?? s.item.thumb,
                    title: s.item.title,
                    subtitle: s.parentTitle,
                    onTap: () => _play(PlayRequest.fromSuggestion(s)),
                  ),
              ],
            ),
            SectionRow(
              title: recs.moreTitle.isEmpty
                  ? context.tr('More from your sources')
                  : context.tr('More like {title}', {'title': recs.moreTitle}),
              height: PosterTile.rowHeight(false),
              children: [
                for (final s in recs.more)
                  PosterTile(
                    art: s.item.thumb,
                    title: s.item.title,
                    subtitle: s.item.label2.isNotEmpty ? s.item.label2 : null,
                    folder: s.item.folder,
                    onTap: () => s.item.folder
                        ? Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => DirectoryScreen(
                                addonId: s.addonId,
                                url: s.item.url,
                                title: s.item.title)))
                        : _play(PlayRequest.fromSuggestion(s)),
                  ),
              ],
            ),
          ],
          // Community lists fetched from the GitHub repository.
          SectionRow(
            title: context.tr('Community shows'),
            height: 154,
            trailing: community.loading
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : IconButton(
                    tooltip: context.tr('Reload'),
                    icon: const Icon(Icons.refresh, size: 20),
                    onPressed: () => community.load(force: true),
                  ),
            children: [
              if (community.lists.isEmpty)
                _CommunityInfoCard(loading: community.loading)
              else
                for (final l in community.lists)
                  _CommunityListCard(
                    list: l,
                    onTap: () => _openCommunityList(l),
                  ),
            ],
          ),
          SectionRow(
            title: context.tr('Your TV'),
            height: 150,
            trailing: TextButton(
                onPressed: () => widget.goTo('yourtv'),
                child: Text(context.tr('See all'))),
            children: [
              for (final c in yourtv.channels)
                _ChannelChip(
                  number: c.number,
                  name: c.name,
                  color: Color(c.color),
                  shows: c.shows.length,
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => YourTvPlayerScreen(channelId: c.id))),
                ),
            ],
          ),
          SectionRow(
            title: context.tr('Recently watched'),
            height: PosterTile.rowHeight(false),
            children: [
              for (final e in recent)
                PosterTile(
                  art: e.art ?? e.fanart,
                  title: e.title,
                  subtitle: e.subtitle ?? e.parentTitle,
                  progress: e.finished ? null : e.progress,
                  onTap: () => _play(PlayRequest.fromHistory(e)),
                  onLongPress: () => _historyMenu(e),
                ),
            ],
          ),
          SectionRow(
            title: context.tr('Your add-ons'),
            height: 128,
            trailing: TextButton(
                onPressed: () => widget.goTo('addons'),
                child: Text(context.tr('See all'))),
            children: [
              for (final a in addons)
                _AddonChip(
                  name: a.name,
                  icon: a.icon,
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => DirectoryScreen(
                          addonId: a.id, url: a.rootUrl, title: a.name))),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _historyMenu(HistoryEntry e) async {
    final i = await pickOne(context, e.title, [
      context.tr('Remove from history'),
      context.tr('Cancel'),
    ]);
    if (i == 0 && mounted) context.read<HistoryStore>().remove(e.id);
  }
}

class _Hero extends StatelessWidget {
  final String? art;
  final String label;
  final String title;
  final String subtitle;
  final double? progress;
  final String button;
  final VoidCallback onPlay;

  const _Hero({
    required this.art,
    required this.label,
    required this.title,
    required this.subtitle,
    this.progress,
    required this.button,
    required this.onPlay,
  });

  @override
  Widget build(BuildContext context) {
    final tv = PlatformInfo.tvLayout;
    final h = tv ? 340.0 : 230.0;
    return SizedBox(
      height: h,
      child: Stack(fit: StackFit.expand, children: [
        ArtImage(art),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [CrtColors.bg, Color(0x990A0B10), Color(0x330A0B10)],
              stops: [0.0, 0.45, 1.0],
            ),
          ),
        ),
        Positioned(
          left: 20,
          right: 20,
          bottom: 18,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label.toUpperCase(),
                style: const TextStyle(
                    color: CrtColors.accent,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.4,
                    fontSize: 12)),
            const SizedBox(height: 4),
            Text(title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: tv ? 34 : 24, fontWeight: FontWeight.w800)),
            if (subtitle.isNotEmpty)
              Text(subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: CrtColors.textDim)),
            if (progress != null && progress! > 0) ...[
              const SizedBox(height: 8),
              SizedBox(
                width: 220,
                child: LinearProgressIndicator(value: progress, minHeight: 4),
              ),
            ],
            const SizedBox(height: 12),
            FilledButton.icon(
              autofocus: true,
              onPressed: onPlay,
              icon: const Icon(Icons.play_arrow),
              label: Text(button),
            ),
          ]),
        ),
      ]),
    );
  }
}

class _Welcome extends StatelessWidget {
  final VoidCallback onAddons;
  const _Welcome({required this.onAddons});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.all(20),
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: CrtColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: CrtColors.accent.withValues(alpha: 0.35)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Image.asset('assets/branding/icon.png',
                width: 42,
                height: 42,
                errorBuilder: (_, __, ___) => const SizedBox.shrink()),
          ),
          const SizedBox(width: 12),
          const Text('CRTodi',
              style: TextStyle(
                  fontSize: 30, fontWeight: FontWeight.w900, color: CrtColors.accent)),
        ]),
        const SizedBox(height: 6),
        Text(context.tr(
            'Watch with your Kodi video add-ons, or build your own TV station. Start by installing an add-on.')),
        const SizedBox(height: 14),
        FilledButton.icon(
            autofocus: true,
            onPressed: onAddons,
            icon: const Icon(Icons.extension),
            label: Text(context.tr('Open add-ons'))),
      ]),
    );
  }
}

class _InfoCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final String action;
  final VoidCallback onTap;
  const _InfoCard({
    required this.icon,
    required this.title,
    required this.message,
    required this.action,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 330,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: CrtColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: CrtColors.surfaceHigh),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(icon, color: CrtColors.accent, size: 20),
          const SizedBox(width: 8),
          Expanded(
              child: Text(title,
                  style: const TextStyle(fontWeight: FontWeight.w700))),
        ]),
        const SizedBox(height: 6),
        Text(message,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: CrtColors.textDim, fontSize: 12)),
        const SizedBox(height: 8),
        TextButton(onPressed: onTap, child: Text(action)),
      ]),
    );
  }
}

class _CommunityInfoCard extends StatelessWidget {
  final bool loading;
  const _CommunityInfoCard({required this.loading});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 330,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: CrtColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: CrtColors.surfaceHigh),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(context.tr('No community lists loaded yet'),
            style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Text(
            loading
                ? context.tr('Loading community shows...')
                : context.tr(
                    'Add your own list on GitHub under CommunityTV/<Country>/<Username>/, or browse the repository.'),
            style: const TextStyle(color: CrtColors.textDim, fontSize: 12)),
        const SizedBox(height: 8),
        ExternalLink(
          url: kCommunityUrl,
          label: context.tr('Open community repository'),
          icon: Icons.open_in_new,
        ),
      ]),
    );
  }
}

class _CommunityListCard extends StatelessWidget {
  final CommunityList list;
  final VoidCallback onTap;
  const _CommunityListCard({required this.list, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return FocusCard(
      onTap: onTap,
      builder: (_, __) => Container(
        width: 250,
        height: 136,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: CrtColors.surface,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              CrtColors.accent.withValues(alpha: 0.16),
              CrtColors.surface,
            ],
          ),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.groups_outlined, size: 18, color: CrtColors.accent),
            const SizedBox(width: 6),
            Expanded(
              child: Text('${list.country} · ${list.username}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: CrtColors.textDim, fontSize: 11.5)),
            ),
          ]),
          const Spacer(),
          Text(list.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          const SizedBox(height: 2),
          Text(
              list.description.isNotEmpty
                  ? list.description
                  : context.tr('{n} shows', {'n': '${list.shows.length}'}),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: CrtColors.textDim, fontSize: 12)),
        ]),
      ),
    );
  }
}

class _ChannelChip extends StatelessWidget {
  final int number;
  final String name;
  final Color color;
  final int shows;
  final VoidCallback onTap;
  const _ChannelChip(
      {required this.number,
      required this.name,
      required this.color,
      required this.shows,
      required this.onTap});

  @override
  Widget build(BuildContext context) {
    return FocusCard(
      onTap: onTap,
      builder: (_, __) => Container(
        width: 190,
        height: 120,
        padding: const EdgeInsets.all(14),
        color: CrtColors.surface,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
            decoration:
                BoxDecoration(color: color, borderRadius: BorderRadius.circular(6)),
            child: Text('$number',
                style: const TextStyle(
                    color: Colors.black, fontWeight: FontWeight.w900)),
          ),
          const Spacer(),
          Text(name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
          Text(context.tr('{n} shows', {'n': '$shows'}),
              style: const TextStyle(color: CrtColors.textDim, fontSize: 12)),
        ]),
      ),
    );
  }
}

class _AddonChip extends StatelessWidget {
  final String name;
  final String icon;
  final VoidCallback onTap;
  const _AddonChip({required this.name, required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 96,
      child: Column(children: [
        FocusCard(
          onTap: onTap,
          radius: 18,
          builder: (_, __) => SizedBox(
              width: 80,
              height: 80,
              child: ArtImage(icon, icon: Icons.extension)),
        ),
        const SizedBox(height: 6),
        Text(name,
            maxLines: 2,
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12)),
      ]),
    );
  }
}
