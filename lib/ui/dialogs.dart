import 'package:flutter/material.dart';

import '../core/i18n.dart';

/// Shows a Kodi add-on dialog (select / yes-no / ok / input / multiselect) and
/// returns the value the Python side expects.
Future<dynamic> showAddonDialog(BuildContext context, Map<String, dynamic> d) async {
  final kind = d['kind'] as String? ?? 'ok';
  final heading = (d['heading'] as String?) ?? '';
  final message = (d['message'] as String?) ?? '';
  switch (kind) {
    case 'ok':
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: heading.isEmpty ? null : Text(heading),
          content: SingleChildScrollView(child: Text(message)),
          actions: [
            TextButton(
                autofocus: true,
                onPressed: () => Navigator.pop(ctx),
                child: Text(ctx.tr('OK')))
          ],
        ),
      );
      return true;
    case 'yesno':
      final yes = (d['yeslabel'] as String?) ?? '';
      final no = (d['nolabel'] as String?) ?? '';
      final r = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: heading.isEmpty ? null : Text(heading),
          content: Text(message),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(no.isEmpty ? ctx.tr('No') : no)),
            TextButton(
                autofocus: true,
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(yes.isEmpty ? ctx.tr('Yes') : yes)),
          ],
        ),
      );
      return r ?? false;
    case 'select':
      final options = List<String>.from(d['options'] as List? ?? const []);
      final r = await showDialog<int>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: heading.isEmpty ? null : Text(heading),
          children: [
            for (var i = 0; i < options.length; i++)
              ListTile(
                autofocus: i == 0,
                onTap: () => Navigator.pop(ctx, i),
                title: Text(options[i]),
              ),
          ],
        ),
      );
      return r ?? -1;
    case 'multiselect':
      final options = List<String>.from(d['options'] as List? ?? const []);
      final chosen = <int>{};
      final r = await showDialog<List<int>>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setState) => AlertDialog(
            title: heading.isEmpty ? null : Text(heading),
            content: SizedBox(
              width: 400,
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (var i = 0; i < options.length; i++)
                    CheckboxListTile(
                      autofocus: i == 0,
                      value: chosen.contains(i),
                      title: Text(options[i]),
                      onChanged: (v) => setState(() {
                        if (v == true) {
                          chosen.add(i);
                        } else {
                          chosen.remove(i);
                        }
                      }),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(ctx.tr('Cancel'))),
              TextButton(
                  onPressed: () => Navigator.pop(ctx, chosen.toList()..sort()),
                  child: Text(ctx.tr('OK'))),
            ],
          ),
        ),
      );
      return r;
    case 'input':
      return promptText(
        context,
        title: heading,
        initial: (d['default'] as String?) ?? '',
        obscure: (d['hidden'] as bool?) ?? false,
        numeric: (d['numeric'] as bool?) ?? false,
      );
  }
  return null;
}

/// Simple text prompt. Returns null when cancelled.
Future<String?> promptText(
  BuildContext context, {
  required String title,
  String initial = '',
  String? hint,
  bool obscure = false,
  bool numeric = false,
  int maxLines = 1,
}) {
  final ctl = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: title.isEmpty ? null : Text(title),
      content: TextField(
        controller: ctl,
        autofocus: true,
        obscureText: obscure,
        keyboardType: numeric
            ? TextInputType.number
            : (maxLines > 1 ? TextInputType.multiline : TextInputType.text),
        minLines: maxLines > 1 ? 3 : 1,
        maxLines: maxLines,
        decoration: InputDecoration(hintText: hint),
        onSubmitted: maxLines == 1 ? (v) => Navigator.pop(ctx, v) : null,
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx), child: Text(ctx.tr('Cancel'))),
        TextButton(
            onPressed: () => Navigator.pop(ctx, ctl.text),
            child: Text(ctx.tr('OK'))),
      ],
    ),
  );
}

Future<bool> confirm(BuildContext context, String title, {String? message}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: message == null ? null : Text(message),
      actions: [
        TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(ctx.tr('Cancel'))),
        TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.tr('OK'))),
      ],
    ),
  );
  return r ?? false;
}

/// Pick one entry out of [options]; returns its index or null.
Future<int?> pickOne(BuildContext context, String title, List<String> options) {
  return showDialog<int>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: Text(title),
      children: [
        for (var i = 0; i < options.length; i++)
          ListTile(
            autofocus: i == 0,
            onTap: () => Navigator.pop(ctx, i),
            title: Text(options[i]),
          ),
      ],
    ),
  );
}
