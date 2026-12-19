/// Strips Kodi BBCode-like formatting markup from text that came from add-ons.
///
/// Add-ons (especially Stream4Me) decorate labels, titles, synopses and other
/// metadata with tags such as `[B]...[/B]`, `[I]...[/I]` or
/// `[COLOR yellow]...[/COLOR]`. Kodi's skin renderer interprets them; CRTodi's
/// plain text widgets would show them literally. The Python host strips them
/// too, and this Dart-side copy also cleans data already stored in YourTV and
/// watch history.
final RegExp _lineBreakTag = RegExp(r'\[(?:cr|br)\s*/?\]', caseSensitive: false);
final RegExp _bbcodeTag = RegExp(
  r'\[/?(?:b|i|u|light|lowercase|uppercase|capitalize|'
  r'color(?:[\s=][^\]]*)?|size(?:[\s=][^\]]*)?|'
  r'font(?:[\s=][^\]]*)?|url(?:[\s=][^\]]*)?)\]',
  caseSensitive: false,
);

String cleanKodiText(String value) {
  if (value.isEmpty) return value;
  var s = value.replaceAll(_lineBreakTag, '\n');
  s = s.replaceAll(_bbcodeTag, '');
  s = s.replaceAll(RegExp(r'[ \t]+'), ' ');
  s = s.replaceAll(RegExp(r' *\n *'), '\n');
  return s.trim();
}

/// Recursively cleans string values (and string elements of lists) while
/// leaving numbers, booleans and null untouched.
dynamic cleanKodiValue(dynamic value) {
  if (value is String) return cleanKodiText(value);
  if (value is List) return [for (final v in value) cleanKodiValue(v)];
  if (value is Map) {
    return {
      for (final e in value.entries) e.key: cleanKodiValue(e.value),
    };
  }
  return value;
}
