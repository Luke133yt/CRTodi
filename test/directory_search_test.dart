import 'dart:convert';

import 'package:crtodi/addons/models.dart';
import 'package:crtodi/screens/directory_screen.dart';
import 'package:flutter_test/flutter_test.dart';

String s4meUrl(Map<String, dynamic> item) {
  final b64 = base64Encode(utf8.encode(jsonEncode(item)));
  return 'plugin://plugin.video.s4me/?${Uri.encodeComponent(b64)}';
}

void main() {
  test('Stream4Me search entry (base64 action) is opened, not picked', () {
    final item = KodiItem(
      label: 'Cerca',
      url: s4meUrl({'channel': 'globalsearch', 'action': 'new_search'}),
      folder: false,
    );
    expect(looksLikeSearchAction(item), true);

    final tvdb = KodiItem(
      label: 'Search by Title',
      url: s4meUrl({'channel': 'tvmoviedb', 'action': 'search_'}),
      folder: false,
    );
    expect(looksLikeSearchAction(tvdb), true);
  });

  test('search labels in several languages are recognised', () {
    for (final label in [
      'Global Search',
      'Search',
      'Search by Title',
      'Cerca',
      'Cerca per titolo',
      'Ricerca globale',
      'Buscar por título',
      'Rechercher',
      'Suche',
    ]) {
      final item = KodiItem(label: label, url: 'plugin://x/?a=b', folder: false);
      expect(looksLikeSearchAction(item), true, reason: label);
    }
  });

  test('ordinary episodes, streams and folders are not search actions', () {
    expect(
        looksLikeSearchAction(KodiItem(
            label: 'S01E02 - Pilot',
            url: s4meUrl({'channel': 'tv', 'action': 'play', 'title': 'Pilot'}),
            folder: false)),
        false);
    expect(
        looksLikeSearchAction(KodiItem(
            label: 'Search', url: 'plugin://x/?a=b', folder: true)),
        false);
    expect(
        looksLikeSearchAction(KodiItem(
            label: 'The Search', url: 'https://example.com/ep.mp4', folder: false)),
        false);
  });
}
