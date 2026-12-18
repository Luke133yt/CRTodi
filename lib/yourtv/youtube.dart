import 'dart:convert';

import 'package:http/http.dart' as http;

/// Extracts the video id of a YouTube / youtu.be URL, or null if it is not a
/// YouTube link.
String? youtubeVideoId(String url) {
  final u = Uri.tryParse(url.trim());
  if (u == null) return null;
  final host = u.host.toLowerCase();
  if (host == 'youtu.be' || host.endsWith('.youtu.be')) {
    return u.pathSegments.isNotEmpty && u.pathSegments.first.isNotEmpty
        ? u.pathSegments.first
        : null;
  }
  if (host.contains('youtube.com') || host.contains('youtube-nocookie.com')) {
    if (u.path == '/watch') {
      final v = u.queryParameters['v'];
      return (v != null && v.isNotEmpty) ? v : null;
    }
    if (u.path.startsWith('/embed/') ||
        u.path.startsWith('/shorts/') ||
        u.path.startsWith('/live/') ||
        u.path.startsWith('/v/')) {
      return u.pathSegments.length > 1 && u.pathSegments[1].isNotEmpty
          ? u.pathSegments[1]
          : null;
    }
  }
  return null;
}

bool isYoutubeUrl(String url) => youtubeVideoId(url) != null;

class _Client {
  final String name;
  final String version;
  final Map<String, dynamic> extra;
  final String userAgent;
  const _Client(this.name, this.version, this.extra, this.userAgent);
}

// Client profiles that return directly playable URLs (no signature cipher).
// Android/iOS/VR clients receive progressive muxed streams and their media
// URLs are not protected by the web player's signature obfuscation.
const _clients = <_Client>[
  _Client('ANDROID_VR', '1.60.19', {
    'deviceMake': 'Oculus',
    'deviceModel': 'Quest 3',
    'androidSdkVersion': 32,
    'osName': 'Android',
    'osVersion': '12',
  }, 'com.google.android.apps.youtube.vr.oculus/1.60.19 (Linux; U; Android 12; GB) gzip'),
  _Client('IOS', '19.45.4', {
    'deviceMake': 'Apple',
    'deviceModel': 'iPhone16,2',
    'osName': 'iPhone',
    'osVersion': '18.1.0.22B83',
  }, 'com.google.ios.youtube/19.45.4 (iPhone16,2; U; CPU iOS 18_1_0 like Mac OS X;)'),
  _Client('ANDROID', '19.44.38', {
    'androidSdkVersion': 30,
    'osName': 'Android',
    'osVersion': '11',
  }, 'com.google.android.youtube/19.44.38 (Linux; U; Android 11) gzip'),
  _Client('TVHTML5_SIMPLY_EMBEDDED_PLAYER', '2.0', {
    'clientScreen': 'EMBED',
  }, 'Mozilla/5.0 (PlayStation; PlayStation 5/2.26) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/13.0 Safari/605.1.15'),
];

class YoutubeResolution {
  final String url;
  final int? durationSec;
  final bool hasAudio;
  const YoutubeResolution(this.url, {this.durationSec, this.hasAudio = true});
}

/// Resolves a YouTube watch URL to a direct, advert-free media URL.
///
/// YouTube's normal web player serves adverts before the video; the embedded
/// InnerTube player endpoints used here return only the requested video
/// stream. Throws when the video cannot be resolved (private, age-gated...).
Future<YoutubeResolution> resolveYoutubeVideo(String url,
    {http.Client? httpClient}) async {
  final id = youtubeVideoId(url);
  if (id == null) throw 'Not a YouTube link';
  final client = httpClient ?? http.Client();
  Object? lastError;
  for (final c in _clients) {
    try {
      final res = await client.post(
        Uri.parse(
            'https://www.youtube.com/youtubei/v1/player?key=AIzaSyA8eiZmM1FaDVjRy-df2KTyQ_vz_yYM39w&prettyPrint=false'),
        headers: {
          'Content-Type': 'application/json',
          'User-Agent': c.userAgent,
        },
        body: jsonEncode({
          'context': {
            'client': {
              'clientName': c.name,
              'clientVersion': c.version,
              'hl': 'en',
              ...c.extra,
            },
          },
          'videoId': id,
          'contentCheckOk': true,
          'racyCheckOk': true,
        }),
      ).timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) {
        lastError = 'HTTP ${res.statusCode}';
        continue;
      }
      final j = jsonDecode(utf8.decode(res.bodyBytes));
      if (j is! Map) {
        lastError = 'bad answer';
        continue;
      }
      final play = j['playabilityStatus'];
      if (play is Map && play['status'] != 'OK') {
        lastError = '${play['reason'] ?? play['status']}';
        // A definitive refusal (private / removed) will not improve with
        // another client, but age/login walls might, so try the next one.
        if (play['status'] == 'ERROR' &&
            RegExp(r'private|removed|unavailable', caseSensitive: false)
                .hasMatch('${play['reason']}')) {
          break;
        }
        continue;
      }
      final streaming = j['streamingData'];
      if (streaming is! Map) {
        lastError = 'no stream data';
        continue;
      }
      final len = int.tryParse('${j['videoDetails']?['lengthSeconds'] ?? ''}');
      Map? best;
      var bestScore = -1.0;
      var bestMuxed = false;
      double score(Map f, {required bool muxed}) {
        if (f['url'] == null) return -1;
        final mime = '${f['mimeType'] ?? ''}';
        if (!mime.contains('video/mp4')) return -1;
        final h = (f['height'] as num?)?.toDouble() ?? 0;
        // Prefer muxed (video+audio) progressive streams; avoid >720p
        // because YouTube serves them as separate high-bitrate tracks.
        final height = h.clamp(0, 720);
        final bitrate = (f['bitrate'] as num?)?.toDouble() ?? 0;
        var s = height * 1000 + bitrate / 1000;
        if (muxed) s += 100000000;
        return s;
      }

      for (final f in (streaming['formats'] as List? ?? const [])) {
        if (f is! Map) continue;
        final s = score(f, muxed: true);
        if (s > bestScore) {
          bestScore = s;
          best = f;
          bestMuxed = true;
        }
      }
      if (best == null) {
        for (final f in (streaming['adaptiveFormats'] as List? ?? const [])) {
          if (f is! Map) continue;
          final s = score(f, muxed: false);
          if (s > bestScore) {
            bestScore = s;
            best = f;
            bestMuxed = false;
          }
        }
      }
      if (best == null || best['url'] == null) {
        lastError = 'no usable format';
        continue;
      }
      return YoutubeResolution('${best['url']}',
          durationSec: len != null && len > 0 ? len : null, hasAudio: bestMuxed);
    } catch (e) {
      lastError = e;
    }
  }
  throw 'Could not play YouTube video ($id): ${lastError ?? 'unavailable'}';
}
