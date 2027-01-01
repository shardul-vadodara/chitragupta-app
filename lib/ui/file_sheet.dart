import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../core/links.dart';
import '../core/note.dart';
import '../core/repeat.dart';
import '../core/threads.dart';
import 'scope.dart';
import 'theme.dart';
import 'when_sheet.dart';

/// Files one or more notes: people, a project, an event, tags and a reminder,
/// all in one place. True when it was saved.
Future<bool> fileNotes(BuildContext context, List<Note> notes) async =>
    await showSheet<bool>(context, (_) => FileSheet(notes: notes)) ?? false;

class FileSheet extends StatefulWidget {
  const FileSheet({super.key, required this.notes});
  final List<Note> notes;
  @override
  State<FileSheet> createState() => _FileSheetState();
}

class _FileSheetState extends State<FileSheet> {
  final _find = TextEditingController(), _tag = TextEditingController();
  late final bool _one = widget.notes.length == 1;
  late final _to = {if (_one) ...threadsOf(widget.notes.single)};
  late final _tags = {if (_one) ...widget.notes.single.tags};
  late DateTime? _when = _one ? widget.notes.single.reminder : null;
  late Repeat? _repeat = _one ? widget.notes.single.repeat : null;
  bool _whenTouched = false, _busy = false;

  @override
  void dispose() {
    _find.dispose();
    _tag.dispose();
    super.dispose();
  }

  void _toggle(ThreadId id) => setState(() {
        if (_to.remove(id)) return;
        // One project and one event; any number of people.
        if (id.kind != ThreadKind.person) _to.removeWhere((t) => t.kind == id.kind);
        _to.add(id);
        _find.clear();
      });

  void _addTag([String? t]) {
    final tag = cleanTag(t ?? _tag.text);
    setState(() {
      if (tag.isNotEmpty) _tags.add(tag);
      _tag.clear();
    });
  }

  Future<void> _save() async {
    _addTag(); // what was typed but not confirmed is meant too
    setState(() => _busy = true);
    final store = context.readStore, nav = Navigator.of(context);
    final ok = await attempt(context, 'Filing', () async {
      await store.updateAll(widget.notes, (n) {
        // With several notes the sheet adds to what each has.
        if (_one || _to.isNotEmpty) fileNote(n, _one ? _to : {...threadsOf(n).where((t) => t.kind == ThreadKind.person || !_to.any((x) => x.kind == t.kind)), ..._to});
        n.tags = _one ? _tags.toList() : {...n.tags, ..._tags}.toList();
        if (_whenTouched) {
          n.reminder = _when;
          n.repeat = _repeat;
        }
      });
      return true;
    });
    if (_when != null && _whenTouched) await store.notifier.askPermission();
    if (!mounted) return;
    ok == true ? nav.pop(true) : setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store, q = _find.text.trim(), c = context.colors;
    final open = store.threads.where((t) => !t.closed || _to.contains(t.id)).map((t) => t.id);
    final found = q.isEmpty ? open.where((t) => !_to.contains(t)).take(10) : open.where((t) => t.name.toLowerCase().contains(q.toLowerCase())).take(10);
    final name = cleanName(q);
    final typed = _tag.text.trim().replaceFirst('#', '').toLowerCase();
    final tagHints = store.tags.where((t) => !_tags.contains(t) && (typed.isEmpty || t.toLowerCase().contains(typed))).take(8);
    Widget heading(String s) => Padding(padding: const EdgeInsets.fromLTRB(4, 18, 4, 8), child: Text(s, style: context.text.titleSmall));
    return SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(_one ? 'File this note' : 'File ${widget.notes.length} notes', style: context.text.titleLarge),
              const SizedBox(height: 12),
              TextField(
                controller: _find,
                onChanged: (_) => setState(() {}),
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Find or create a project, person or event', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 4, children: [
                if (q.isEmpty)
                  for (final t in _to) FilterChip(avatar: Icon(threadIcon(t.kind), size: 18), label: Text(t.name), selected: true, showCheckmark: false, onSelected: (_) => _toggle(t), onDeleted: () => _toggle(t)),
                for (final t in found) FilterChip(avatar: Icon(threadIcon(t.kind), size: 18), label: Text(t.name), selected: _to.contains(t), showCheckmark: false, onSelected: (_) => _toggle(t)),
                if (name.isNotEmpty)
                  for (final k in ThreadKind.values)
                    if (!open.contains(ThreadId(k, name)))
                      ActionChip(avatar: Icon(Icons.add, size: 18, color: c.primary), label: Text('${threadWord(k)} “$name”'), onPressed: () => _toggle(ThreadId(k, name))),
              ]),
              if (q.isEmpty && _to.isEmpty && found.isEmpty)
                Text('Type a name above to start your first project, person or event.', style: context.text.bodyMedium?.copyWith(color: c.onSurfaceVariant)),
              heading('Tags'),
              TextField(
                controller: _tag,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _addTag(),
                decoration: InputDecoration(
                    prefixText: '#', hintText: 'Add a tag', border: const OutlineInputBorder(), isDense: true, suffixIcon: IconButton(tooltip: 'Add tag', icon: const Icon(Icons.add), onPressed: _addTag)),
              ),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 4, children: [
                for (final t in _tags) InputChip(label: Text('#$t'), selected: true, showCheckmark: false, onDeleted: () => setState(() => _tags.remove(t))),
                for (final t in tagHints) ActionChip(label: Text('#$t'), onPressed: () => _addTag(t)),
              ]),
              heading('Reminder'),
              ListTile(
                tileColor: c.surfaceContainerLowest,
                leading: const Icon(Icons.notifications_none),
                title: Text(_when == null ? 'No reminder' : whenLabel(_when!, DateTime.now())),
                subtitle: _repeat == null ? null : Text(_repeat!.label),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  final w = await askWhen(context, current: _when, repeat: _repeat);
                  if (w != null && mounted) {
                    setState(() {
                      _when = w.at;
                      _repeat = w.repeat;
                      _whenTouched = true;
                    });
                  }
                },
              ),
              const SizedBox(height: 16),
            ]),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(0, 50)), onPressed: _busy ? null : _save, child: Text(_to.isEmpty && _one ? 'Keep in Inbox' : 'Save')),
          ),
        ),
      ]),
    );
  }
}
