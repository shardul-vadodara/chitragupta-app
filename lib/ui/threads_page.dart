import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../core/links.dart';
import '../core/note.dart';
import '../core/threads.dart';
import '../data/store.dart';
import 'category_sheet.dart';
import 'scope.dart';
import 'sticky_board.dart';
import 'stream_page.dart';
import 'theme.dart';
import 'views.dart';

void openThread(BuildContext context, ThreadId id, {List<String> refs = const []}) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ThreadPage(id: id, refs: refs)));

void openInbox(BuildContext context, {List<String> refs = const []}) => Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => StreamPage(
        title: const Text('Inbox'), pick: (s) => s.inbox, filing: true, refs: refs, empty: const EmptyState(icon: Icons.inbox_outlined, title: 'Inbox is clear', hint: 'Your reply starts here.'))));

class ThreadPage extends StatelessWidget {
  const ThreadPage({super.key, required this.id, this.refs = const []});
  final ThreadId id;
  final List<String> refs;

  @override
  Widget build(BuildContext context) {
    final t = context.store.threadOf(id), mentions = context.store.mentionsOf(id).length;
    return StreamPage(
      thread: id,
      refs: refs,
      pick: (s) => s.threadOf(id).notes,
      title: Row(children: [
        ThreadAvatar(id: id, size: 34),
        const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(id.name, overflow: TextOverflow.ellipsis, style: context.text.titleMedium),
            Text([if (t.closed) 'Finished', '${t.notes.length} ${t.notes.length == 1 ? 'note' : 'notes'}', if (t.openTasks > 0) '${t.openTasks} open tasks'].join(' · '),
                style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant)),
          ]),
        ),
      ]),
      actions: [ThreadMenu(thread: t)],
      above: mentions == 0
          ? null
          : ListTile(
              dense: true,
              leading: const Icon(Icons.alternate_email, size: 20),
              title: Text('Mentioned in $mentions other ${mentions == 1 ? 'note' : 'notes'}'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => StreamPage(
                      title: Text('Mentions of ${id.name}', overflow: TextOverflow.ellipsis),
                      pick: (s) => s.mentionsOf(id),
                      composer: false,
                      empty: const EmptyState(icon: Icons.alternate_email, title: 'No mentions', hint: 'Type @ in a note to mention someone or something.'))))),
      empty: EmptyState(icon: threadIcon(id.kind), title: 'Start the conversation', hint: 'Notes, recordings and photos added here belong to ${id.name}.'),
    );
  }
}

class ThreadMenu extends StatelessWidget {
  const ThreadMenu({super.key, required this.thread});
  final Thread thread;
  @override
  Widget build(BuildContext context) {
    final store = context.readStore, t = thread;
    return PopupMenuButton<String>(
      tooltip: 'Thread options',
      itemBuilder: (_) => [
        PopupMenuItem(value: 'pin', child: Text(t.pinned ? 'Unpin' : 'Pin to top')),
        if (t.id.kind == ThreadKind.project) PopupMenuItem(value: 'finish', child: Text(t.closed ? 'Reopen project' : 'Mark project finished')),
      ],
      onSelected: (v) => attempt(context, 'Saving', () => v == 'pin' ? store.pin(t.id, !t.pinned) : store.finish(t.id, !t.closed)),
    );
  }
}

class ThreadAvatar extends StatelessWidget {
  const ThreadAvatar({super.key, required this.id, this.size = 44});
  final ThreadId id;
  final double size;
  @override
  Widget build(BuildContext context) {
    final (bg, fg) = threadColors(id.kind, context.colors);
    // People are round, projects and events square, so kinds differ in shape too.
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(id.kind == ThreadKind.person ? size : size * 0.28)),
      child: id.kind == ThreadKind.person
          ? Text(id.name.characters.first.toUpperCase(), style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: size * 0.4))
          : Icon(threadIcon(id.kind), color: fg, size: size * 0.5),
    );
  }
}

class ThreadsPage extends StatefulWidget {
  const ThreadsPage({super.key, required this.actions});
  final List<Widget> actions;
  @override
  State<ThreadsPage> createState() => _ThreadsPageState();
}

class _ThreadsPageState extends State<ThreadsPage> {
  ThreadKind? _kind;
  ThreadId? _open; // beside the list, on a wide window

  void _go(ThreadId id) => MediaQuery.sizeOf(context).width >= 1000 ? setState(() => _open = id) : openThread(context, id);

  Future<void> _new() async {
    final id = await showSheet<ThreadId>(context, (_) => NewThreadSheet(kind: _kind ?? ThreadKind.project));
    if (id == null || !mounted) return;
    await attempt(context, 'Creating this', () => context.readStore.startThread(id));
    if (mounted) _go(id);
  }

  Future<void> _category([OwnKind? was]) async {
    final key = await editCategory(context, was);
    if (key != null && mounted) setState(() => _kind = key.isEmpty ? null : ThreadKind(key));
  }

  void _stream(String title, List<Note> Function(Store) pick, {bool composer = false, required String hint}) => Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => StreamPage(title: Text(title), pick: pick, composer: composer, empty: EmptyState(icon: Icons.notes, title: 'Nothing here yet', hint: hint))));

  @override
  Widget build(BuildContext context) {
    final store = context.store, c = context.colors, now = DateTime.now();
    if (!ThreadKind.values.contains(_kind)) _kind = null; // deleted, perhaps on the other device
    final own = _kind == null ? null : categoryOf(_kind!);
    final list = store.threads.where((t) => _kind == null || t.id.kind == _kind).toList();
    final split = MediaQuery.sizeOf(context).width >= 1000;
    final page = Scaffold(
      appBar: AppBar(title: const Text('Threads'), actions: widget.actions),
      floatingActionButton: FloatingActionButton.extended(heroTag: 'thread', onPressed: _new, icon: const Icon(Icons.add), label: const Text('New thread')),
      body: Column(children: [
        SizedBox(
          height: 48,
          child: ChipRow(children: [
            for (final (k, name) in [(null, 'All'), (ThreadKind.project, 'Projects'), (ThreadKind.person, 'People'), (ThreadKind.event, 'Events'), for (final c in categories) (c.kind, c.label)]) ...[
              Padding(padding: const EdgeInsets.only(right: 8), child: ChoiceChip(label: Text(name), selected: _kind == k, showCheckmark: false, onSelected: (_) => setState(() => _kind = k))),
              if (own != null && own.kind == k)
                Padding(padding: const EdgeInsets.only(right: 8), child: ActionChip(avatar: const Icon(Icons.edit_outlined, size: 18), label: const Text('Edit'), tooltip: 'Edit category', onPressed: () => _category(own))),
            ],
            ActionChip(avatar: const Icon(Icons.add, size: 18), label: const Text('Category'), tooltip: 'New category', onPressed: _category),
          ]),
        ),
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(8, 4, 8, 96), children: [
            if (_kind == null) ...[
              ListTile(leading: const SizedBox(width: 44, child: Icon(Icons.all_inbox_outlined)), title: const Text('All notes'), trailing: Text('${store.notes.length}'), onTap: () => _stream('All notes', (s) => s.notes.toList(), composer: true, hint: 'Everything you save shows here by date.')),
              ListTile(leading: const SizedBox(width: 44, child: Icon(stickyIcon)), title: const Text('Sticky notes'), trailing: Text('${store.stickies.length}'), onTap: () => openBoard(context)),
              ListTile(leading: const SizedBox(width: 44, child: Icon(Icons.archive_outlined)), title: const Text('Archive'), trailing: Text('${store.allNotes.length - store.notes.length}'), onTap: () => _stream('Archive', (s) => s.allNotes.where((n) => n.archived).toList(), hint: 'Archived notes keep out of the way here.')),
              for (final v in store.views)
                ListTile(
                    leading: const SizedBox(width: 44, child: Icon(viewIcon)),
                    title: Text(v.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                    trailing: Text('${store.find(v.filter).length}'),
                    onTap: () => openView(context, v)),
              const Divider(height: 12),
            ],
            if (list.isEmpty)
              Padding(padding: const EdgeInsets.only(top: 40), child: EmptyState(icon: _kind == null ? Icons.forum_outlined : threadIcon(_kind!), title: 'No threads yet', hint: 'A thread gathers every note about one ${own?.label ?? threadWords()}.')),
            for (final t in list)
              ListTile(
                selected: split && _open == t.id,
                selectedTileColor: c.primaryContainer,
                leading: ThreadAvatar(id: t.id),
                title: Row(children: [
                  Flexible(child: Text(t.id.name, overflow: TextOverflow.ellipsis, style: context.text.titleMedium?.copyWith(decoration: t.closed ? TextDecoration.lineThrough : null))),
                  if (t.pinned) Padding(padding: const EdgeInsets.only(left: 6), child: Icon(Icons.push_pin, size: 14, color: c.onSurfaceVariant, semanticLabel: 'Pinned')),
                ]),
                subtitle: Text(t.closed ? 'Finished' : t.notes.firstOrNull?.label ?? threadWord(t.id.kind), maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                  if (t.notes.isNotEmpty) Text(dayLabel(t.activity, now) == 'Today' ? clock(t.activity) : dayLabel(t.activity, now), style: context.text.bodySmall),
                  if (t.openTasks > 0) Badge(backgroundColor: c.tertiaryContainer, textColor: c.onTertiaryContainer, label: Text('${t.openTasks}', semanticsLabel: '${t.openTasks} open tasks')),
                ]),
                onTap: () => _go(t.id),
                onLongPress: () => attempt(context, 'Saving', () => store.pin(t.id, !t.pinned)),
              ),
          ]),
        ),
      ]),
    );
    if (!split) return page;
    return Row(children: [
      SizedBox(width: 380, child: page),
      const VerticalDivider(width: 1),
      Expanded(
          child: _open == null
              ? const Scaffold(body: EmptyState(icon: Icons.forum_outlined, title: 'Choose a thread', hint: 'Its notes open here.'))
              : ThreadPage(key: ValueKey(_open!.key), id: _open!)),
    ]);
  }
}

class NewThreadSheet extends StatefulWidget {
  const NewThreadSheet({super.key, required this.kind});
  final ThreadKind kind;
  @override
  State<NewThreadSheet> createState() => _NewThreadSheetState();
}

class _NewThreadSheetState extends State<NewThreadSheet> {
  late var _kind = widget.kind;
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _done() {
    final name = cleanName(_name.text);
    if (name.isEmpty) return;
    if (_kind == ThreadKind.project && name.toLowerCase() == inboxName.toLowerCase()) return context.say('Inbox is already there. Choose another name');
    Navigator.pop(context, ThreadId(_kind, name));
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Wrap(spacing: 8, runSpacing: 4, children: [
              for (final k in ThreadKind.values)
                ChoiceChip(avatar: Icon(threadIcon(k), size: 18), label: Text(threadWord(k)), selected: _kind == k, showCheckmark: false, onSelected: (_) => setState(() => _kind = k)),
            ]),
            const SizedBox(height: 14),
            TextField(controller: _name, autofocus: true, textCapitalization: TextCapitalization.words, onSubmitted: (_) => _done(), decoration: const InputDecoration(labelText: 'Name', border: OutlineInputBorder())),
            const SizedBox(height: 14),
            FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(0, 50)), onPressed: _done, child: Text('Create ${_kind.own ? threadWord(_kind) : _kind.name}')),
          ]),
        ),
      );
}
