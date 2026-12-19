import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import 'platform_info.dart';
import 'storage.dart';

class AppSettings extends ChangeNotifier {
  String language = 'en';
  String deviceId = '';
  String deviceName = '';
  bool crtOnDemand = false;
  bool crtYourTv = true;
  double crtIntensity = 0.6;
  bool vhsOnDemand = false;
  bool vhsYourTv = false;
  double vhsIntensity = 0.6;
  bool randomStartOnLaunch = true;
  int defaultAdBreakSec = 120;
  bool resumePrompt = true;
  bool autoplayNext = true;
  bool syncYourTv = false;

  /// Hide channels marked as mature (TV-MA) in YourTV and GuideTV.
  bool hideMature = false;

  /// TMDB API key (v3 key or v4 read token) for synopses and trending.
  String tmdbApiKey = '';

  /// Trakt API application credentials (used for the device login).
  String traktClientId = '';
  String traktClientSecret = '';
  bool traktSyncProgress = true;

  /// TV static + noise burst when changing YourTV channel.
  bool staticTransition = true;

  /// Check GitHub for a newer release on startup.
  bool checkUpdates = true;

  /// Automatically download and install updates in background (desktop only).
  bool autoUpdate = false;

  /// Changes at every app start: YourTV uses it to pick a new random show.
  final String launchId = DateTime.now().microsecondsSinceEpoch.toString();

  static const languages = <String, String>{
    'en': 'English',
    'it': 'Italiano',
    'fr': 'Français',
    'de': 'Deutsch',
    'es': 'Español',
    'pt': 'Português',
    'nl': 'Nederlands',
    'ru': 'Русский',
    'ja': '日本語',
    'zh': '中文',
  };

  Future<void> load() async {
    final j = await Storage.readJson('settings.json');
    if (j is Map) {
      language = (j['language'] as String?) ?? 'en';
      if (!languages.containsKey(language)) language = 'en';
      deviceId = (j['deviceId'] as String?) ?? '';
      deviceName = (j['deviceName'] as String?) ?? '';
      crtOnDemand = (j['crtOnDemand'] as bool?) ?? false;
      crtYourTv = (j['crtYourTv'] as bool?) ?? true;
      crtIntensity = ((j['crtIntensity'] as num?) ?? 0.6).toDouble();
      vhsOnDemand = (j['vhsOnDemand'] as bool?) ?? false;
      vhsYourTv = (j['vhsYourTv'] as bool?) ?? false;
      vhsIntensity = ((j['vhsIntensity'] as num?) ?? 0.6).toDouble();
      randomStartOnLaunch = (j['randomStartOnLaunch'] as bool?) ?? true;
      defaultAdBreakSec = (j['defaultAdBreakSec'] as num?)?.toInt() ?? 120;
      resumePrompt = (j['resumePrompt'] as bool?) ?? true;
      autoplayNext = (j['autoplayNext'] as bool?) ?? true;
      syncYourTv = (j['syncYourTv'] as bool?) ?? false;
      hideMature = (j['hideMature'] as bool?) ?? false;
      tmdbApiKey = (j['tmdbApiKey'] as String?) ?? '';
      traktClientId = (j['traktClientId'] as String?) ?? '';
      traktClientSecret = (j['traktClientSecret'] as String?) ?? '';
      traktSyncProgress = (j['traktSyncProgress'] as bool?) ?? true;
      staticTransition = (j['staticTransition'] as bool?) ?? true;
      checkUpdates = (j['checkUpdates'] as bool?) ?? true;
      autoUpdate = (j['autoUpdate'] as bool?) ?? false;
    }
    var dirty = false;
    if (deviceId.isEmpty) {
      deviceId = const Uuid().v4();
      dirty = true;
    }
    if (deviceName.isEmpty) {
      deviceName = PlatformInfo.defaultDeviceName();
      dirty = true;
    }
    if (dirty) await _save();
  }

  Future<void> _save() => Storage.writeJson('settings.json', {
        'language': language,
        'deviceId': deviceId,
        'deviceName': deviceName,
        'crtOnDemand': crtOnDemand,
        'crtYourTv': crtYourTv,
        'crtIntensity': crtIntensity,
        'vhsOnDemand': vhsOnDemand,
        'vhsYourTv': vhsYourTv,
        'vhsIntensity': vhsIntensity,
        'randomStartOnLaunch': randomStartOnLaunch,
        'defaultAdBreakSec': defaultAdBreakSec,
        'resumePrompt': resumePrompt,
        'autoplayNext': autoplayNext,
        'syncYourTv': syncYourTv,
        'hideMature': hideMature,
        'tmdbApiKey': tmdbApiKey,
        'traktClientId': traktClientId,
        'traktClientSecret': traktClientSecret,
        'traktSyncProgress': traktSyncProgress,
        'staticTransition': staticTransition,
        'checkUpdates': checkUpdates,
        'autoUpdate': autoUpdate,
      });

  /// Applies [change] then persists and notifies listeners.
  void update(void Function() change) {
    change();
    notifyListeners();
    _save();
  }
}
