import 'package:flutter/services.dart';

import '../core/platform_info.dart';

/// Fullscreen "cinema" mode shared by both players.
Future<void> enterPlayerMode() async {
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  if (PlatformInfo.isPhone) {
    await SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
  }
}

Future<void> exitPlayerMode() async {
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  await SystemChrome.setPreferredOrientations(const []);
}
