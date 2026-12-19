import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

/// A newer GitHub release than the installed app.
class UpdateInfo {
  final String version;
  final String tag;
  final String name;
  final String notes;
  final String url;
  const UpdateInfo({
    required this.version,
    required this.tag,
    required this.name,
    required this.notes,
    required this.url,
  });
}

const _owner = 'Luke133yt';
const _repo = 'CRTodi';

/// Compares dotted numeric versions ("1.2.3" > "1.1.9"). Returns >0 if [a] is
/// newer than [b], <0 if older, 0 if equal. A leading "v" and build metadata
/// ("+3") are ignored; pre-release tags sort before their final release.
int compareVersions(String a, String b) {
  List<String> core(String v) {
    var s = v.trim();
    if (s.startsWith('v') || s.startsWith('V')) s = s.substring(1);
    s = s.split('+').first;
    s = s.split('-').first;
    return s.split('.').map((p) => p.replaceAll(RegExp(r'[^0-9]'), '')).toList();
  }

  final pa = core(a);
  final pb = core(b);
  final n = pa.length > pb.length ? pa.length : pb.length;
  for (var i = 0; i < n; i++) {
    final x = i < pa.length ? int.tryParse(pa[i]) ?? 0 : 0;
    final y = i < pb.length ? int.tryParse(pb[i]) ?? 0 : 0;
    if (x != y) return x.compareTo(y);
  }
  bool pre(String v) => v.trim().contains('-') && !v.trim().startsWith('-');
  final apre = pre(a);
  final bpre = pre(b);
  if (apre != bpre) return apre ? -1 : 1;
  return 0;
}

/// Queries the latest published GitHub release. Returns null when up to date
/// or when no release exists yet. Network errors propagate.
Future<UpdateInfo?> fetchLatestUpdate({http.Client? client}) async {
  final info = await PackageInfo.fromPlatform();
  final c = client ?? http.Client();
  try {
    final r = await c
        .get(
          Uri.https('api.github.com', '/repos/$_owner/$_repo/releases/latest'),
          headers: {
            'Accept': 'application/vnd.github+json',
            'User-Agent': 'CRTodi/${info.version}',
          },
        )
        .timeout(const Duration(seconds: 12));
    if (r.statusCode == 404) return null;
    if (r.statusCode != 200) {
      throw 'GitHub answered HTTP ${r.statusCode}';
    }
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    if (j is! Map) return null;
    if (j['draft'] == true) return null;
    if (j['prerelease'] == true) return null;
    final tag = '${j['tag_name'] ?? ''}'.trim();
    final version = tag.replaceFirst(RegExp(r'^[vV]'), '');
    if (version.isEmpty) return null;
    // Use PackageInfo version for comparison (strips build metadata)
    final currentVersion = info.version.split('+').first;
    if (compareVersions(version, currentVersion) <= 0) return null;
    return UpdateInfo(
      version: version,
      tag: tag,
      name: '${j['name'] ?? tag}',
      notes: '${j['body'] ?? ''}',
      url: '${j['html_url'] ?? 'https://github.com/$_owner/$_repo/releases'}',
    );
  } finally {
    if (client == null) c.close();
  }
}
