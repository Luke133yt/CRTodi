import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';

import '../addons/addon_host.dart';
import '../core/i18n.dart';
import '../core/links.dart';
import '../core/platform_info.dart';
import '../core/settings.dart';
import '../core/updater.dart';
import '../library/history.dart';
import '../library/live_tv_service.dart';
import '../library/trakt.dart';
import '../ui/dialogs.dart';
import '../ui/theme.dart';
import '../ui/update_dialog.dart';
import '../ui/widgets.dart';
import 'addons_manager_screen.dart';
import 'sync_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  Widget _h(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 22, 16, 4),
        child: Text(t.toUpperCase(),
            style: const TextStyle(
                color: CrtColors.accent,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.2,
                fontSize: 12)),
      );

  Future<void> _checkUpdatesNow(BuildContext context) async {
    try {
      final u = await fetchLatestUpdate();
      if (!context.mounted) return;
      if (u == null) {
        showNotice(context, context.tr('You are running the latest version.'));
        return;
      }
      final s = context.watch<AppSettings>();
      await showUpdateDialog(
        context,
        u,
        autoStart: PlatformInfo.isDesktop && s.autoUpdate,
      );
    } catch (e) {
      if (context.mounted) {
        showNotice(
            context, context.tr('Could not check for updates: {e}', {'e': '$e'}));
      }
    }
  }

  Future<void> _editTmdb(BuildContext context, AppSettings s) async {
    final v = await promptText(context,
        title: context.tr('TMDB API key'),
        initial: s.tmdbApiKey,
        hint: context.tr('v3 API key or v4 read access token'));
    if (v != null) s.update(() => s.tmdbApiKey = v.trim());
  }

  Future<void> _editTraktCredentials(BuildContext context, AppSettings s, bool id) async {
    final v = await promptText(context,
        title: context.tr(id ? 'Trakt Client ID' : 'Trakt Client Secret'),
        initial: id ? s.traktClientId : s.traktClientSecret);
    if (v != null) {
      s.update(() {
        if (id) {
          s.traktClientId = v.trim();
        } else {
          s.traktClientSecret = v.trim();
        }
      });
    }
  }

  Future<void> _connectTrakt(BuildContext context) async {
    final trakt = context.read<TraktService>();
    if (!trakt.hasCredentials) {
      showNotice(context,
          context.tr('Enter your Trakt Client ID and Client Secret first.'));
      return;
    }
    TraktDeviceCode code;
    try {
      code = await trakt.startDeviceLogin();
    } catch (e) {
      if (context.mounted) showNotice(context, '$e');
      return;
    }
    if (!context.mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _TraktDeviceDialog(trakt: trakt, code: code),
    );
    if (ok == true && context.mounted) {
      showNotice(context,
          context.tr('Connected to Trakt as {u}', {'u': trakt.accountName}));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppSettings>();
    final host = context.watch<AddonHost>();
    final trakt = context.watch<TraktService>();
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
          backgroundColor: Colors.transparent, title: Text(context.tr('Settings'))),
      body: ListView(padding: const EdgeInsets.only(bottom: 40), children: [
        _h(context.tr('Video add-ons')),
        ListTile(
          autofocus: true,
          leading: const Icon(Icons.extension),
          title: Text(context.tr('Manage video add-ons')),
          subtitle: Text(context.tr('{n} installed', {'n': '${host.videoAddons.length}'})),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => const AddonsManagerScreen())),
        ),
        ListTile(
          leading: const Icon(Icons.sensors),
          title: Text(context.tr('Scan add-ons for live channels')),
          onTap: () => context.read<LiveTvService>().scan(host, force: true),
        ),
        _h(context.tr('Language')),
        ListTile(
          leading: const Icon(Icons.language),
          title: Text(context.tr('App language')),
          subtitle: Text(AppSettings.languages[s.language] ?? s.language),
          onTap: () async {
            final keys = AppSettings.languages.keys.toList();
            final i = await pickOne(context, context.tr('App language'),
                [for (final k in keys) AppSettings.languages[k]!]);
            if (i != null) s.update(() => s.language = keys[i]);
          },
        ),
        _h(context.tr('Playback')),
        SwitchListTile(
          secondary: const Icon(Icons.history),
          title: Text(context.tr('Ask to resume')),
          value: s.resumePrompt,
          onChanged: (v) => s.update(() => s.resumePrompt = v),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.skip_next),
          title: Text(context.tr('Autoplay next episode')),
          value: s.autoplayNext,
          onChanged: (v) => s.update(() => s.autoplayNext = v),
        ),
        _h(context.tr('Metadata and recommendations')),
        ListTile(
          leading: const Icon(Icons.movie_filter_outlined),
          title: Text(context.tr('TMDB API key')),
          subtitle: Text(s.tmdbApiKey.trim().isEmpty
              ? context.tr('Not set - synopses and trending need a free TMDB key')
              : '••••${s.tmdbApiKey.trim().substring(s.tmdbApiKey.trim().length > 4 ? s.tmdbApiKey.trim().length - 4 : 0)}'),
          trailing: IconButton(
            tooltip: context.tr('Get a TMDB API key'),
            icon: const Icon(Icons.open_in_new),
            onPressed: () => openExternalUrl(kTmdbApiUrl),
          ),
          onTap: () => _editTmdb(context, s),
        ),
        const Divider(height: 24),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(
                  trakt.connected
                      ? Icons.check_circle
                      : Icons.account_circle_outlined,
                  color: trakt.connected ? CrtColors.accent : CrtColors.textDim),
              const SizedBox(width: 8),
              Text(
                  trakt.connected
                      ? context.tr('Trakt: connected as {u}',
                          {'u': trakt.accountName})
                      : context.tr('Trakt'),
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w700)),
            ]),
            const SizedBox(height: 8),
            Text(
              context.tr(
                  'Connect your Trakt account to sync your watched progress and get better, personalised recommendations on the Home screen. Trakt is only used for on-demand content: YourTV and LiveTV are never sent to Trakt.'),
              style: const TextStyle(color: CrtColors.textDim, fontSize: 12.5),
            ),
          ]),
        ),
        ListTile(
          leading: const Icon(Icons.vpn_key_outlined),
          title: Text(context.tr('Trakt Client ID')),
          subtitle: Text(s.traktClientId.trim().isEmpty
              ? context.tr('Not set')
              : s.traktClientId.trim()),
          onTap: () => _editTraktCredentials(context, s, true),
        ),
        ListTile(
          leading: const Icon(Icons.vpn_key_outlined),
          title: Text(context.tr('Trakt Client Secret')),
          subtitle: Text(s.traktClientSecret.trim().isEmpty
              ? context.tr('Not set')
              : '••••••••'),
          onTap: () => _editTraktCredentials(context, s, false),
        ),
        ListTile(
          leading: const Icon(Icons.open_in_new),
          title: Text(context.tr('Create a Trakt API application')),
          subtitle: Text(context.tr(
              'Open trakt.tv/oauth/applications, create an app and paste its Client ID and Secret here.')),
          onTap: () async {
            final ok = await openExternalUrl(kTraktAppsUrl);
            if (!ok && context.mounted) showNotice(context, kTraktAppsUrl);
          },
        ),
        if (trakt.connected) ...[
          SwitchListTile(
            secondary: const Icon(Icons.sync),
            title: Text(context.tr('Sync finished shows and movies to Trakt')),
            value: s.traktSyncProgress,
            onChanged: (v) => s.update(() => s.traktSyncProgress = v),
          ),
          ListTile(
            leading: const Icon(Icons.refresh),
            title: Text(context.tr('Refresh Trakt recommendations')),
            subtitle: trakt.loadingRecs
                ? Text(context.tr('Loading...'))
                : (trakt.recsError != null
                    ? Text(trakt.recsError!,
                        style: const TextStyle(color: CrtColors.danger))
                    : null),
            onTap: trakt.loadingRecs
                ? null
                : () => trakt.refreshRecommendations(force: true),
          ),
          ListTile(
            leading: const Icon(Icons.logout),
            title: Text(context.tr('Disconnect from Trakt')),
            onTap: () async {
              if (await confirm(context, context.tr('Disconnect from Trakt?'))) {
                await trakt.disconnect();
              }
            },
          ),
        ] else
          ListTile(
            leading: const Icon(Icons.login),
            title: Text(context.tr('Connect with Trakt')),
            subtitle: Text(context.tr('Sign in with a code on trakt.tv')),
            trailing: const Icon(Icons.chevron_right),
            onTap: trakt.hasCredentials ? () => _connectTrakt(context) : null,
          ),
        _h(context.tr('CRT filter')),
        SwitchListTile(
          secondary: const Icon(Icons.tv),
          title: Text(context.tr('CRT filter in on-demand player')),
          value: s.crtOnDemand,
          onChanged: (v) => s.update(() => s.crtOnDemand = v),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.tv),
          title: Text(context.tr('CRT filter in YourTV')),
          value: s.crtYourTv,
          onChanged: (v) => s.update(() => s.crtYourTv = v),
        ),
        ListTile(
          title: Text(context.tr('CRT intensity')),
          subtitle: Slider(
            value: s.crtIntensity,
            onChanged: (v) => s.update(() => s.crtIntensity = v),
          ),
        ),
        _h(context.tr('VHS filter')),
        SwitchListTile(
          secondary: const Icon(Icons.videocam),
          title: Text(context.tr('VHS filter in on-demand player')),
          value: s.vhsOnDemand,
          onChanged: (v) => s.update(() => s.vhsOnDemand = v),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.videocam),
          title: Text(context.tr('VHS filter in YourTV')),
          value: s.vhsYourTv,
          onChanged: (v) => s.update(() => s.vhsYourTv = v),
        ),
        ListTile(
          title: Text(context.tr('VHS intensity')),
          subtitle: Slider(
            value: s.vhsIntensity,
            onChanged: (v) => s.update(() => s.vhsIntensity = v),
          ),
        ),
        _h('YourTV'),
        SwitchListTile(
          secondary: const Icon(Icons.casino),
          title: Text(context.tr('Start new channels on a random show')),
          value: s.randomStartOnLaunch,
          onChanged: (v) => s.update(() => s.randomStartOnLaunch = v),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.lock_outline),
          title: Text(context.tr('Hide mature channels (TV-MA)')),
          subtitle: Text(context.tr(
              'Hide channels marked as mature in YourTV and GuideTV')),
          value: s.hideMature,
          onChanged: (v) => s.update(() => s.hideMature = v),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.tune),
          title: Text(context.tr('Static transition when changing channel')),
          subtitle: Text(context.tr(
              'White noise and static burst while zapping channels')),
          value: s.staticTransition,
          onChanged: (v) => s.update(() => s.staticTransition = v),
        ),
        ListTile(
          leading: const Icon(Icons.campaign),
          title: Text(context.tr('Default ad break length')),
          subtitle: Text('${s.defaultAdBreakSec ~/ 60} min ${s.defaultAdBreakSec % 60} s'),
          onTap: () async {
            final v = await promptText(context,
                title: context.tr('Seconds'), initial: '${s.defaultAdBreakSec}', numeric: true);
            final n = int.tryParse(v ?? '');
            if (n != null) s.update(() => s.defaultAdBreakSec = n.clamp(0, 1800));
          },
        ),
        _h(context.tr('Updates')),
        SwitchListTile(
          secondary: const Icon(Icons.system_update),
          title: Text(context.tr('Check for updates on startup')),
          value: s.checkUpdates,
          onChanged: (v) => s.update(() => s.checkUpdates = v),
        ),
        if (PlatformInfo.isDesktop)
          SwitchListTile(
            secondary: const Icon(Icons.cloud_done),
            title: Text(context.tr('Auto-download and install updates')),
            subtitle: Text(context.tr('Downloads and installs updates in the background on startup')),
            value: s.autoUpdate,
            onChanged: (v) => s.update(() => s.autoUpdate = v),
          ),
        ListTile(
          leading: const Icon(Icons.cloud_download_outlined),
          title: Text(context.tr('Check for updates now')),
          onTap: () => _checkUpdatesNow(context),
        ),
        _h(context.tr('Sync')),
        ListTile(
          leading: const Icon(Icons.phone_android),
          title: Text(context.tr('Device name')),
          subtitle: Text(s.deviceName),
          onTap: () async {
            final v = await promptText(context,
                title: context.tr('Device name'), initial: s.deviceName);
            if (v != null && v.trim().isNotEmpty) s.update(() => s.deviceName = v.trim());
          },
        ),
        ListTile(
          leading: const Icon(Icons.sync),
          title: Text(context.tr('Sync history between devices')),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context)
              .push(MaterialPageRoute(builder: (_) => const SyncScreen())),
        ),
        _h(context.tr('Data')),
        ListTile(
          leading: const Icon(Icons.delete_sweep),
          title: Text(context.tr('Clear watch history')),
          onTap: () async {
            final h = context.read<HistoryStore>();
            if (await confirm(context, context.tr('Clear watch history?'))) h.clear();
          },
        ),
        ListTile(
          leading: const Icon(Icons.bug_report),
          title: Text(context.tr('Add-on engine log')),
          onTap: () async {
            final lines = await host.hostLog().catchError((_) => <String>['(no log)']);
            if (!context.mounted) return;
            showDialog<void>(
              context: context,
              builder: (_) => AlertDialog(
                title: Text(context.tr('Add-on engine log')),
                content: SizedBox(
                    width: 600,
                    child: SingleChildScrollView(
                        child: SelectableText(lines.join('\n'),
                            style: const TextStyle(fontSize: 11, fontFamily: 'monospace')))),
              ),
            );
          },
        ),
        ListTile(
          leading: const Icon(Icons.info_outline),
          title: const Text('CRTodi'),
          subtitle: Text(
              '${context.tr('A reworked Kodi')} · ${PlatformInfo.isTv ? 'TV' : PlatformInfo.isPhone ? 'Phone' : 'Desktop'}'),
        ),
        const SizedBox(height: 18),
        // Credits.
        Center(
          child: Column(children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Image.asset('assets/branding/logo.png',
                  width: 54,
                  height: 54,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink()),
            ),
            const SizedBox(height: 8),
            ExternalLink(
              url: kGithubUrl,
              label: context.tr('made with love by Luke133'),
              icon: Icons.favorite,
              style: const TextStyle(fontSize: 13, color: CrtColors.textDim),
            ),
            const SizedBox(height: 4),
            FutureBuilder<PackageInfo>(
              future: PackageInfo.fromPlatform(),
              builder: (_, snap) {
                if (!snap.hasData) return const SizedBox.shrink();
                final i = snap.data!;
                return Text('v${i.version} (${i.buildNumber})',
                    style: const TextStyle(color: CrtColors.textDim, fontSize: 11));
              },
            ),
            const SizedBox(height: 20),
          ]),
        ),
      ]),
    );
  }
}

/// Trakt device-login flow: shows the code, opens trakt.tv/activate and polls
/// until the user approves the device.
class _TraktDeviceDialog extends StatefulWidget {
  final TraktService trakt;
  final TraktDeviceCode code;
  const _TraktDeviceDialog({required this.trakt, required this.code});

  @override
  State<_TraktDeviceDialog> createState() => _TraktDeviceDialogState();
}

class _TraktDeviceDialogState extends State<_TraktDeviceDialog> {
  Timer? _poll;
  Timer? _tick;
  int _left = 0;
  bool _busy = false;
  bool _done = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _left = widget.code.expiresIn;
    final every = widget.code.interval < 2 ? 2 : widget.code.interval;
    _poll = Timer.periodic(Duration(seconds: every), (_) => _check());
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _left--);
      if (_left <= 0 && !_done) {
        _stop();
        setState(() => _error = context.tr('The code expired. Start again.'));
      }
    });
  }

  void _stop() {
    _poll?.cancel();
    _tick?.cancel();
  }

  Future<void> _check() async {
    if (_busy || _done || _error != null) return;
    _busy = true;
    try {
      final a = await widget.trakt.pollDeviceLogin(widget.code);
      if (a != null && mounted) {
        _done = true;
        _stop();
        Navigator.pop(context, true);
      }
    } on TraktException catch (e) {
      final fatal = e.message.contains('expired') ||
          e.message.contains('denied') ||
          e.message.contains('already used');
      if (fatal) {
        _stop();
        if (mounted) setState(() => _error = e.message);
      }
    } catch (_) {
      // Network hiccup: try again on the next tick.
    } finally {
      _busy = false;
    }
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  String get _countdown {
    final m = (_left < 0 ? 0 : _left) ~/ 60;
    final s = (_left < 0 ? 0 : _left) % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.code;
    return AlertDialog(
      title: Text(context.tr('Connect with Trakt')),
      content: SizedBox(
        width: 420,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(context.tr('Go to this page and enter the code below:')),
          const SizedBox(height: 8),
          SelectableText(c.verificationUrl,
              style: const TextStyle(color: CrtColors.accent)),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            decoration: BoxDecoration(
              color: CrtColors.surfaceHigh,
              borderRadius: BorderRadius.circular(10),
            ),
            child: SelectableText(
              c.userCode,
              style: const TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 4),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(spacing: 8, alignment: WrapAlignment.center, children: [
            OutlinedButton.icon(
              onPressed: () => Clipboard.setData(ClipboardData(text: c.userCode)),
              icon: const Icon(Icons.copy, size: 18),
              label: Text(context.tr('Copy code')),
            ),
            FilledButton.icon(
              onPressed: () => openExternalUrl(c.verificationUrl),
              icon: const Icon(Icons.open_in_new, size: 18),
              label: Text(context.tr('Open trakt.tv/activate')),
            ),
          ]),
          const SizedBox(height: 14),
          if (_error != null)
            Text(_error!, style: const TextStyle(color: CrtColors.danger))
          else
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: 10),
              Text(context.tr('Waiting for approval... ({t})', {'t': _countdown}),
                  style: const TextStyle(color: CrtColors.textDim)),
            ]),
        ]),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(context.tr('Cancel')),
        ),
      ],
    );
  }
}
