import '../addons/models.dart';
import '../library/history.dart';
import '../library/recommendations.dart';

/// Everything the player needs to know to start (and to continue after) an item.
class PlayRequest {
  final String addonId;
  final String url;
  final String title;
  final String? subtitle;
  final String? art;
  final String? fanart;

  /// Listing the item came from: used for "up next" and for autoplay.
  final String? parentUrl;
  final String? parentTitle;
  final List<KodiItem>? siblings;
  final String? mediaType;
  final int? season;
  final int? episode;

  const PlayRequest({
    required this.addonId,
    required this.url,
    required this.title,
    this.subtitle,
    this.art,
    this.fanart,
    this.parentUrl,
    this.parentTitle,
    this.siblings,
    this.mediaType,
    this.season,
    this.episode,
  });

  factory PlayRequest.fromItem(
    KodiItem item, {
    required String addonId,
    String? parentUrl,
    String? parentTitle,
    List<KodiItem>? siblings,
  }) =>
      PlayRequest(
        addonId: addonId,
        url: item.url,
        title: item.title,
        art: item.thumb,
        fanart: item.fanart,
        parentUrl: parentUrl,
        parentTitle: parentTitle,
        siblings: siblings,
        mediaType: item.mediaType.isEmpty ? null : item.mediaType,
        season: item.season,
        episode: item.episode,
      );

  factory PlayRequest.fromHistory(HistoryEntry e) => PlayRequest(
        addonId: e.addonId,
        url: e.itemUrl,
        title: e.title,
        subtitle: e.subtitle,
        art: e.art,
        fanart: e.fanart,
        parentUrl: e.parentUrl,
        parentTitle: e.parentTitle,
        mediaType: e.mediaType,
        season: e.season,
        episode: e.episode,
      );

  factory PlayRequest.fromSuggestion(Suggestion s) => PlayRequest.fromItem(
        s.item,
        addonId: s.addonId,
        parentUrl: s.parentUrl,
        parentTitle: s.parentTitle,
      );
}
