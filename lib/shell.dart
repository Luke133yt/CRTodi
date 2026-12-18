import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'addons/addon_host.dart';
import 'core/i18n.dart';
import 'core/platform_info.dart';
import 'library/live_tv_service.dart';
import 'screens/addons_screen.dart';
import 'screens/guide_screen.dart';
import 'screens/home_screen.dart';
import 'screens/livetv_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/yourtv_screen.dart';
import 'ui/theme.dart';

class _Tab {
  final String id;
  final IconData icon;
  final String label;
  const _Tab(this.id, this.icon, this.label);
}

/// Navigation rail on TV / wide screens, bottom bar on phones.
/// The LiveTV tab only exists when an add-on offers live channels.
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  String _current = 'home';
  bool _scanQueued = false;

  List<_Tab> _tabs(BuildContext c, bool live) => [
        _Tab('home', Icons.home_rounded, c.tr('Home')),
        _Tab('addons', Icons.extension_rounded, c.tr('Add-ons')),
        if (live) const _Tab('livetv', Icons.sensors, 'LiveTV'),
        const _Tab('yourtv', Icons.tv_rounded, 'YourTV'),
        _Tab('guide', Icons.view_timeline_rounded, 'GuideTV'),
        _Tab('settings', Icons.settings_rounded, c.tr('Settings')),
      ];

  Widget _page(String id) {
    switch (id) {
      case 'addons':
        return const AddonsScreen();
      case 'livetv':
        return const LiveTvScreen();
      case 'yourtv':
        return const YourTvScreen();
      case 'guide':
        return const GuideScreen();
      case 'settings':
        return const SettingsScreen();
      default:
        return HomeScreen(goTo: (t) => setState(() => _current = t));
    }
  }

  @override
  Widget build(BuildContext context) {
    final host = context.watch<AddonHost>();
    final live = context.watch<LiveTvService>();

    if (host.ready && !_scanQueued) {
      _scanQueued = true;
      // scan add-ons for live sections a bit later, not while the home loads
      Timer(const Duration(seconds: 5), () {
        if (mounted) context.read<LiveTvService>().scan(host);
      });
    }

    final tabs = _tabs(context, live.sections.isNotEmpty);
    var index = tabs.indexWhere((t) => t.id == _current);
    if (index < 0) {
      index = 0;
      _current = 'home';
    }
    final wide = PlatformInfo.tvLayout || MediaQuery.sizeOf(context).width >= 720;

    final body = IndexedStack(
      index: index,
      children: [for (final t in tabs) _page(t.id)],
    );

    return Scaffold(
      backgroundColor: CrtColors.bg,
      body: SafeArea(
        child: wide
            ? Row(children: [
                NavigationRail(
                  backgroundColor: CrtColors.bg,
                  extended: PlatformInfo.tvLayout,
                  selectedIndex: index,
                  labelType: PlatformInfo.tvLayout
                      ? NavigationRailLabelType.none
                      : NavigationRailLabelType.all,
                  onDestinationSelected: (i) => setState(() => _current = tabs[i].id),
                  leading: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    child: Text('CRTodi',
                        style: TextStyle(
                            color: CrtColors.accent,
                            fontWeight: FontWeight.w900,
                            fontSize: PlatformInfo.tvLayout ? 22 : 13)),
                  ),
                  destinations: [
                    for (final t in tabs)
                      NavigationRailDestination(
                          icon: Icon(t.icon), label: Text(t.label)),
                  ],
                ),
                Expanded(child: body),
              ])
            : body,
      ),
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              backgroundColor: CrtColors.surface,
              selectedIndex: index,
              labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
              onDestinationSelected: (i) => setState(() => _current = tabs[i].id),
              destinations: [
                for (final t in tabs)
                  NavigationDestination(icon: Icon(t.icon), label: t.label),
              ],
            ),
    );
  }
}
