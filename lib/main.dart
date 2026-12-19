import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:media_kit/media_kit.dart';
import 'package:provider/provider.dart';

import 'addons/addon_host.dart';
import 'core/platform_info.dart';
import 'core/settings.dart';
import 'core/storage.dart';
import 'core/auto_update.dart';
import 'core/updater.dart';
import 'library/community.dart';
import 'library/history.dart';
import 'library/live_tv_service.dart';
import 'library/recommendations.dart';
import 'library/trakt.dart';
import 'shell.dart';
import 'sync/sync_service.dart';
import 'ui/dialogs.dart';
import 'ui/theme.dart';
import 'ui/update_dialog.dart';
import 'yourtv/yourtv_store.dart';

final navigatorKey = GlobalKey<NavigatorState>();
final messengerKey = GlobalKey<ScaffoldMessengerState>();

/// App-wide "go back" intent (ESC, browser back, remote back...).
class BackIntent extends Intent {
  const BackIntent();
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  await Storage.init();
  await PlatformInfo.init();

  final settings = AppSettings();
  final history = HistoryStore();
  final recs = RecommendationService();
  final yourtv = YourTvStore();
  final live = LiveTvService();
  final trakt = TraktService(settings);
  final community = CommunityService();
  await Future.wait([
    settings.load(),
    history.load(),
    recs.load(),
    yourtv.load(),
    live.load(),
    trakt.load(),
  ]);
  final host = AddonHost();
  final sync = SyncService(history, yourtv, settings);

  // Kodi add-ons can pop up dialogs and notifications: show them in the app.
  host.dialogHandler = (d) async {
    final ctx = navigatorKey.currentContext;
    if (ctx == null) return null;
    return showAddonDialog(ctx, d);
  };
  host.noticeHandler = (heading, message) {
    messengerKey.currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
          content: Text(heading.isEmpty ? message : '$heading\n$message')));
  };

  SystemChrome.setPreferredOrientations(DeviceOrientation.values);

  runApp(MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: settings),
      ChangeNotifierProvider.value(value: host),
      ChangeNotifierProvider.value(value: history),
      ChangeNotifierProvider.value(value: recs),
      ChangeNotifierProvider.value(value: yourtv),
      ChangeNotifierProvider.value(value: live),
      ChangeNotifierProvider.value(value: sync),
      ChangeNotifierProvider.value(value: trakt),
      ChangeNotifierProvider.value(value: community),
    ],
    child: const CrtodiApp(),
  ));

  // start the Python add-on engine after the first frame
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(host.start());
    if (settings.checkUpdates) {
      unawaited(Future<void>.delayed(const Duration(seconds: 2), () async {
        try {
          // On desktop, try auto-update in background
          if (PlatformInfo.isDesktop && settings.autoUpdate) {
            final installed = await AutoUpdater.downloadAndInstall();
            if (installed) {
              // Update was installed, app will restart
              return;
            }
          }
          // Fallback: show update dialog
          final update = await fetchLatestUpdate();
          if (update == null) return;
          final ctx = navigatorKey.currentContext;
          if (ctx != null && ctx.mounted) await showUpdateDialog(ctx, update);
        } catch (_) {}
      }));
    }
  });
}

class CrtodiApp extends StatelessWidget {
  const CrtodiApp({super.key});

  @override
  Widget build(BuildContext context) {
    final lang = context.select<AppSettings, String>((s) => s.language);
    return MaterialApp(
      title: 'CRTodi',
      debugShowCheckedModeBanner: false,
      navigatorKey: navigatorKey,
      scaffoldMessengerKey: messengerKey,
      theme: buildTheme(),
      locale: Locale(lang),
      supportedLocales: [for (final k in AppSettings.languages.keys) Locale(k)],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      // D-pad "select" must activate focused widgets on Android TV, and ESC
      // (plus browser/remote back keys) always goes back one screen/dialog.
      shortcuts: {
        ...WidgetsApp.defaultShortcuts,
        const SingleActivator(LogicalKeyboardKey.select): const ActivateIntent(),
        const SingleActivator(LogicalKeyboardKey.escape): const BackIntent(),
        const SingleActivator(LogicalKeyboardKey.goBack): const BackIntent(),
        const SingleActivator(LogicalKeyboardKey.browserBack): const BackIntent(),
      },
      actions: {
        BackIntent: CallbackAction<BackIntent>(onInvoke: (_) {
          final nav = navigatorKey.currentState;
          if (nav != null && nav.canPop()) nav.maybePop();
          return null;
        }),
      },

      builder: (context, child) => PlatformInfo.isDesktop
          ? ExcludeSemantics(child: child ?? const SizedBox.shrink())
          : (child ?? const SizedBox.shrink()),
      home: const Shell(),
    );
  }
}
