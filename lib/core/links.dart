import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

const kGithubUser = 'Luke133yt';
const kGithubUrl = 'https://github.com/Luke133yt';
const kRepoUrl = 'https://github.com/Luke133yt/CRTodi';
const kReleasesUrl = 'https://github.com/Luke133yt/CRTodi/releases';
const kCommunityUrl = 'https://github.com/Luke133yt/CRTodi/tree/main/CommunityTV';
const kTraktAppsUrl = 'https://trakt.tv/oauth/applications';
const kTmdbApiUrl = 'https://www.themoviedb.org/settings/api';

/// Opens an external URL in the system browser. Returns false when it fails.
Future<bool> openExternalUrl(String url) async {
  try {
    return await launchUrl(Uri.parse(url),
        mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}

/// Small text link that opens [url] and shows a selectable fallback when no
/// browser can be launched.
class ExternalLink extends StatelessWidget {
  final String url;
  final String label;
  final TextStyle? style;
  final IconData? icon;

  const ExternalLink({
    super.key,
    required this.url,
    required this.label,
    this.style,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[
      if (icon != null) ...[Icon(icon, size: 16), const SizedBox(width: 6)],
      Flexible(
        child: Text(
          label,
          style: (style ?? const TextStyle(fontSize: 13)).copyWith(
            color: style?.color ?? Theme.of(context).colorScheme.primary,
            decoration: TextDecoration.underline,
          ),
        ),
      ),
    ];
    return InkWell(
      onTap: () async {
        final ok = await openExternalUrl(url);
        if (!ok && context.mounted) {
          await showDialog<void>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text(label),
              content: SelectableText(url),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('OK'),
                ),
              ],
            ),
          );
        }
      },
      child: Row(mainAxisSize: MainAxisSize.min, children: children),
    );
  }
}
