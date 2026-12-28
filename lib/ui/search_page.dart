import 'package:material_ui/material_ui.dart';

import '../core/note.dart';
import '../core/threads.dart';
import 'note_card.dart';
import 'note_page.dart';
import 'scope.dart';
import 'theme.dart';
import 'threads_page.dart';

/// Finds notes and threads. When [picking], notes are ticked and handed back
/// to be answered.
class SearchPage extends StatefulWidget {
  const SearchPage({super.key, this.picking = false});
  final bool picking;
  @override
  State<SearchPage> createState() => _SearchPageState();
}

enum _Kind {
  voice('Voice', Icons.mic_none, {NoteType.voice}),
  photo('Photos and videos', Icons.photo_outlined, {NoteType.photo, NoteType.video}),
  clip('Links', Icons.link, {NoteType.clip}),
  todo('Checklists', Icons.checklist, {NoteType.todo}),
  file('Files', Icons.description_outlined, {NoteType.document});

  const _Kind(this.label, this.icon, this.types);
  final String label;
  final IconData icon;
  final Set<NoteType> types;
}

class _SearchPageState extends State<SearchPage> {
  final _q = TextEditingController();
  final _chosen = <String>{};
  _Kind? _kind;
  bool _starred = false;

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  void _tap(Note n) => widget.picking ? setState(() => _chosen.remove(n.stem) ? null : _chosen.add(n.stem)) : openNote(context, n);

  @override
  Widget build(BuildContext context) {
    final store = context.store, q = _q.text.trim();
    final notes = store.notes.where((n) => (_kind == null || _kind!.types.contains(n.type)) && (!_starred || n.starred) && n.matches(q)).take(200).toList();
    final threads = widget.picking || q.isEmpty || _kind != null || _starred ? const <Thread>[] : store.threads.where((t) => t.id.name.toLowerCase().contains(q.toLowerCase())).take(6).toList();
    return Scaffold(
      appBar: AppBar(
        title: TextField(
            controller: _q,
            autofocus: true,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(hintText: widget.picking ? 'Find notes to refer to' : 'Search words or #tags', border: InputBorder.none)),
        actions: [if (q.isNotEmpty) IconButton(tooltip: 'Clear', icon: const Icon(Icons.close), onPressed: () => setState(_q.clear))],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(52),
          child: SizedBox(
            height: 52,
            child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
              Padding(padding: const EdgeInsets.only(right: 8), child: FilterChip(label: const Text('Starred'), selected: _starred, onSelected: (v) => setState(() => _starred = v))),
              for (final k in _Kind.values)
                Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FilterChip(avatar: Icon(k.icon, size: 18), label: Text(k.label), selected: _kind == k, showCheckmark: false, onSelected: (v) => setState(() => _kind = v ? k : null))),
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
      body: notes.isEmpty && threads.isEmpty
          ? EmptyState(icon: Icons.search_off, title: 'Nothing found', hint: q.isEmpty ? 'No notes here yet.' : 'Try fewer words, or another filter.')
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 680),
                child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 96), children: [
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
                ]),
              ),
            ),
    );
  }
}
