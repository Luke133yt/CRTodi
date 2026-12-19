import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';

/// Small helpers to move text files in and out of the app.
class FileIo {
  /// Lets the user choose where to save [text]. Returns the saved path
  /// (or a label) or null if cancelled.
  static Future<String?> saveText(String suggestedName, String text,
      {String dialogTitle = 'Save'}) async {
    final bytes = Uint8List.fromList(utf8.encode(text));
    final path = await FilePicker.platform.saveFile(
      dialogTitle: dialogTitle,
      fileName: suggestedName,
      bytes: bytes, // mobile platforms write the bytes themselves
    );
    if (path == null) return null;
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      await File(path).writeAsBytes(bytes); // desktop only returns the path
    }
    return path;
  }

  /// Lets the user pick a text file and returns its content.
  static Future<String?> pickText({List<String>? extensions}) async {
    final r = await FilePicker.platform.pickFiles(
      type: extensions == null ? FileType.any : FileType.custom,
      allowedExtensions: extensions,
      withData: true,
    );
    if (r == null || r.files.isEmpty) return null;
    final f = r.files.first;
    if (f.bytes != null) return utf8.decode(f.bytes!, allowMalformed: true);
    if (f.path != null) return File(f.path!).readAsString();
    return null;
  }

  /// Picks any file and returns its path (for add-on zips).
  static Future<String?> pickPath({List<String>? extensions}) async {
    final r = await FilePicker.platform.pickFiles(
      type: extensions == null ? FileType.any : FileType.custom,
      allowedExtensions: extensions,
    );
    return r?.files.single.path;
  }

  /// Picks one or more files (for add-on zips that must be installed in
  /// order, e.g. a partial zip and the complete one for the same add-on).
  static Future<List<String>?> pickPaths({List<String>? extensions}) async {
    final r = await FilePicker.platform.pickFiles(
      type: extensions == null ? FileType.any : FileType.custom,
      allowedExtensions: extensions,
    );
    return r?.files.map((f) => f.path!).whereType<String>().toList();
  }

  static Future<void> copy(String text) =>
      Clipboard.setData(ClipboardData(text: text));

  static Future<String?> paste() async =>
      (await Clipboard.getData(Clipboard.kTextPlain))?.text;
}
