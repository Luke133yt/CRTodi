import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../addons/addon_host.dart';
import '../core/i18n.dart';
import '../library/live_tv_service.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'directory_screen.dart';

/// LiveTV: the live channel sections that the installed add-ons provide.
/// (Different from YourTV, which is your own station.)
class LiveTvScreen extends StatelessWidget {
  const LiveTvScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final live = context.watch<LiveTvService>();
    final host = context.read<AddonHost>();
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: const Text('LiveTV'),
        actions: [
          live.scanning
              ? const Padding(
                  padding: EdgeInsets.all(14),
                  child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2)))
              : IconButton(
                  tooltip: context.tr('Scan add-ons again'),
                  icon: const Icon(Icons.refresh),
                  onPressed: () => live.scan(host, force: true)),
        ],
      ),
      body: live.sections.isEmpty
          ? EmptyState(
              icon: Icons.sensors,
              title: context.tr('No live channels found'),
              message: context.tr(
                  'None of your add-ons seems to offer a live TV section.'),
            )
          : GridView.builder(
              padding: const EdgeInsets.all(16),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 300, mainAxisExtent: 130, crossAxisSpacing: 14, mainAxisSpacing: 14),
              itemCount: live.sections.length,
              itemBuilder: (_, i) {
                final s = live.sections[i];
                return FocusCard(
                  autofocus: i == 0,
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => DirectoryScreen(
                          addonId: s.addonId, url: s.url, title: s.label))),
                  builder: (_, __) => Container(
                    color: CrtColors.surface,
                    padding: const EdgeInsets.all(14),
                    child: Row(children: [
                      SizedBox(
                          width: 64,
                          height: 64,
                          child: ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: ArtImage(s.art, icon: Icons.live_tv))),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(s.label,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w800, fontSize: 16)),
                              Text(s.addonName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: CrtColors.textDim)),
                            ]),
                      ),
                    ]),
                  ),
                );
              },
            ),
    );
  }
}
