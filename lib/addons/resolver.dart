import 'addon_host.dart';
import 'models.dart';

/// Kodi style "url|Header=value&Other=value" -> stream with headers.
ResolvedStream parseDirectUrl(String raw) {
  final i = raw.indexOf('|');
  if (i < 0 || raw.startsWith('plugin://')) return ResolvedStream(url: raw);
  final headers = <String, String>{};
  for (final part in raw.substring(i + 1).split('&')) {
    final eq = part.indexOf('=');
    if (eq > 0) {
      headers[Uri.decodeComponent(part.substring(0, eq))] =
          Uri.decodeComponent(part.substring(eq + 1));
    }
  }
  return ResolvedStream(url: raw.substring(0, i), headers: headers);
}

/// Turns a plugin:// URL (or a direct URL / file path) into something playable.
/// Returns a `resolved` result, or the add-on's directory / error result.
Future<AddonResult> resolvePlayable(AddonHost host, String url,
    {CancelToken? cancel}) async {
  var u = url;
  for (var i = 0; i < 4; i++) {
    if (!u.startsWith('plugin://')) {
      return AddonResult(type: ResultType.resolved, stream: parseDirectUrl(u));
    }
    final r = await host.open(u, cancel: cancel);
    if (r.type == ResultType.redirect && r.redirectUrl != null) {
      u = r.redirectUrl!;
      continue;
    }
    return r;
  }
  return AddonResult.error('Too many redirects');
}
