import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../addons/addon_host.dart';
import '../core/i18n.dart';
import '../ui/theme.dart';
import '../ui/widgets.dart';
import 'addons_manager_screen.dart';
import 'directory_screen.dart';

/// On-demand library: every installed video add-on as a big tile.
class AddonsScreen extends StatelessWidget {
  const AddonsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final host = context.watch<AddonHost>();
    final list = host.videoAddons;
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: Text(context.tr('Add-ons')),
        actions: [
          IconButton(
            tooltip: context.tr('Manage add-ons'),
            icon: const Icon(Icons.extension),
            onPressed: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const AddonsManagerScreen())),
          ),
        ],
      ),
      body: list.isEmpty
          ? EmptyState(
              icon: Icons.extension_off,
              title: context.tr('No video add-ons yet'),
              message: context.tr(
                  'Install Kodi video add-ons from a .zip file, a URL or a repository.'),
              actions: [
                FilledButton.icon(
                    autofocus: true,
                    onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => const AddonsManagerScreen())),
                    icon: const Icon(Icons.add),
                    label: Text(context.tr('Install add-ons'))),
              ],
            )
          : GridView.builder(
              padding: const EdgeInsets.all(16),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 200,
                  mainAxisExtent: 210,
                  crossAxisSpacing: 14,
                  mainAxisSpacing: 14),
              itemCount: list.length,
              itemBuilder: (_, i) {
                final a = list[i];
                return FocusCard(
                  autofocus: i == 0,
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => DirectoryScreen(
                          addonId: a.id, url: a.rootUrl, title: a.name))),
                  builder: (_, __) => Stack(fit: StackFit.expand, children: [
                    ArtImage(a.fanart.isNotEmpty ? a.fanart : a.icon,
                        icon: Icons.extension),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.center,
                          colors: [Color(0xE6000000), Color(0x00000000)],
                        ),
                      ),
                    ),
                    Positioned(
                      left: 10,
                      right: 10,
                      bottom: 10,
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(a.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w800, fontSize: 15)),
                            Text('v${a.version}',
                                style: const TextStyle(
                                    color: CrtColors.textDim, fontSize: 11)),
                          ]),
                    ),
                  ]),
                );
              },
            ),
    );
  }
}
