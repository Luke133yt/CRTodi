import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../addons/models.dart';
import '../core/platform_info.dart';
import 'theme.dart';

/// Network or local-file image with a graceful placeholder.
class ArtImage extends StatelessWidget {
  final String? src;
  final BoxFit fit;
  final IconData icon;
  final int? cacheWidth;

  const ArtImage(this.src,
      {super.key, this.fit = BoxFit.cover, this.icon = Icons.movie_outlined, this.cacheWidth});

  Widget _placeholder() => Container(
        color: CrtColors.surfaceHigh,
        alignment: Alignment.center,
        child: Icon(icon, color: CrtColors.textDim, size: 32),
      );

  @override
  Widget build(BuildContext context) {
    final s = src;
    if (s == null || s.isEmpty) return _placeholder();
    if (s.startsWith('http://') || s.startsWith('https://')) {
      return Image.network(
        s,
        fit: fit,
        cacheWidth: cacheWidth,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => _placeholder(),
        frameBuilder: (ctx, child, frame, sync) => sync
            ? child
            : AnimatedOpacity(
                opacity: frame == null ? 0 : 1,
                duration: const Duration(milliseconds: 250),
                child: child),
      );
    }
    final f = File(s);
    return Image.file(f,
        fit: fit,
        cacheWidth: cacheWidth,
        errorBuilder: (_, __, ___) => _placeholder());
  }
}

/// Focusable, remote-control friendly tile: grows and glows when focused with
/// the D-pad, supports OK/Enter, tap and long press (or the Menu key).
class FocusCard extends StatefulWidget {
  final Widget Function(BuildContext context, bool focused) builder;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool autofocus;
  final double radius;
  final double focusScale;

  const FocusCard({
    super.key,
    required this.builder,
    this.onTap,
    this.onLongPress,
    this.autofocus = false,
    this.radius = 14,
    this.focusScale = 1.06,
  });

  @override
  State<FocusCard> createState() => _FocusCardState();
}

class _FocusCardState extends State<FocusCard> {
  final FocusNode _node = FocusNode(debugLabel: 'FocusCard');
  bool _focused = false;

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final k = event.logicalKey;
    if (k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.select ||
        k == LogicalKeyboardKey.numpadEnter ||
        k == LogicalKeyboardKey.gameButtonA) {
      widget.onTap?.call();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.contextMenu ||
        k == LogicalKeyboardKey.gameButtonY) {
      if (widget.onLongPress != null) {
        widget.onLongPress!.call();
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(widget.radius);
    return Focus(
      focusNode: _node,
      autofocus: widget.autofocus,
      onKeyEvent: _onKey,
      onFocusChange: (f) {
        setState(() => _focused = f);
        if (f) {
          Scrollable.ensureVisible(context,
              alignment: 0.5,
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut);
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          _node.requestFocus();
          widget.onTap?.call();
        },
        onLongPress: widget.onLongPress,
        child: AnimatedScale(
          scale: _focused ? widget.focusScale : 1,
          duration: const Duration(milliseconds: 140),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            decoration: BoxDecoration(
              borderRadius: r,
              border: Border.all(
                  color: _focused ? CrtColors.accent : Colors.transparent,
                  width: 2.5),
              boxShadow: _focused
                  ? [
                      BoxShadow(
                          color: CrtColors.accent.withValues(alpha: 0.35),
                          blurRadius: 18)
                    ]
                  : const [],
            ),
            child: ClipRRect(
                borderRadius: BorderRadius.circular(widget.radius - 2),
                child: widget.builder(context, _focused)),
          ),
        ),
      ),
    );
  }
}

/// Poster (or wide thumbnail) tile used in every row of the app.
class PosterTile extends StatelessWidget {
  final String? art;
  final String title;
  final String? subtitle;
  final double? progress;
  final bool wide;
  final bool folder;
  final IconData fallbackIcon;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool autofocus;
  final double? width;

  const PosterTile({
    super.key,
    this.art,
    required this.title,
    this.subtitle,
    this.progress,
    this.wide = false,
    this.folder = false,
    this.fallbackIcon = Icons.movie_outlined,
    this.onTap,
    this.onLongPress,
    this.autofocus = false,
    this.width,
  });

  static double defaultWidth(bool wide) {
    final tv = PlatformInfo.tvLayout;
    return wide ? (tv ? 300.0 : 210.0) : (tv ? 170.0 : 128.0);
  }

  /// Height of a horizontal row that holds these tiles (image + 2 text lines + padding).
  static double rowHeight(bool wide) {
    final w = defaultWidth(wide);
    return (wide ? w * 9 / 16 : w * 3 / 2) + 82;
  }

  @override
  Widget build(BuildContext context) {
    final w = width ?? defaultWidth(wide);
    final h = wide ? w * 9 / 16 : w * 3 / 2;
    return SizedBox(
      width: w,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FocusCard(
            autofocus: autofocus,
            onTap: onTap,
            onLongPress: onLongPress,
            builder: (ctx, focused) => SizedBox(
              width: w,
              height: h,
              child: Stack(fit: StackFit.expand, children: [
                ArtImage(art,
                    icon: folder ? Icons.folder_outlined : fallbackIcon,
                    cacheWidth: (w * 2).round()),
                if (folder)
                  const Positioned(
                      top: 6,
                      right: 6,
                      child: Icon(Icons.folder, size: 18, color: CrtColors.amber)),
                if (progress != null && progress! > 0)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: LinearProgressIndicator(
                      value: progress!.clamp(0.0, 1.0),
                      minHeight: 4,
                      backgroundColor: Colors.black54,
                    ),
                  ),
              ]),
            ),
          ),
          const SizedBox(height: 6),
          Text(title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          if (subtitle != null && subtitle!.isNotEmpty)
            Text(subtitle!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11.5, color: CrtColors.textDim)),
        ],
      ),
    );
  }
}

/// Horizontal row with a title (Nuvio / Stremio style).
class SectionRow extends StatelessWidget {
  final String title;
  final List<Widget> children;
  final double height;
  final Widget? trailing;

  const SectionRow({
    super.key,
    required this.title,
    required this.children,
    required this.height,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
          child: Row(children: [
            Expanded(
                child: Text(title,
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.w700))),
            if (trailing != null) trailing!,
          ]),
        ),
        SizedBox(
          height: height,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            itemCount: children.length,
            separatorBuilder: (_, __) => const SizedBox(width: 14),
            itemBuilder: (_, i) => children[i],
          ),
        ),
      ],
    );
  }
}

/// Convenience: PosterTile for a Kodi item.
PosterTile tileForItem(KodiItem item,
    {VoidCallback? onTap, VoidCallback? onLongPress, bool autofocus = false}) {
  return PosterTile(
    art: item.thumb,
    title: item.title,
    subtitle: item.folder ? null : (item.label2.isNotEmpty ? item.label2 : null),
    folder: item.folder && item.thumb == null,
    onTap: onTap,
    onLongPress: onLongPress,
    autofocus: autofocus,
  );
}

class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? message;
  final List<Widget> actions;

  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.message,
    this.actions = const [],
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 56, color: CrtColors.accent),
              const SizedBox(height: 14),
              Text(title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
              if (message != null) ...[
                const SizedBox(height: 8),
                Text(message!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: CrtColors.textDim)),
              ],
              if (actions.isNotEmpty) ...[
                const SizedBox(height: 18),
                Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: actions),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

void showNotice(BuildContext context, String message) {
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(message),
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 4),
    ));
}

String formatDuration(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:$m:$s' : '$m:$s';
}

String formatClock(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
