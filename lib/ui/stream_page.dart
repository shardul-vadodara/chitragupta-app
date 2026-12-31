import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../core/dates.dart';
import '../core/links.dart';
import '../core/note.dart';
import '../core/threads.dart';
import '../data/store.dart';
import '../services/native.dart';
import 'composer.dart';
import 'file_sheet.dart';
import 'media.dart';
import 'note_card.dart';
import 'note_page.dart';
import 'paste.dart';
import 'scope.dart';

/// A conversation with yourself: notes oldest to newest, and the composer.
/// The Inbox, every thread and "All notes" are this one screen.
class StreamPage extends StatefulWidget {
  const StreamPage({super.key, required this.title, required this.pick, this.thread, this.actions = const [], required this.empty, this.filing = false, this.composer = true, this.start, this.refs = const [], this.above});
  final Widget title;
  final List<Note> Function(Store) pick; // newest first
  final ThreadId? thread;
  final List<Widget> actions;
  final Widget empty;
  final bool filing; // show a File button on each card
  final bool composer;
  final ValueNotifier<Capture?>? start;
  final List<String> refs;
  final Widget? above;

  @override
  State<StreamPage> createState() => _StreamPageState();
}

class _StreamPageState extends State<StreamPage> {
  final _scroll = ScrollController();
  final _chosen = <String>{};
  late List<String> _refs = widget.refs;
  bool _dropping = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// A new note goes where this screen is; an answer written outside any
  /// thread follows the note it answers.
  List<ThreadId> _to(Store s) {
    if (widget.thread != null) return [widget.thread!];
    if (widget.filing || _refs.isEmpty) return const [];
    final first = s.byStem(_refs.first);
    return first == null ? const [] : threadsOf(first);
  }

  void _toggle(Note n) => setState(() => _chosen.remove(n.stem) ? null : _chosen.add(n.stem));

  void _reply(Iterable<Note> notes) => setState(() {
        _refs = {..._refs, for (final n in notes) n.stem}.toList();
        _chosen.clear();
      });

  Future<void> _file(List<Note> notes) async {
    final done = await fileNotes(context, notes);
    if (done && mounted) setState(_chosen.clear);
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store, notes = widget.pick(store);
    final chosen = [for (final n in notes.reversed) if (_chosen.contains(n.stem)) n];
    final now = DateTime.now();
    return PopScope(
      canPop: chosen.isEmpty,
      onPopInvokedWithResult: (did, _) => did ? null : setState(_chosen.clear),
      child: Scaffold(
        appBar: chosen.isEmpty ? AppBar(title: widget.title, actions: widget.actions) : _chosenBar(chosen),
        body: DropTarget(
          enable: !isPhone && widget.composer,
          onDragEntered: (_) => setState(() => _dropping = true),
          onDragExited: (_) => setState(() => _dropping = false),
          onDragDone: (d) async {
            setState(() => _dropping = false);
            final paths = [for (final f in d.files) f.path];
            if (paths.isEmpty) return;
            final done = await Navigator.of(context).push<List<Note>>(MaterialPageRoute(builder: (_) => MediaPreviewPage(paths: paths, to: _to(store), refs: _refs)));
            if (done != null && mounted) setState(() => _refs = const []);
          },
          child: ColoredBox(
            color: _dropping ? context.colors.primaryContainer : Colors.transparent,
            child: Column(children: [
              ?widget.above,
              Expanded(
                child: notes.isEmpty
                    ? widget.empty
                    : ListView.builder(
                        controller: _scroll,
                        reverse: true,
                        padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                        itemCount: notes.length,
                        itemBuilder: (c, i) {
                          final n = notes[i];
                          final newDay = i == notes.length - 1 || dateOnly(notes[i + 1].created) != dateOnly(n.created);
                          return Center(
                            key: ValueKey(n.stem),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 680),
                              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                                if (newDay)
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
                                    child: Text(dayLabel(n.created, now), style: context.text.labelLarge?.copyWith(color: context.colors.onSurfaceVariant)),
                                  ),
                                Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: _row(n)),
                              ]),
                            ),
                          );
                        },
                      ),
              ),
              if (widget.composer)
                Composer(
                  to: _to(store),
                  refs: _refs,
                  onRefs: (r) => setState(() => _refs = r),
                  start: widget.start,
                  onSent: () {
                    if (_scroll.hasClients) _scroll.animateTo(0, duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
                  },
                ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _row(Note n) {
    final picking = _chosen.isNotEmpty;
    return Dismissible(
      key: ValueKey('swipe ${n.stem}'),
      direction: picking || !widget.composer ? DismissDirection.none : DismissDirection.horizontal,
      dismissThresholds: const {DismissDirection.startToEnd: 0.2, DismissDirection.endToStart: 0.2},
      confirmDismiss: (d) async {
        // The card springs back either way; the swipe only asks for something.
        HapticFeedback.selectionClick();
        d == DismissDirection.startToEnd ? _reply([n]) : WidgetsBinding.instance.addPostFrameCallback((_) => _file([n]));
        return false;
      },
      background: _hint(Icons.reply_rounded, 'Reply', Alignment.centerLeft),
      secondaryBackground: _hint(Icons.drive_file_move_outlined, 'File', Alignment.centerRight),
      child: Semantics(
        customSemanticsActions: {
          const CustomSemanticsAction(label: 'Reply'): () => _reply([n]),
          const CustomSemanticsAction(label: 'File'): () => _file([n]),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onLongPress: () {
            HapticFeedback.selectionClick();
            _toggle(n);
          },
          onSecondaryTap: () => _toggle(n),
          onTap: () => picking ? _toggle(n) : openNote(context, n),
          child: AbsorbPointer(
            absorbing: picking,
            child: NoteCard(note: n, selected: _chosen.contains(n.stem), hideThread: widget.thread, onFile: widget.filing && !picking ? () => _file([n]) : null),
          ),
        ),
      ),
    );
  }

  Widget _hint(IconData i, String s, Alignment a) => Align(
        alignment: a,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(mainAxisSize: MainAxisSize.min, children: [Icon(i, color: context.colors.primary), Text(s, style: context.text.labelMedium)]),
        ),
      );

  PreferredSizeWidget _chosenBar(List<Note> chosen) {
    final store = context.readStore, starred = chosen.every((n) => n.starred), archived = chosen.every((n) => n.archived);
    final photo = chosen.length == 1 ? switch (chosen.single.bodyParts.images) { [final i] => store.vault!.findFile(chosen.single, i), _ => null } : null;
    return AppBar(
      backgroundColor: context.colors.primaryContainer,
      leading: IconButton(tooltip: 'Clear selection', icon: const Icon(Icons.close), onPressed: () => setState(_chosen.clear)),
      title: Text('${chosen.length}'),
      actions: [
        if (widget.composer) IconButton(tooltip: 'Reply', icon: const Icon(Icons.reply_rounded), onPressed: () => _reply(chosen)),
        IconButton(tooltip: 'File', icon: const Icon(Icons.drive_file_move_outlined), onPressed: () => _file(chosen)),
        IconButton(
            tooltip: starred ? 'Remove star' : 'Star',
            icon: Icon(starred ? Icons.star_rounded : Icons.star_outline_rounded),
            onPressed: () {
              attempt(context, 'Saving', () => store.updateAll(chosen, (n) => n.starred = !starred));
              setState(_chosen.clear);
            }),
        PopupMenuButton<String>(
          itemBuilder: (_) => [
            const PopupMenuItem(value: 'share', child: Text('Share')),
            if (photo != null) const PopupMenuItem(value: 'photo', child: Text('Copy photo')),
            const PopupMenuItem(value: 'copy', child: Text('Copy text')),
            PopupMenuItem(value: 'archive', child: Text(archived ? 'Restore from archive' : 'Archive')),
            const PopupMenuItem(value: 'delete', child: Text('Delete')),
          ],
          onSelected: (v) async {
            setState(_chosen.clear);
            switch (v) {
              case 'share':
                await attempt(context, 'Sharing', () => shareNotes(store, chosen));
              case 'copy':
                await Clipboard.setData(ClipboardData(text: chosen.map(plainText).join('\n\n')));
              case 'photo':
                await copyPhoto(context, photo!);
              case 'archive':
                await archiveNotes(context, chosen, on: !archived);
              case 'delete':
                await deleteNotes(context, chosen);
            }
          },
        ),
      ],
    );
  }
}

String plainText(Note n) => [
      if (n.title.isNotEmpty) n.title,
      if (n.source != null) n.source!,
      if (n.type != NoteType.clip && n.bodyParts.text.isNotEmpty) plainLinks(n.bodyParts.text),
      if (n.tasks.isNotEmpty) n.tasks.map((t) => '${t.done ? '☑' : '☐'} ${plainLinks(t.text)}').join('\n'),
      if (n.transcript.isNotEmpty) plainLinks(n.transcript),
    ].join('\n');

Future<void> shareNotes(Store store, List<Note> notes) async {
  final files = [
    for (final n in notes) ...[
      ?n.mediaPath,
      if (n.type != NoteType.clip)
        for (final f in [...n.bodyParts.images, ...n.bodyParts.files]) ?store.vault!.findFile(n, f),
    ],
  ];
  final text = notes.map(plainText).where((t) => t.isNotEmpty).join('\n\n');
  await SharePlus.instance.share(ShareParams(text: text.isEmpty ? null : text, files: files.isEmpty ? null : [for (final f in files) XFile(f)]));
}

Future<void> archiveNotes(BuildContext context, List<Note> notes, {bool on = true}) async {
  final store = context.readStore, m = ScaffoldMessenger.of(context);
  await attempt(context, on ? 'Archiving' : 'Restoring', () async {
    await store.archive(notes, on: on);
    sayOn(m, on ? 'Archived' : 'Restored',
        action: 'Undo', onAction: () => store.archive([for (final n in notes) ?store.byStem(n.stem)], on: !on));
  });
}

Future<void> deleteNotes(BuildContext context, List<Note> notes) async {
  final store = context.readStore, m = ScaffoldMessenger.of(context);
  await attempt(context, 'Deleting', () async {
    final undo = await store.trash(notes);
    sayOn(m, notes.length == 1 ? 'Moved to the vault’s trash' : '${notes.length} notes moved to the vault’s trash', action: 'Undo', onAction: undo);
  });
}
