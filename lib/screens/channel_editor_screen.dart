import 'dart:io';
import 'dart:math';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../addons/addon_host.dart';
import '../addons/search_utils.dart';
import '../core/i18n.dart';
import '../core/settings.dart';
import '../core/storage.dart';
import '../library/community.dart';
import '../library/tmdb.dart';
import '../ui/dialogs.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import '../yourtv/episode_scanner.dart';
import '../yourtv/models.dart';
import '../yourtv/yourtv_store.dart';
import 'directory_screen.dart';
import 'timetable_screen.dart';

const _palette = <int>[
  0xFF4FE3C1, 0xFFFFB454, 0xFFFF6B6B, 0xFF7AA2FF,
  0xFFC792EA, 0xFFA3E635, 0xFFF472B6, 0xFFFFFFFF,
];

/// Creates / edits a channel: name, number, colour, shows (with manually
/// chosen sources), adverts and transmission hours.
class ChannelEditorScreen extends StatefulWidget {
  final String? channelId;
  const ChannelEditorScreen({super.key, this.channelId});

  @override
  State<ChannelEditorScreen> createState() => _ChannelEditorScreenState();
}

class _ChannelEditorScreenState extends State<ChannelEditorScreen> {
  late final YourTvStore _store;
  late Channel _c;
  late final bool _isNew;
  final _name = TextEditingController();

  @override
  void initState() {
    super.initState();
    _store = context.read<YourTvStore>();
    final existing = widget.channelId == null ? null : _store.byId(widget.channelId!);
    _isNew = existing == null;
    _c = existing ??
        Channel(number: _store.nextNumber(), name: '');
    _name.text = _c.name;
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    _c.name = _name.text.trim().isEmpty ? 'Channel ${_c.number}' : _name.text.trim();
    _store.upsert(_c);
  }

  /// Source picker: an add-on (browse its menus), a direct URL, or a file.
  Future<PickResult?> _pickSource() async {
    final host = context.read<AddonHost>();
    final options = <String>[
      for (final a in host.videoAddons) a.name,
      context.tr('Direct URL (http, m3u8...)'),
      context.tr('File on this device'),
    ];
    final i = await pickOne(context, context.tr('Choose the source'), options);
    if (i == null || !mounted) return null;
    final addons = host.videoAddons;
    if (i < addons.length) {
      final a = addons[i];
      return Navigator.of(context).push<PickResult>(MaterialPageRoute(
          builder: (_) => DirectoryScreen(
              addonId: a.id, url: a.rootUrl, title: a.name, pick: true)));
    }
    if (i == addons.length) {
      final u = await promptText(context,
          title: context.tr('Stream URL'), hint: 'https://...');
      if (u == null || u.trim().isEmpty) return null;
      return PickResult(
          addonId: '', url: u.trim(), title: Uri.tryParse(u.trim())?.pathSegments.lastOrNull ?? u.trim(), isFolder: false);
    }
    final r = await FilePicker.platform.pickFiles(type: FileType.video);
    final f = r?.files.single;
    if (f?.path == null) return null;
    return PickResult(addonId: '', url: f!.path!, title: f.name, isFolder: false);
  }

  Future<void> _addShow() async {
    final r = await _pickSource();
    if (r == null || !mounted) return;
    var mode = ShowMode.single;
    var source = ShowSource(addonId: r.addonId, url: r.url, isFolder: r.isFolder);
    String? startUrl;
    if (r.isFolder) {
      final m = await pickOne(context, context.tr('How should "{t}" play?', {'t': r.title}), [
        context.tr('Next episode each time'),
        context.tr('Start from a random episode'),
      ]);
      if (m == null) return;
      mode = m == 0 ? ShowMode.nextEpisode : ShowMode.randomEpisode;
    } else if (r.parentUrl != null && r.parentUrl != r.url) {
      // Picked a single episode inside a listing that looks like a series:
      // let the channel use the whole listing, starting from this episode.
      final m = await pickOne(context, r.title, [
        context.tr('Next episode each time (from this episode)'),
        context.tr('Start from a random episode'),
        context.tr('Play just this video'),
      ]);
      if (m == null || !mounted) return;
      if (m == 2) {
        mode = ShowMode.single;
      } else {
        source = ShowSource(addonId: r.addonId, url: r.parentUrl!, isFolder: true);
        if (m == 0) {
          mode = ShowMode.nextEpisode;
          startUrl = r.url;
        } else {
          mode = ShowMode.randomEpisode;
        }
      }
    }
    setState(() => _c.shows.add(ShowEntry(
        title: r.title,
        art: r.art,
        source: source,
        mode: mode,
        startUrl: startUrl,
        randomStartPending: mode == ShowMode.randomEpisode)));
    _save();
  }

  Future<void> _importFromCommunityTV() async {
    final community = context.read<CommunityService>();
    if (community.loading) {
      showNotice(context, context.tr('Loading community lists...'));
      return;
    }
    if (community.lists.isEmpty) {
      final ok = await confirm(context, context.tr('No community lists cached. Download from GitHub?'));
      if (!ok || !mounted) return;
      await community.load(force: true);
      if (!mounted) return;
    }
    if (community.lists.isEmpty) {
      showNotice(context, context.tr('No community lists available.'));
      return;
    }
    final i = await pickOne(context, context.tr('Choose a community list to import as a channel'), [
      for (final l in community.lists) '${l.country} · ${l.username} · ${l.name} (${l.shows.length} shows)',
    ]);
    if (i == null || !mounted) return;
    final list = community.lists[i];
    await _createChannelFromCommunityList(list);
  }

  Future<void> _createChannelFromCommunityList(CommunityList list) async {
    final host = context.read<AddonHost>();
    final addedShows = <ShowEntry>[];
    for (final cs in list.shows) {
      final hit = await findTitleInAddons(
        host,
        title: cs.title,
        mediaType: cs.type,
        year: cs.year,
        budget: const Duration(seconds: 15),
      );
      if (hit != null) {
        final source = ShowSource(addonId: hit.addonId, url: hit.item.url, isFolder: hit.item.folder);
        final mode = cs.type == 'tv' ? ShowMode.nextEpisode : ShowMode.single;
        final art = hit.item.art['fanart'] ?? hit.item.art['poster'] ?? hit.item.art['thumb'];
        addedShows.add(ShowEntry(
          title: cs.title,
          art: art?.isNotEmpty == true ? art : null,
          source: source,
          mode: mode,
          randomStartPending: mode == ShowMode.randomEpisode,
        ));
      }
    }
    if (!mounted) return;
    if (addedShows.isEmpty) {
      showNotice(context, context.tr('None of the shows in this list were found in your installed add-ons.'));
      return;
    }
    setState(() {
      _c.shows.addAll(addedShows);
      _c.name = list.name;
      _c.color = 0xFF4FE3C1;
    });
    _save();
    showNotice(context, context.tr('Imported {n} shows from "{name}"', {'n': '${addedShows.length}', 'name': list.name}));
  }

  Future<void> _addAd() async {
    final r = await _pickSource();
    if (r == null || r.isFolder || !mounted) {
      if (r != null && r.isFolder && mounted) {
        showNotice(context, context.tr('Pick a single video as an advert.'));
      }
      return;
    }
    setState(() => _c.ads.add(AdEntry(
        title: r.title,
        source: ShowSource(addonId: r.addonId, url: r.url))));
    _save();
  }

  Future<bool> _ensureEpisodes(ShowEntry s) async {
    if (s.episodes.isNotEmpty) return true;
    final host = context.read<AddonHost>();
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        content: Row(children: [
          const CircularProgressIndicator(),
          const SizedBox(width: 18),
          Expanded(child: Text(ctx.tr('Scanning episodes...'))),
        ]),
      ),
    );
    List<EpisodeRef> list = const [];
    try {
      list = await EpisodeScanner(host).scan(s.source.url);
    } catch (_) {
      list = const [];
    }
    if (mounted) Navigator.of(context, rootNavigator: true).pop();
    if (!mounted) return false;
    setState(() {
      s.episodes = list;
      resolveShowStartUrl(s);
    });
    _save();
    return list.isNotEmpty;
  }

  String _episodeLabel(EpisodeRef e) {
    final pre = (e.season > 0 || e.episode > 0)
        ? 'S${e.season.toString().padLeft(2, '0')}E${e.episode.toString().padLeft(2, '0')} · '
        : '';
    return '$pre${e.title}';
  }

  void _applyRandomStart(ShowEntry s) {
    final list = s.effectiveEpisodes;
    s.mode = ShowMode.randomEpisode;
    s.episodeBaseMs = DateTime.now().millisecondsSinceEpoch;
    if (list.isEmpty) {
      s.randomStartPending = true;
      s.startEpisode = 0;
    } else {
      s.startEpisode = Random().nextInt(list.length);
      s.randomStartPending = false;
    }
  }

  Future<void> _chooseStartEpisode(ShowEntry s) async {
    final ok = await _ensureEpisodes(s);
    if (!mounted) return;
    final list = s.effectiveEpisodes;
    if (!ok || list.isEmpty) {
      showNotice(context, context.tr('No episodes found in "{t}"', {'t': s.title}));
      return;
    }
    final i = await pickOne(context, context.tr('Choose start episode'),
        [for (final e in list) _episodeLabel(e)]);
    if (i == null || !mounted) return;
    setState(() {
      s.mode = ShowMode.nextEpisode;
      s.startEpisode = i;
      s.startUrl = null;
      s.randomStartPending = false;
      s.episodeBaseMs = DateTime.now().millisecondsSinceEpoch;
    });
    _save();
  }

  Future<void> _chooseRandomEpisode(ShowEntry s) async {
    await _ensureEpisodes(s);
    if (!mounted) return;
    final list = s.effectiveEpisodes;
    if (list.isEmpty) {
      showNotice(context, context.tr('No episodes found in "{t}"', {'t': s.title}));
      return;
    }
    setState(() => _applyRandomStart(s));
    _save();
    final chosen = list[s.startEpisode % list.length];
    if (mounted) {
      showNotice(
          context,
          context.tr('Random start: {e}', {'e': _episodeLabel(chosen)}));
    }
  }

  Future<void> _setSeasonRange(ShowEntry s) async {
    await _ensureEpisodes(s);
    if (!mounted) return;
    final from = await promptText(context,
        title: context.tr('From season (0 = any)'),
        initial: '${s.seasonFrom}',
        numeric: true);
    if (from == null || !mounted) return;
    final to = await promptText(context,
        title: context.tr('To season (0 = any)'),
        initial: '${s.seasonTo}',
        numeric: true);
    if (to == null || !mounted) return;
    var f = int.tryParse(from.trim()) ?? 0;
    var t = int.tryParse(to.trim()) ?? 0;
    if (f < 0) f = 0;
    if (t < 0) t = 0;
    if (f > 0 && t > 0 && t < f) {
      final tmp = f;
      f = t;
      t = tmp;
    }
    setState(() {
      s.seasonFrom = f;
      s.seasonTo = t;
      s.startEpisode = 0;
      s.episodeBaseMs = DateTime.now().millisecondsSinceEpoch;
      if (s.mode == ShowMode.randomEpisode) {
        _applyRandomStart(s);
      } else if (s.mode != ShowMode.single) {
        s.mode = ShowMode.nextEpisode;
        s.randomStartPending = false;
      }
    });
    _save();
    final eff = s.effectiveEpisodes;
    if (mounted) {
      showNotice(
          context,
          context.tr('{n} episodes in range', {'n': '${eff.length}'}));
    }
  }

  Future<void> _editShow(ShowEntry s) async {
    final isSeries = s.mode != ShowMode.single || s.source.isFolder;
    final options = <String>[
      context.tr('Rename'),
      context.tr('Synopsis'),
      context.tr('Fetch synopsis from TMDB'),
      if (isSeries) context.tr('Episode synopsis'),
      if (isSeries) context.tr('Choose start episode'),
      if (isSeries) context.tr('Start from a random episode'),
      if (isSeries) context.tr('Season range'),
      s.hasFixedSlot
          ? context.tr('Change daily time slot')
          : context.tr('Set daily time slot'),
      if (s.hasFixedSlot) context.tr('Remove daily time slot'),
      context.tr('Reserve a fixed slot (minutes)'),
      context.tr('Forget scanned episodes'),
      context.tr('Remove'),
    ];
    final i = await pickOne(context, s.title, options);
    if (i == null || !mounted) return;
    final action = options[i];
    if (action == context.tr('Rename')) {
      final t = await promptText(context, title: context.tr('Title'), initial: s.title);
      if (t != null && t.trim().isNotEmpty) setState(() => s.title = t.trim());
    } else if (action == context.tr('Synopsis')) {
      final t = await promptText(context,
          title: context.tr('Synopsis'),
          initial: s.synopsis,
          maxLines: 6);
      if (t != null) setState(() => s.synopsis = t.trim());
    } else if (action == context.tr('Fetch synopsis from TMDB')) {
      await _fetchSynopsis(s);
    } else if (action == context.tr('Episode synopsis')) {
      await _editEpisodeSynopsis(s);
    } else if (action == context.tr('Choose start episode')) {
      await _chooseStartEpisode(s);
    } else if (action == context.tr('Start from a random episode')) {
      await _chooseRandomEpisode(s);
    } else if (action == context.tr('Season range')) {
      await _setSeasonRange(s);
    } else if (action == context.tr('Set daily time slot') ||
        action == context.tr('Change daily time slot')) {
      await _setFixedSlot(s);
    } else if (action == context.tr('Remove daily time slot')) {
      setState(() {
        s.fixedStartMinute = -1;
        s.fixedEndMinute = -1;
      });
    } else if (action == context.tr('Reserve a fixed slot (minutes)')) {
      final t = await promptText(context,
          title: context.tr('Minutes (0 = real duration)'),
          initial: '${s.slotMinutes}',
          numeric: true);
      final n = int.tryParse(t ?? '');
      if (n != null) setState(() => s.slotMinutes = n.clamp(0, 600));
    } else if (action == context.tr('Forget scanned episodes')) {
      setState(() {
        s.episodes = [];
        s.episodeCursor = 0;
        s.startEpisode = 0;
        s.episodeBaseMs = 0;
        if (s.mode == ShowMode.randomEpisode) s.randomStartPending = true;
      });
    } else if (action == context.tr('Remove')) {
      setState(() => _c.shows.remove(s));
    }
    _save();
  }

  Future<void> _fetchSynopsis(ShowEntry s) async {
    final settings = context.read<AppSettings>();
    final key = settings.tmdbApiKey.trim();
    if (key.isEmpty) {
      showNotice(context, context.tr('Add a TMDB API key in Settings first.'));
      return;
    }
    if (s.mode != ShowMode.single && s.episodes.isEmpty) {
      await _ensureEpisodes(s);
    }
    if (!mounted) return;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        content: Row(children: [
          const CircularProgressIndicator(),
          const SizedBox(width: 18),
          Expanded(child: Text(ctx.tr('Fetching from TMDB...'))),
        ]),
      ),
    );
    var ok = false;
    String? err;
    try {
      final tmdb = TmdbClient(key, language: TmdbClient.localeFor(settings.language));
      ok = await tmdb.enrichShow(s);
    } catch (e) {
      err = '$e';
    }
    if (mounted) Navigator.of(context, rootNavigator: true).pop();
    if (!mounted) return;
    setState(() {});
    _save();
    showNotice(
        context,
        err ??
            (ok
                ? context.tr('Synopsis updated from TMDB')
                : context.tr('No match found on TMDB')));
  }

  Future<void> _editEpisodeSynopsis(ShowEntry s) async {
    final ok = await _ensureEpisodes(s);
    if (!mounted) return;
    final list = s.effectiveEpisodes;
    if (!ok || list.isEmpty) {
      showNotice(context, context.tr('No episodes found in "{t}"', {'t': s.title}));
      return;
    }
    final i = await pickOne(context, context.tr('Episode synopsis'),
        [for (final e in list) _episodeLabel(e)]);
    if (i == null || !mounted) return;
    final t = await promptText(context,
        title: _episodeLabel(list[i]), initial: list[i].overview, maxLines: 5);
    if (t == null) return;
    setState(() => list[i].overview = t.trim());
  }

  Future<void> _openTimetable() async {
    _save();
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => TimetableScreen(channelId: _c.id)));
    if (mounted) setState(() {});
  }

  Future<void> _setFixedSlot(ShowEntry s) async {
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
    showNotice(context, context.tr('Shows with a daily time slot use the timetable.'));
  }

  Future<void> _pickWatermark() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.image, withData: true);
    final f = r?.files.single;
    if (f == null) return;
    try {
      final dst = Storage.file('watermark_${_c.id}');
      if (f.bytes != null) {
        await dst.writeAsBytes(f.bytes!, flush: true);
      } else if (f.path != null) {
        await File(f.path!).copy(dst.path);
      } else {
        return;
      }
      if (!mounted) return;
      setState(() => _c.watermarkPath = dst.path);
      _save();
    } catch (e) {
      if (mounted) showNotice(context, '$e');
    }
  }

  Future<void> _removeWatermark() async {
    final p = _c.watermarkPath;
    setState(() => _c.watermarkPath = null);
    _save();
    if (p == null || p.isEmpty) return;
    try {
      final f = File(p);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  String _cornerLabel(String corner) => switch (corner) {
        'tl' => context.tr('Top left'),
        'tr' => context.tr('Top right'),
        'bl' => context.tr('Bottom left'),
        _ => context.tr('Bottom right'),
      };

  Widget _watermarkSection(BuildContext context) {
    final path = _c.watermarkPath;
    final has = path != null && path.isNotEmpty;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Divider(height: 36),
      Text(context.tr('Channel watermark'),
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: SizedBox(
          width: 64,
          height: 40,
          child: has
              ? Image.file(File(path),
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) =>
                      const Icon(Icons.broken_image_outlined))
              : const Icon(Icons.branding_watermark_outlined),
        ),
        title: Text(has ? context.tr('Change logo') : context.tr('Upload logo')),
        subtitle: Text(context.tr(
            'PNG, WebP, JPEG or other image formats. Shown over the video on this channel.')),
        trailing: has
            ? IconButton(
                tooltip: context.tr('Remove'),
                icon: const Icon(Icons.close),
                onPressed: _removeWatermark)
            : null,
        onTap: _pickWatermark,
      ),
      if (has) ...[
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(
              '${context.tr('Watermark opacity')}: ${(_c.watermarkOpacity * 100).round()}%'),
          subtitle: Slider(
            min: 0.05,
            max: 1.0,
            value: _c.watermarkOpacity.clamp(0.05, 1.0),
            onChanged: (v) => setState(() => _c.watermarkOpacity = v),
            onChangeEnd: (_) => _save(),
          ),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(
              '${context.tr('Watermark size')}: ${(_c.watermarkScale * 100).round()}%'),
          subtitle: Slider(
            min: 0.04,
            max: 0.6,
            value: _c.watermarkScale.clamp(0.04, 0.6),
            onChanged: (v) => setState(() => _c.watermarkScale = v),
            onChangeEnd: (_) => _save(),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Wrap(spacing: 8, runSpacing: 8, children: [
            for (final corner in const ['tl', 'tr', 'bl', 'br'])
              ChoiceChip(
                label: Text(_cornerLabel(corner)),
                selected: _c.watermarkCorner == corner,
                onSelected: (_) {
                  setState(() => _c.watermarkCorner = corner);
                  _save();
                },
              ),
          ]),
        ),
      ],
    ]);
  }

  Future<void> _time(bool start) async {
    final cur = start ? _c.startMinute : _c.endMinute;
    final t = await showTimePicker(
        context: context, initialTime: TimeOfDay(hour: cur ~/ 60, minute: cur % 60));
    if (t == null) return;
    setState(() {
      if (start) {
        _c.startMinute = t.hour * 60 + t.minute;
      } else {
        _c.endMinute = t.hour * 60 + t.minute;
      }
    });
    _save();
  }

  String _hm(int m) =>
      '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final dayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return PopScope(
      onPopInvokedWithResult: (_, __) {
        if (_c.shows.isNotEmpty || !_isNew) _save();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_isNew ? context.tr('New channel') : context.tr('Edit channel')),
          actions: [
            if (!_isNew)
              IconButton(
                tooltip: context.tr('Delete channel'),
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  final nav = Navigator.of(context);
                  if (await confirm(context, context.tr('Delete this channel?'))) {
                    final wp = _c.watermarkPath;
                    _store.delete(_c.id);
                    if (wp != null && wp.isNotEmpty) {
                      try {
                        final f = File(wp);
                        if (await f.exists()) await f.delete();
                      } catch (_) {}
                    }
                    nav.pop();
                  }
                },
              ),
          ],
        ),
        body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 60), children: [
          TextField(
            controller: _name,
            decoration: InputDecoration(labelText: context.tr('Channel name')),
            onChanged: (_) => _save(),
          ),
          const SizedBox(height: 14),
          Row(children: [
            Text(context.tr('Number')),
            const SizedBox(width: 12),
            IconButton(
                onPressed: () => setState(() => _c.number = (_c.number - 1).clamp(1, 999)),
                icon: const Icon(Icons.remove_circle_outline)),
            Text('${_c.number}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            IconButton(
                onPressed: () => setState(() => _c.number = (_c.number + 1).clamp(1, 999)),
                icon: const Icon(Icons.add_circle_outline)),
          ]),
          Wrap(spacing: 8, children: [
            for (final col in _palette)
              InkWell(
                onTap: () => setState(() => _c.color = col),
                child: CircleAvatar(
                  radius: 15,
                  backgroundColor: Color(col),
                  child: _c.color == col
                      ? const Icon(Icons.check, size: 18, color: Colors.black)
                      : null,
                ),
              ),
          ]),
          SwitchListTile(
            secondary: const Icon(Icons.star_outline),
            title: Text(context.tr('Favorite channel')),
            subtitle: Text(context.tr('Show first in YourTV and mark it in GuideTV')),
            value: _c.favorite,
            onChanged: (v) {
              setState(() => _c.favorite = v);
              _save();
            },
          ),
          SwitchListTile(
            secondary: const Icon(Icons.lock_outline),
            title: Text(context.tr('Mature content (TV-MA)')),
            subtitle: Text(context.tr(
                'Hidden from YourTV and GuideTV when "Hide mature channels" is enabled in Settings')),
            value: _c.mature,
            onChanged: (v) {
              setState(() => _c.mature = v);
              _save();
            },
          ),
          const Divider(height: 36),
          _header(context.tr('Shows'), _addShow, extraAction: _importFromCommunityTV),
          if (_c.shows.isEmpty)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                  context.tr('Add shows from any of your add-ons. The channel runs on a wall-clock schedule that keeps going even while the app is closed.'),
                  style: const TextStyle(color: CrtColors.textDim)),
            ),
          ReorderableListView(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            onReorderItem: (a, b) {
              setState(() {
                _c.shows.insert(b, _c.shows.removeAt(a));
              });
              _save();
            },
            children: [
              for (final s in _c.shows)
                ListTile(
                  key: ValueKey(s.id),
                  leading: SizedBox(
                      width: 44,
                      height: 44,
                      child: ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: ArtImage(s.art, icon: Icons.movie_outlined))),
                  title: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(_showInfo(s),
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: const Icon(Icons.drag_handle),
                  onTap: () => _editShow(s),
                ),
            ],
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _openTimetable,
              icon: const Icon(Icons.view_timeline),
              label: Text(context.tr('Open timetable editor')),
            ),
          ),
          const Divider(height: 36),
          SwitchListTile(
            title: Text(context.tr('Adverts between shows')),
            value: _c.adsEnabled,
            onChanged: (v) {
              setState(() => _c.adsEnabled = v);
              _save();
            },
          ),
          if (_c.adsEnabled) ...[
            ListTile(
              title: Text(context.tr('Ad break length')),
              subtitle: Text('${_c.adBreakSec ~/ 60} min ${_c.adBreakSec % 60} s'),
              trailing: SizedBox(
                width: 200,
                child: Slider(
                  min: 30,
                  max: 600,
                  divisions: 19,
                  value: _c.adBreakSec.toDouble().clamp(30, 600),
                  onChanged: (v) => setState(() => _c.adBreakSec = v.round()),
                  onChangeEnd: (_) => _save(),
                ),
              ),
            ),
            _header(context.tr('Adverts'), _addAd),
            for (final a in _c.ads)
              ListTile(
                title: Text(a.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(a.source.isAddon ? a.source.addonId : context.tr('Direct')),
                trailing: IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () {
                    setState(() => _c.ads.remove(a));
                    _save();
                  },
                ),
              ),
          ],
          _watermarkSection(context),
          const Divider(height: 36),
          if (!_c.shows.any((s) => s.hasFixedSlot)) ...[
            SwitchListTile(
              title: Text(context.tr('Transmission hours')),
              subtitle: Text(context.tr(
                  'New shows only start inside this window. In a reserved slot, an episode is cut at the slot end only when it has aired less than 90% and would overrun by more than 10 minutes; otherwise it finishes and pushes the next show back.')),
              value: _c.windowEnabled,
              onChanged: (v) {
                setState(() => _c.windowEnabled = v);
                _save();
              },
            ),
            if (_c.windowEnabled) ...[
              Row(children: [
                Expanded(
                    child: ListTile(
                        title: Text(context.tr('From')),
                        subtitle: Text(_hm(_c.startMinute)),
                        onTap: () => _time(true))),
                Expanded(
                    child: ListTile(
                        title: Text(context.tr('To')),
                        subtitle: Text(_hm(_c.endMinute)),
                        onTap: () => _time(false))),
              ]),
              Wrap(spacing: 6, children: [
                for (var d = 1; d <= 7; d++)
                  FilterChip(
                    label: Text(context.tr(dayNames[d - 1])),
                    selected:
                        _c.weekdays.isEmpty || _c.weekdays.contains(d),
                    onSelected: (on) {
                      setState(() {
                        final cur = _c.weekdays.isEmpty
                            ? <int>[1, 2, 3, 4, 5, 6, 7]
                            : List<int>.from(_c.weekdays);
                        on ? cur.add(d) : cur.remove(d);
                        _c.weekdays = cur.length == 7
                            ? []
                            : (cur.toSet().toList()..sort());
                      });
                      _save();
                    },
                  ),
              ]),
            ],
          ] else
            ListTile(
              leading: const Icon(Icons.view_timeline),
              title: Text(context.tr('This channel uses the daily timetable')),
              subtitle: Text(context.tr(
                  'Shows air at their fixed daily times and gaps are off air. Remove all daily time slots to go back to the continuous stack.')),
            ),
        ]),
      ),
    );
  }

  String _showInfo(ShowEntry s) {
    final parts = <String>[
      s.source.isAddon ? s.source.addonId : context.tr('Direct'),
    ];
    if (s.mode == ShowMode.single) {
      parts.add(context.tr('Single'));
    } else {
      final eff = s.effectiveEpisodes;
      if (s.mode == ShowMode.randomEpisode) {
        if (s.randomStartPending || eff.isEmpty) {
          parts.add(context.tr('Random start'));
        } else {
          parts.add(context.tr('Random start: {e}',
              {'e': _episodeLabel(eff[s.startEpisode % eff.length])}));
        }
      } else if (eff.isNotEmpty && s.startEpisode > 0) {
        parts.add(context.tr('From {e}',
            {'e': _episodeLabel(eff[s.startEpisode % eff.length])}));
      } else {
        parts.add(context.tr('Next episode'));
      }
      if (s.seasonFrom > 0 || s.seasonTo > 0) {
        final a = s.seasonFrom > 0 ? '${s.seasonFrom}' : '1';
        final b = s.seasonTo > 0 ? '${s.seasonTo}' : '∞';
        parts.add('S$a-S$b');
      }
    }
    if (s.slotMinutes > 0) {
      parts.add(context.tr('{n} min slot', {'n': '${s.slotMinutes}'}));
    }
    if (s.hasFixedSlot) {
      parts.add('${_hm(s.fixedStartMinute)}-${_hm(s.fixedEndMinute)}');
    }
    return parts.join(' · ');
  }

  Widget _header(String t, VoidCallback onAdd, {VoidCallback? extraAction}) => Row(children: [
        Expanded(
            child: Text(t,
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
        if (extraAction != null)
          TextButton.icon(
              onPressed: extraAction,
              icon: const Icon(Icons.cloud_download_outlined),
              label: Text(context.tr('Import from CommunityTV'))),
        TextButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add),
            label: Text(context.tr('Add'))),
      ]);
}
