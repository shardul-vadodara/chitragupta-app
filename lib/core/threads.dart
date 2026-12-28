import 'links.dart';
import 'note.dart';

/// A thread is every note filed under one project, person or event. It is
/// worked out from the notes; only its name is saved when it has none yet.
enum ThreadKind { project, person, event }

class ThreadId {
  ThreadId(this.kind, String name) : name = cleanName(name);
  final ThreadKind kind;
  final String name;

  String get key => '${kind.name}:${name.toLowerCase()}'; // as in pinned.json

  bool holds(Note n) => threadsOf(n).contains(this);

  @override
  bool operator ==(Object other) => other is ThreadId && other.key == key;
  @override
  int get hashCode => key.hashCode;
}

class Thread {
  Thread(this.id, this.notes, {this.startedAt, this.pinned = false, this.closed = false});
  final ThreadId id;
  final List<Note> notes; // newest first
  final DateTime? startedAt;
  final bool pinned;
  final bool closed; // a finished project

  DateTime get activity => notes.firstOrNull?.created ?? startedAt ?? DateTime(2000);
  int get openTasks => notes.fold(0, (n, note) => n + note.tasks.where((t) => !t.done).length);
}

/// Every thread: pinned first, then the most recently active; finished ones last.
List<Thread> buildThreads(Iterable<Note> notes,
    {Map<ThreadId, DateTime> started = const {}, Set<String> pins = const {}, Set<String> closed = const {}}) {
  final by = <ThreadId, List<Note>>{for (final id in started.keys) id: []};
  for (final n in notes) {
    if (n.archived) continue;
    for (final id in threadsOf(n)) {
      (by[id] ??= []).add(n);
    }
  }
  return [
    for (final MapEntry(key: id, value: list) in by.entries)
      Thread(id, list..sort((a, b) => b.created.compareTo(a.created)),
          startedAt: started[id], pinned: pins.contains(id.key), closed: closed.contains(id.key)),
  ]..sort((a, b) {
      if (a.closed != b.closed) return a.closed ? 1 : -1;
      if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
      return b.activity.compareTo(a.activity);
    });
}

/// Where [n] is filed. The Inbox is not a thread.
List<ThreadId> threadsOf(Note n) => [
      if (n.project case final p? when p.toLowerCase() != inboxName.toLowerCase()) ThreadId(ThreadKind.project, p),
      for (final p in n.people) ThreadId(ThreadKind.person, p),
      if (n.event case final e?) ThreadId(ThreadKind.event, e),
    ];

/// Files [n] under exactly [to]; with nothing chosen it goes to the Inbox.
void fileNote(Note n, Iterable<ThreadId> to) {
  n.project = to.where((t) => t.kind == ThreadKind.project).lastOrNull?.name;
  n.event = to.where((t) => t.kind == ThreadKind.event).lastOrNull?.name;
  n.people = [for (final t in to) if (t.kind == ThreadKind.person) t.name];
  if (to.isEmpty) n.project = inboxName;
}
