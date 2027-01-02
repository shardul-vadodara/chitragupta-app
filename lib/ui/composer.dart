import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../core/note.dart';
import '../core/tasks.dart';
import '../core/template.dart';
import '../core/threads.dart';
import '../services/native.dart';
import 'media.dart';
import 'meeting_sheet.dart';
import 'mentions.dart';
import 'note_card.dart';
import 'note_page.dart';
import 'paste.dart';
import 'scope.dart';
import 'sticky_board.dart';
import 'sticky_sheet.dart';
import 'search_page.dart';
import 'template_sheet.dart';
import 'theme.dart';

/// Ways to start a note from somewhere else in the app.
enum Capture { text, voice, photo }

/// The bar every conversation ends in: type, speak, or attach. What is made
/// here goes to [to] (the Inbox when empty) and refers to [refs].
class Composer extends StatefulWidget {
  const Composer({super.key, required this.to, required this.refs, required this.onRefs, this.onSent, this.start, this.text});
  final List<ThreadId> to;
  final List<String> refs;
  final ValueChanged<List<String>> onRefs;
  final VoidCallback? onSent;
  final ValueNotifier<Capture?>? start;
  final LinkController? text; // kept by the caller; otherwise the words go with this

  @override
  State<Composer> createState() => _ComposerState();
}

class _ComposerState extends State<Composer> {
  late final _text = widget.text ?? LinkController();
  late final _focus = FocusNode(onKeyEvent: _key);
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    widget.start?.addListener(_started);
    if (!isPhone) HardwareKeyboard.instance.addHandler(_anywhere);
    if (widget.start?.value != null) WidgetsBinding.instance.addPostFrameCallback((_) => _started());
  }

  @override
  void didUpdateWidget(Composer old) {
    super.didUpdateWidget(old);
    if (widget.refs.length > old.refs.length) _focus.requestFocus(); // chosen to be answered
  }

  @override
  void dispose() {
    widget.start?.removeListener(_started);
    if (!isPhone) HardwareKeyboard.instance.removeHandler(_anywhere);
    if (widget.text == null) _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _started() {
    final what = widget.start?.value;
    if (what == null || !mounted) return;
    widget.start!.value = null;
    switch (what) {
      case Capture.text:
        // Next frame: until this tab is on screen it cannot take the keyboard.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          // Already focused, with the keyboard put away: focus alone would not bring it back.
          if (_focus.hasFocus) SystemChannels.textInput.invokeMethod<void>('TextInput.show');
          _focus.requestFocus();
        });
      case Capture.voice:
        _record();
      case Capture.photo:
        _camera();
    }
  }

  /// At a keyboard Enter sends and Shift+Enter starts a line.
  KeyEventResult _key(FocusNode _, KeyEvent e) {
    if (isPhone || e is! KeyDownEvent || e.logicalKey != LogicalKeyboardKey.enter || HardwareKeyboard.instance.isShiftPressed || _text.value.composing.isValid) {
      return KeyEventResult.ignored;
    }
    if (!MentionHints.takeFirst(context, _text)) _send();
    return KeyEventResult.handled;
  }

  /// Ctrl+V with no text field in use pastes a picture here all the same.
  bool _anywhere(KeyEvent e) {
    final k = HardwareKeyboard.instance;
    if (e is! KeyDownEvent || e.logicalKey != LogicalKeyboardKey.keyV || !(k.isControlPressed || k.isMetaPressed) || k.isShiftPressed || k.isAltPressed) return false;
    if (!mounted || !TickerMode.valuesOf(context).enabled || ModalRoute.of(context)?.isCurrent == false) return false;
    if (FocusManager.instance.primaryFocus?.context?.findAncestorStateOfType<EditableTextState>() != null) return false;
    Native.hasPasted().then((v) => v && mounted ? pasteMedia(context, _preview) : null);
    return true;
  }

  Future<void> _template() async {
    final t = await showSheet<Template>(context, (_) => const TemplateSheet());
    if (t == null || !mounted) return;
    final n = await attempt(context, 'Starting the note', () => context.readStore.addFromTemplate(t, to: widget.to, refs: widget.refs));
    if (n == null || !mounted) return;
    _sent();
    openNote(context, n);
  }

  void _sent() {
    widget.onRefs(const []);
    widget.onSent?.call();
  }

  Future<void> _send() async {
    final text = _text.text;
    if (text.trim().isEmpty || _busy) return;
    setState(() => _busy = true);
    final n = await attempt(context, 'Saving', () => context.readStore.addText(text, to: widget.to, refs: widget.refs));
    if (!mounted) return;
    setState(() => _busy = false);
    if (n == null) return; // the words stay in the box
    _text.clear();
    _sent();
  }

  Future<void> _record() async {
    final why = await context.recorder.start();
    if (why != null && mounted) context.say(why);
  }

  Future<void> _stopRecording() async {
    final store = context.readStore, caption = _text.text;
    final stem = context.recorder.into;
    final got = await context.recorder.stop();
    if (got == null || !mounted) return;
    if (store.byStem(stem ?? '') case final note?) {
      await attempt(context, 'Saving the recording', () => store.recordInto(note, got.$1, length: got.$2));
      return;
    }
    final n = await attempt(context, 'Saving the recording', () => store.addVoice(got.$1, length: got.$2, caption: caption, to: widget.to, refs: widget.refs));
    if (n == null || !mounted) return;
    _text.clear();
    _sent();
  }

  Future<void> _preview(List<String> paths) async {
    if (paths.isEmpty || !mounted) return;
    final done = await Navigator.of(context)
        .push<List<Note>>(MaterialPageRoute(builder: (_) => MediaPreviewPage(paths: paths, caption: _text.text, to: widget.to, refs: widget.refs)));
    if (done == null || !mounted) return;
    _text.clear();
    _sent();
  }

  Future<void> _camera() async {
    if (!isPhone) return _files();
    final f = await attempt(context, 'Opening the camera', takePhoto);
    if (f != null) await _preview([f]);
  }

  Future<void> _video() async {
    final f = await attempt(context, 'Opening the camera', takeVideo);
    if (f != null) await _preview([f]);
  }

  Future<void> _files() async {
    final f = await attempt(context, 'Choosing files', pickPaths);
    if (f != null) await _preview(f);
  }

  Future<void> _checklist() async {
    final made = await showSheet<(String, List<String>)>(context, (_) => ChecklistSheet(text: _text.text));
    if (made == null || !mounted) return;
    final n = await attempt(context, 'Saving', () => context.readStore.addChecklist(made.$1, made.$2, to: widget.to, refs: widget.refs));
    if (n == null || !mounted) return;
    _text.clear();
    _sent();
  }

  Future<void> _meeting() async {
    final n = await planMeeting(context, to: widget.to);
    if (n == null || !mounted) return;
    _sent();
    context.say('Planned for ${whenLabel(n.meeting!.at, DateTime.now())}');
  }

  Future<void> _sticky() async {
    final n = await editSticky(context, to: widget.to);
    if (n == null || !mounted) return;
    _sent();
    context.say('On your board', action: 'Open', onAction: () => openBoard(context));
  }

  Future<void> _reference() async {
    final picked = await Navigator.of(context).push<List<Note>>(MaterialPageRoute(builder: (_) => const SearchPage(picking: true)));
    if (picked != null) widget.onRefs({...widget.refs, for (final n in picked) n.stem}.toList());
  }

  void _mention() {
    final v = _text.value, at = v.selection.isValid ? v.selection.end : v.text.length;
    final put = at == 0 || v.text.substring(0, at).trimRight().length < at ? '@' : ' @';
    _text.value = TextEditingValue(text: v.text.replaceRange(at, at, put), selection: TextSelection.collapsed(offset: at + put.length));
    _focus.requestFocus();
  }

  Future<void> _more() async {
    _focus.unfocus();
    final copied = await Native.hasPasted();
    if (!mounted) return;
    unawaited(
    showSheet<void>(
      context,
      (c) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final (icon, title, hint, go) in [
              if (isPhone) (Icons.photo_camera_outlined, 'Take a photo', null, _camera),
              if (isPhone) (Icons.videocam_outlined, 'Record a video', null, _video),
              if (copied) (Icons.content_paste, 'Paste', 'The photo or file you copied', () => pasteMedia(context, _preview)),
              (Icons.photo_library_outlined, 'Photos, videos and files', 'Add a caption before saving', _files),
              (Icons.checklist, 'Checklist', 'Several tasks at once', _checklist),
              (Icons.event_outlined, 'Meeting or call', 'With a reminder, and a button to join', _meeting),
              (stickyIcon, 'Sticky note', 'A goal, or something to renew', _sticky),
              (Icons.copy_all_outlined, 'Template', 'Start from a note you use often', _template),
              (Icons.reply_all, 'Refer to past notes', 'Choose one or more to answer', _reference),
              (Icons.alternate_email, 'Mention', 'Or type @ while writing', _mention),
            ])
              ListTile(
                  leading: Icon(icon),
                  title: Text(title),
                  subtitle: hint == null ? null : Text(hint),
                  onTap: () {
                    Navigator.pop(c);
                    go();
                  }),
          ]),
        ),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors, recorder = context.recorder;
    final where = widget.to.isEmpty ? null : widget.to.first;
    return Material(
      color: c.surfaceContainerLow,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (widget.refs.isNotEmpty)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 150),
                child: SingleChildScrollView(
                  child: Column(children: [
                    for (final r in widget.refs) Quote(stem: r, onRemove: () => widget.onRefs([for (final x in widget.refs) if (x != r) x])),
                  ]),
                ),
              ),
            MentionHints(controller: _text),
            ListenableBuilder(
              listenable: recorder,
              builder: (context, _) => recorder.active
                  ? RecordingBar(onDone: _stopRecording)
                  : Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      IconButton(tooltip: 'Attach or add', icon: const Icon(Icons.add_circle_outline), onPressed: _more),
                      Expanded(
                        child: MediaPaste(
                          onPaste: _preview,
                          builder: (_, menu, keyboard) => TextField(
                          controller: _text,
                          contextMenuBuilder: menu,
                          contentInsertionConfiguration: keyboard,
                          focusNode: _focus,
                          minLines: 1,
                          maxLines: 6,
                          textCapitalization: TextCapitalization.sentences,
                          decoration: InputDecoration(
                            hintText: widget.refs.isNotEmpty ? 'Reply' : where == null ? 'Note or link' : 'Note in ${where.name}',
                            hintMaxLines: 1,
                            prefixIcon: where == null ? null : Icon(threadIcon(where.kind), size: 20),
                            filled: true,
                            fillColor: c.surfaceContainerLowest,
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                          ),
                        ),
                        ),
                      ),
                      if (isPhone) IconButton(tooltip: 'Take a photo', icon: const Icon(Icons.photo_camera_outlined), onPressed: _camera),
                      ValueListenableBuilder(
                        valueListenable: _text,
                        builder: (context, v, _) => v.text.trim().isEmpty
                            ? IconButton.filled(tooltip: 'Record a voice note', icon: const Icon(Icons.mic), onPressed: _record)
                            : IconButton.filled(tooltip: 'Save', icon: const Icon(Icons.send), onPressed: _busy ? null : _send),
                      ),
                    ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class RecordingBar extends StatelessWidget {
  const RecordingBar({super.key, required this.onDone});
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final r = context.recorder, c = context.colors;
    return Row(children: [
      IconButton(
          tooltip: 'Discard',
          icon: Icon(Icons.delete_outline, color: c.error),
          onPressed: () async {
            // A slip here cannot be undone, so anything longer than a moment is asked about.
            final sure = r.elapsed.inSeconds < 5 ||
                await showDialog<bool>(
                        context: context,
                        builder: (d) => AlertDialog(title: const Text('Discard this recording?'), actions: [
                              TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Keep recording')),
                              TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Discard')),
                            ])) ==
                    true;
            if (sure) await r.discard();
          }),
      Text(formatDuration(r.elapsed), style: context.text.titleMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()], color: r.paused ? c.onSurfaceVariant : c.error)),
      const SizedBox(width: 12),
      Expanded(child: SizedBox(height: 36, child: CustomPaint(painter: _Levels([...r.levels], r.paused ? c.outline : c.primary)))),
      IconButton(tooltip: r.paused ? 'Resume' : 'Pause', icon: Icon(r.paused ? Icons.fiber_manual_record : Icons.pause), onPressed: r.togglePause),
      IconButton.filled(tooltip: 'Save recording', icon: const Icon(Icons.check), onPressed: onDone),
    ]);
  }
}

class _Levels extends CustomPainter {
  _Levels(this.levels, this.color);
  final List<double> levels;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    var x = size.width;
    for (final l in levels.reversed) {
      x -= 5;
      if (x < 0) break;
      final h = l * size.height / 2;
      canvas.drawLine(Offset(x, size.height / 2 - h), Offset(x, size.height / 2 + h), p);
    }
  }

  @override
  bool shouldRepaint(_Levels old) => true;
}

/// Several tasks at once, one on each line.
class ChecklistSheet extends StatefulWidget {
  const ChecklistSheet({super.key, this.text = '', this.titled = true});
  final String text;
  final bool titled;
  @override
  State<ChecklistSheet> createState() => _ChecklistSheetState();
}

class _ChecklistSheetState extends State<ChecklistSheet> {
  final _title = TextEditingController();
  late final _lines = TextEditingController(text: widget.text);

  @override
  void dispose() {
    _title.dispose();
    _lines.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(widget.titled ? 'Checklist' : 'Add tasks for today', style: context.text.titleLarge),
            const SizedBox(height: 12),
            if (widget.titled) ...[
              TextField(controller: _title, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(labelText: 'Title (optional)', border: OutlineInputBorder())),
              const SizedBox(height: 12),
            ],
            TextField(
                controller: _lines,
                autofocus: true,
                minLines: 4,
                maxLines: 10,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(hintText: 'One task on each line', border: OutlineInputBorder())),
            const SizedBox(height: 12),
            ValueListenableBuilder(
              valueListenable: _lines,
              builder: (c, v, _) {
                final tasks = splitTaskLines(v.text);
                return FilledButton(
                    style: FilledButton.styleFrom(minimumSize: const Size(0, 50)),
                    onPressed: tasks.isEmpty ? null : () => Navigator.pop(c, (_title.text, tasks)),
                    child: Text(tasks.length < 2 ? 'Add task' : 'Add ${tasks.length} tasks'));
              },
            ),
          ]),
        ),
      );
}
