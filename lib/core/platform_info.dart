import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';

/// One APK for phones and Android TV: the device type is detected at start-up.
class PlatformInfo {
  static bool isTv = false;
  static String deviceModel = '';

  static bool get isAndroid => Platform.isAndroid;
  static bool get isDesktop =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  static bool get isPhone => isAndroid && !isTv;

  /// Use the "10-foot" layout (big focusable cards, no touch affordances).
  static bool get tvLayout => isTv;

  static Future<void> init() async {
    if (Platform.isAndroid) {
      try {
        final info = await DeviceInfoPlugin().androidInfo;
        deviceModel = info.model;
        final f = info.systemFeatures;
        isTv = f.contains('android.software.leanback') ||
            f.contains('android.hardware.type.television');
      } catch (_) {}
    }
  }

  static String defaultDeviceName() {
    if (Platform.isAndroid) {
      final m = deviceModel.isEmpty ? 'Android' : deviceModel;
      return isTv ? '$m (TV)' : m;
    }
    try {
      return Platform.localHostname;
    } catch (_) {
      return 'CRTodi';
    }
  }
}
