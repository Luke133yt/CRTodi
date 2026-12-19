import 'package:crtodi/addons/models.dart';
import 'package:crtodi/addons/text_clean.dart';
import 'package:crtodi/yourtv/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('cleanKodiText strips Stream4Me style formatting tags', () {
    expect(
      cleanKodiText('[B]Bold[/B] [I]Italic[/I] & [b]lower[/b] [COLOR yellow]Yellow[/COLOR]'),
      'Bold Italic & lower Yellow',
    );
    expect(
      cleanKodiText('[U]sub[/U] [LIGHT]light[/LIGHT] [LOWERCASE]x[/LOWERCASE]'),
      'sub light x',
    );
    expect(cleanKodiText('[B]Line[/B][CR]Second'), 'Line\nSecond');
    expect(cleanKodiText('Plain [title] stays'), 'Plain [title] stays');
  });

  test('KodiItem.fromJson cleans labels and nested info values', () {
    final item = KodiItem.fromJson({
      'label': '[B]Show[/B]',
      'label2': '[I]S01E01[/I]',
      'url': 'plugin://x/1',
      'folder': false,
      'art': {'thumb': 'https://example.com/[B].jpg'},
      'info': {
        'title': '[B]Show[/B]',
        'plot': '[COLOR red]A plot[/COLOR]',
        'genre': ['[B]Drama[/B]', 'Sci-Fi'],
        'duration': 120,
      },
    });
    expect(item.label, 'Show');
    expect(item.label2, 'S01E01');
    expect(item.info['title'], 'Show');
    expect(item.info['plot'], 'A plot');
    expect(item.info['genre'], ['Drama', 'Sci-Fi']);
    expect(item.info['duration'], 120);
    expect(item.art['thumb'], 'https://example.com/[B].jpg');
  });

  test('YourTV models clean persisted episode/show/ad titles', () {
    final ep = EpisodeRef.fromJson({
      'title': '[B]1x01 - Pilot[/B]',
      'url': 'http://x/1.mp4',
      'overview': '[I]Episode plot[/I]',
    });
    expect(ep.title, '1x01 - Pilot');
    expect(ep.overview, 'Episode plot');
    final show = ShowEntry.fromJson({
      'id': 's1',
      'title': '[B]Series[/B]',
      'source': {'addonId': '', 'url': 'http://x/show', 'isFolder': false},
      'episodes': [ep.toJson()],
      'synopsis': '[COLOR yellow]Synopsis[/COLOR]',
    });
    expect(show.title, 'Series');
    expect(show.synopsis, 'Synopsis');
    expect(show.episodes.first.title, '1x01 - Pilot');
  });
}
