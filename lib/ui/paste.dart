import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../services/native.dart';
import 'scope.dart';

/// Lets a text field take pictures and files as well as text. Three ways in:
/// Ctrl+V, the menu on a long press or right click, and the phone keyboard's
/// own clipboard and stickers.
class MediaPaste extends StatelessWidget {
  const MediaPaste({super.key, required this.onPaste, required this.builder});
  final ValueChanged<List<String>> onPaste;
  final Widget Function(BuildContext, EditableTextContextMenuBuilder menu, ContentInsertionConfiguration keyboard) builder;

  @override
  Widget build(BuildContext context) => Actions(
        actions: {
          PasteTextIntent: CallbackAction<PasteTextIntent>(onInvoke: (i) async {
            // Asked first: once the answer comes, the field may have been left.
            final field = FocusManager.instance.primaryFocus?.context?.findAncestorStateOfType<EditableTextState>();
            if (await Native.hasPasted()) {
              if (context.mounted) await pasteMedia(context, onPaste);
            } else if (field != null && field.mounted) {
              await field.pasteText(i.cause);
            }
            return null;
          }),
        },
        child: builder(
          context,
          (_, field) => _Menu(field: field, onPaste: () => pasteMedia(context, onPaste)),
          ContentInsertionConfiguration(
            allowedMimeTypes: const ['image/png', 'image/jpeg', 'image/jpg', 'image/gif', 'image/webp', 'image/bmp', 'image/heic'],
            onContentInserted: (c) => _inserted(context, c),
          ),
        ),
      );

  Future<void> _inserted(BuildContext context, KeyboardInsertedContent c) async {
    final bytes = c.data;
    if (bytes == null || bytes.isEmpty) return context.say('The keyboard sent an empty picture');
    final path = await attempt(context, 'Pasting', () => _keep(bytes, c.mimeType));
    if (path != null && context.mounted) onPaste([path]);
  }

  static Future<String> _keep(Uint8List bytes, String mime) async {
    final kind = mime.split('/').last, ext = kind == 'jpeg' ? 'jpg' : kind;
    final f = File(p.join(await _folder(), 'Pasted.$ext'));
    await f.writeAsBytes(bytes);
    return f.path;
  }
}

/// A new empty folder for what is pasted, in the system's temporary files.
Future<String> _folder() async => (await Directory(p.join((await getTemporaryDirectory()).path, 'pasted', '${DateTime.now().microsecondsSinceEpoch}')).create(recursive: true)).path;

/// Takes the pictures and files now on the clipboard.
Future<void> pasteMedia(BuildContext context, ValueChanged<List<String>> onPaste) async {
  final got = await attempt(context, 'Pasting', () async => Native.pasted(await _folder()));
  if (got == null || !context.mounted) return;
  got.isEmpty ? context.say('What was copied is not available any more. Copy it again') : onPaste(got);
}

Future<void> copyPhoto(BuildContext context, String path) async {
  final ok = await attempt(context, 'Copying', () => Native.copyPhoto(path));
  if (ok != null && context.mounted) context.say(ok ? 'Photo copied' : 'This photo could not be copied');
}

/// The field's usual menu. Flutter offers Paste only for text, so this adds
/// its own when a picture or file was copied.
class _Menu extends StatefulWidget {
  const _Menu({required this.field, required this.onPaste});
  final EditableTextState field;
  final VoidCallback onPaste;
  @override
  State<_Menu> createState() => _MenuState();
}

class _MenuState extends State<_Menu> {
  bool _has = false;

  @override
  void initState() {
    super.initState();
    Native.hasPasted().then((v) => v && mounted ? setState(() => _has = true) : null);
  }

  @override
  Widget build(BuildContext context) => AdaptiveTextSelectionToolbar.buttonItems(
        anchors: widget.field.contextMenuAnchors,
        buttonItems: [
          for (final b in widget.field.contextMenuButtonItems)
            if (!_has || b.type != ContextMenuButtonType.paste) b,
          if (_has)
            ContextMenuButtonItem(
                type: ContextMenuButtonType.paste,
                onPressed: () {
                  widget.field.hideToolbar();
                  widget.onPaste();
                }),
        ],
      );
}
