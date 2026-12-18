import 'package:flutter/widgets.dart';

import 'translations.dart';

/// English is the source language: the English text IS the key. A missing
/// translation simply falls back to the English text.
String translate(String lang, String text, [Map<String, String>? args]) {
  var out = lang == 'en' ? text : (kTranslations[lang]?[text] ?? text);
  if (args != null) {
    args.forEach((k, v) => out = out.replaceAll('{$k}', v));
  }
  return out;
}

extension TrContext on BuildContext {
  /// Translates [text] into the language selected in Settings.
  String tr(String text, [Map<String, String>? args]) =>
      translate(Localizations.localeOf(this).languageCode, text, args);
}
