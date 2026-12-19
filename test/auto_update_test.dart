import 'dart:io';

import 'package:crtodi/core/auto_update.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('UpdateProgress reports download fraction only while downloading', () {
    expect(
      const UpdateProgress(
        stage: UpdateStage.downloading,
        received: 25,
        total: 100,
        assetName: 'CRTodi-windows-x64-setup.exe',
      ).fraction,
      0.25,
    );
    expect(
      const UpdateProgress(stage: UpdateStage.downloading, received: 25).fraction,
      isNull,
    );
    expect(
      const UpdateProgress(stage: UpdateStage.installing, received: 25, total: 100)
          .fraction,
      isNull,
    );
  });

  test('downloadAsset streams to disk and reports progress', () async {
    final dir = await Directory.systemTemp.createTemp('crtodi-update-test');
    addTearDown(() => dir.delete(recursive: true));
    final dest = '${dir.path}/installer.exe';
    final chunks = [
      List<int>.filled(64, 1),
      List<int>.filled(64, 2),
      List<int>.filled(32, 3),
    ];
    final client = MockClient.streaming((request, bodyStream) async {
      expect(request.url.toString(), 'https://example.com/installer.exe');
      return http.StreamedResponse(Stream.fromIterable(chunks), 200,
          contentLength: 160);
    });
    final progress = <UpdateProgress>[];
    await AutoUpdater.downloadAsset(
      'https://example.com/installer.exe',
      dest,
      client,
      assetName: 'installer.exe',
      onProgress: progress.add,
    );
    expect(await File(dest).length(), 160);
    expect(progress, isNotEmpty);
    expect(progress.last.stage, UpdateStage.downloading);
    expect(progress.last.received, 160);
    expect(progress.last.total, 160);
    expect(progress.last.fraction, 1.0);
  });
}
