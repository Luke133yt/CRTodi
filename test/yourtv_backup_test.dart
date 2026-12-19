import 'dart:io';

import 'package:crtodi/core/storage.dart';
import 'package:crtodi/yourtv/models.dart';
import 'package:crtodi/yourtv/yourtv_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(() {
    Storage.dir = Directory.systemTemp.createTempSync('crtodi_test_');
  });

  Map<String, dynamic> backup(List<Channel> channels) => {
        'format': YourTvStore.backupFormat,
        'version': 1,
        'channels': channels.map((c) => c.toJson()).toList(),
      };

  test('adding a backup auto-renames duplicate channel names', () {
    final store = YourTvStore()
      ..channels = [
        Channel(number: 1, name: 'Italia'),
        Channel(number: 2, name: 'Boing'),
      ];
    final data = backup([
      Channel(number: 1, name: 'Italia'),
      Channel(number: 2, name: 'Rai 1'),
      Channel(number: 3, name: 'Boing'),
    ]);
    final n = store.importBackup(data);
    expect(n, 3);
    expect(store.channels.length, 5);
    final names = store.channels.map((c) => c.name).toList();
    expect(names, containsAll(['Italia', 'Italia (1)', 'Boing', 'Boing (1)', 'Rai 1']));
    expect(store.channels.map((c) => c.number).toSet().length, 5);
  });

  test('custom names replace the suggested ones and stay unique', () {
    final store = YourTvStore()
      ..channels = [Channel(number: 1, name: 'Italia')];
    final data = backup([
      Channel(number: 1, name: 'Italia'),
      Channel(number: 2, name: 'Italia'),
    ]);
    final n = store.importBackup(data, names: {0: 'La mia Italia', 1: 'Italia'});
    expect(n, 2);
    expect(store.channels.map((c) => c.name).toList(),
        ['Italia', 'La mia Italia', 'Italia (1)']);
  });

  test('replace discards existing channels and still dedupes the backup', () {
    final store = YourTvStore()
      ..channels = [Channel(number: 5, name: 'Old')];
    final data = backup([
      Channel(number: 1, name: 'Italia'),
      Channel(number: 2, name: 'Italia'),
    ]);
    final n = store.importBackup(data, replace: true);
    expect(n, 2);
    expect(store.channels.map((c) => c.name).toList(), ['Italia', 'Italia (1)']);
  });

  test('rejects files that are not CRTodi YourTV backups', () {
    final store = YourTvStore();
    expect(() => store.importBackup({'format': 'other'}),
        throwsA(isA<FormatException>()));
  });

  test('favorite and mature flags round-trip and filter', () {
    final a = Channel(number: 1, name: 'A', favorite: true, mature: true);
    final b = Channel(number: 2, name: 'B');
    final copy = Channel.fromJson(a.toJson());
    expect(copy.favorite, true);
    expect(copy.mature, true);
    final store = YourTvStore()..channels = [a, b];
    expect(store.visibleChannels(hideMature: true).map((c) => c.name), ['B']);
    expect(store.visibleChannels(hideMature: false).length, 2);
    store.setFavorite(b, true);
    expect(b.favorite, true);
    expect(store.visibleChannels(hideMature: true).map((c) => c.name), ['B']);
  });

  test('suggestUniqueNames handles multiple consecutive duplicates', () {
    final store = YourTvStore()
      ..channels = [Channel(number: 1, name: 'Italia')];
    expect(store.suggestUniqueNames(['Italia', 'Italia', 'Italia']),
        ['Italia (1)', 'Italia (2)', 'Italia (3)']);
  });
}
