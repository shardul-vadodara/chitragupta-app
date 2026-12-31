import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../core/filter.dart';
import '../core/note.dart';
import '../core/threads.dart';
import 'note_card.dart';
import 'note_page.dart';
import 'scope.dart';
import 'theme.dart';
import 'threads_page.dart';
import 'views.dart';

/// Finds notes and threads. When [picking], notes are ticked and handed back
/// to be answered. With [view], changes that saved view and hands back its name.
class SearchPage extends StatefulWidget {
  const SearchPage({super.key, this.picking = false, this.view});
  final bool picking;
  final SavedView? view;
  @override
  State<SearchPage> createState() => _SearchPageState();
}

const _kindIcons = {
  NoteKind.voice: Icons.mic_none,
  NoteKind.photo: Icons.photo_outlined,
  NoteKind.clip: Icons.link,
  NoteKind.todo: Icons.checklist,
  NoteKind.file: Icons.description_outlined,
};

class _SearchPageState extends State<SearchPage> {
  late var _f = widget.view?.filter ?? const NoteFilter();
  late final _q = TextEditingController(text: _f.words);
  final _chosen = <String>{};

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  void _set(NoteFilter f) => setState(() => _f = f);
  void _tap(Note n) => widget.picking ? setState(() => _chosen.remove(n.stem) ? null : _chosen.add(n.stem)) : openNote(context, n);

  Future<void> _thread() async {
    final store = context.readStore;
    final id = await showSheet<ThreadId>(
        context, (_) => PickSheet(hint: 'Find a project, person or event', none: 'No threads yet', items: [for (final t in store.threads) if (!_f.threads.contains(t.id)) (t.id, t.id.name, threadIcon(t.id.kind))]));
    // A note has one project and one event, but may have many people.
    if (id != null) _set(_f.copy(threads: {for (final t in _f.threads) if (id.kind == ThreadKind.person || t.kind != id.kind) t, id}));
  }

  Future<void> _tag() async {
    final store = context.readStore;
    final tag = await showSheet<String>(context, (_) => PickSheet(hint: 'Find a tag', none: 'No tags yet', items: [for (final t in store.tags) if (!_f.tags.contains(t)) (t, '#$t', Icons.tag)]));
    if (tag != null) _set(_f.copy(tags: {..._f.tags, tag}));
  }

  Future<void> _date() async {
    final now = DateTime.now();
    final days = await showSheet<int>(
      context,
      (c) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            for (final (d, name) in const [(1, 'Today'), (7, 'Last 7 days'), (30, 'Last 30 days'), (90, 'Last 90 days'), (365, 'Last 365 days')])
              ListTile(leading: const Icon(Icons.history), title: Text(name), selected: _f.days == d, onTap: () => Navigator.pop(c, d)),
            ListTile(leading: const Icon(Icons.date_range), title: const Text('Between two days'), onTap: () => Navigator.pop(c, 0)),
          ]),
        ),
      ),
    );
    if (days == null || !mounted) return;
    if (days > 0) return _set(_f.dated(days: days));
    final r = await showDateRangePicker(
        context: context, firstDate: DateTime(2000), lastDate: dateOnly(now), initialDateRange: _f.from != null && _f.to != null ? DateTimeRange(start: _f.from!, end: _f.to!) : null);
    if (r != null) _set(_f.dated(from: dateOnly(r.start), to: dateOnly(r.end)));
  }

  Future<void> _save() async {
    final nav = Navigator.of(context);
    final name = await nameView(context, _f, was: widget.view);
    if (name == null || !mounted) return;
    widget.view != null ? nav.pop(name) : context.say('Saved. Your views are at the top of Threads');
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store, q = _f.words.trim();
    final found = store.find(_f), notes = found.take(200).toList();
    final threads = widget.picking || q.isEmpty || !_f.copy(words: '').isEmpty ? const <Thread>[] : store.threads.where((t) => t.id.name.toLowerCase().contains(q.toLowerCase())).take(6).toList();
    Widget gap(Widget w) => Padding(padding: const EdgeInsets.only(right: 8), child: w);
    return Scaffold(
      appBar: AppBar(
        title: TextField(
            controller: _q,
            autofocus: widget.view == null,
            onChanged: (v) => _set(_f.copy(words: v)),
            decoration: InputDecoration(hintText: widget.picking ? 'Find notes to refer to' : 'Search words or #tags', border: InputBorder.none)),
        actions: [
          if (_q.text.isNotEmpty)
            IconButton(
                tooltip: 'Clear',
                icon: const Icon(Icons.close),
                onPressed: () {
                  _q.clear();
                  _set(_f.copy(words: ''));
                })
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(52),
          child: SizedBox(
            height: 52,
            child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
              for (final t in _f.threads)
                gap(InputChip(avatar: Icon(threadIcon(t.kind), size: 18), label: Text(t.name), selected: true, showCheckmark: false, onDeleted: () => _set(_f.copy(threads: {..._f.threads}..remove(t))))),
              for (final t in _f.tags) gap(InputChip(label: Text('#$t'), selected: true, showCheckmark: false, onDeleted: () => _set(_f.copy(tags: {..._f.tags}..remove(t))))),
              if (_f.dateWords case final d?) gap(InputChip(avatar: const Icon(Icons.event, size: 18), label: Text(d), selected: true, showCheckmark: false, onPressed: _date, onDeleted: () => _set(_f.dated()))),
              gap(ActionChip(avatar: const Icon(Icons.folder_outlined, size: 18), label: const Text('Filed under'), onPressed: _thread)),
              gap(ActionChip(avatar: const Icon(Icons.tag, size: 18), label: const Text('Tag'), onPressed: _tag)),
              if (_f.dateWords == null) gap(ActionChip(avatar: const Icon(Icons.event, size: 18), label: const Text('Date'), onPressed: _date)),
              gap(FilterChip(label: const Text('Starred'), selected: _f.starred, onSelected: (v) => _set(_f.copy(starred: v)))),
              for (final k in NoteKind.values)
                gap(FilterChip(
                    avatar: Icon(_kindIcons[k], size: 18),
                    label: Text(k.label),
                    selected: _f.types.containsAll(k.types),
                    showCheckmark: false,
                    onSelected: (v) => _set(_f.copy(types: v ? {..._f.types, ...k.types} : _f.types.difference(k.types))))),
            ]),
          ),
        ),
      ),
      floatingActionButton: _chosen.isEmpty
          ? null
          : FloatingActionButton.extended(
              icon: const Icon(Icons.reply_rounded),
              label: Text('Refer to ${_chosen.length}'),
              onPressed: () => Navigator.pop(context, [for (final s in _chosen) ?store.byStem(s)])),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: Column(children: [
            if (!widget.picking && !_f.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
                child: Row(children: [
                  Expanded(child: Text(found.length == 1 ? '1 note' : '${found.length} notes', style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant))),
                  TextButton.icon(onPressed: _save, icon: const Icon(Icons.bookmark_add_outlined, size: 20), label: Text(widget.view == null ? 'Save view' : 'Update view')),
                ]),
              ),
            Expanded(
              child: notes.isEmpty && threads.isEmpty
                  ? EmptyState(icon: Icons.search_off, title: 'Nothing found', hint: _f.isEmpty ? 'No notes here yet.' : 'Try fewer words, or another filter.')
                  : ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 96), children: [
                      for (final t in threads)
                        ListTile(leading: Icon(threadIcon(t.id.kind)), title: Text(t.id.name), subtitle: Text('${t.notes.length} notes'), onTap: () => openThread(context, t.id)),
                      for (final n in notes)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => _tap(n),
                              child: AbsorbPointer(absorbing: widget.picking, child: NoteCard(note: n, selected: _chosen.contains(n.stem)))),
                        ),
                      if (found.length > notes.length) Padding(padding: const EdgeInsets.all(16), child: Text('The newest ${notes.length} are shown', textAlign: TextAlign.center, style: context.text.bodySmall)),
                    ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// One of many, found by typing part of its name.
class PickSheet<T> extends StatefulWidget {
  const PickSheet({super.key, required this.items, required this.hint, required this.none});
  final List<(T, String, IconData)> items;
  final String hint, none;
  @override
  State<PickSheet<T>> createState() => _PickSheetState<T>();
}

class _PickSheetState<T> extends State<PickSheet<T>> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final shown = [for (final i in widget.items) if (i.$2.toLowerCase().contains(_q.trim().toLowerCase())) i];
    return SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: TextField(onChanged: (v) => setState(() => _q = v), decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: widget.hint, border: const OutlineInputBorder())),
        ),
        if (shown.isEmpty) Padding(padding: const EdgeInsets.all(24), child: Text(widget.items.isEmpty ? widget.none : 'Nothing found')),
        Flexible(
          child: ListView.builder(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
              itemCount: shown.length,
              itemBuilder: (c, i) => ListTile(leading: Icon(shown[i].$3), title: Text(shown[i].$2), onTap: () => Navigator.pop(c, shown[i].$1))),
        ),
      ]),
    );
  }
}
