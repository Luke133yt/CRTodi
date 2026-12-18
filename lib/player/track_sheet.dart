import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import '../core/i18n.dart';

String _trackLabel(BuildContext context, String id, String? title, String? lang) {
  if (id == 'no') return context.tr('Off');
  if (id == 'auto') return context.tr('Auto');
  final parts = <String>[
    if (title != null && title.isNotEmpty) title,
    if (lang != null && lang.isNotEmpty) lang.toUpperCase(),
  ];
  return parts.isEmpty ? '#$id' : parts.join(' · ');
}

/// Audio / subtitle track picker (Kodi style).
Future<void> showTrackSheet(BuildContext context, Player player,
    {required bool subtitles}) {
  final tracks = player.state.tracks;
  final cur = player.state.track;
  final audio = tracks.audio.where((t) => t.id != 'auto' && t.id != 'no').toList();
  final subs = tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no').toList();
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: const Color(0xFF14161F),
    builder: (ctx) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(subtitles ? ctx.tr('Subtitles') : ctx.tr('Audio'),
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          ),
          if (subtitles) ...[
            ListTile(
              autofocus: cur.subtitle.id == 'no',
              title: Text(ctx.tr('Off')),
              selected: cur.subtitle.id == 'no',
              onTap: () {
                player.setSubtitleTrack(SubtitleTrack.no());
                Navigator.pop(ctx);
              },
            ),
            for (final t in subs)
              ListTile(
                title: Text(_trackLabel(ctx, t.id, t.title, t.language)),
                selected: cur.subtitle.id == t.id,
                onTap: () {
                  player.setSubtitleTrack(t);
                  Navigator.pop(ctx);
                },
              ),
            if (subs.isEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(ctx.tr('No subtitle tracks in this stream.')),
              ),
          ] else ...[
            for (final t in audio)
              ListTile(
                autofocus: cur.audio.id == t.id,
                title: Text(_trackLabel(ctx, t.id, t.title, t.language)),
                selected: cur.audio.id == t.id,
                onTap: () {
                  player.setAudioTrack(t);
                  Navigator.pop(ctx);
                },
              ),
            if (audio.isEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(ctx.tr('No alternative audio tracks.')),
              ),
          ],
        ],
      ),
    ),
  );
}
