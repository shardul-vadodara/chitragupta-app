import 'links.dart';
import 'note.dart';

/// What a thread is: a project, a person, an event, or one of the user's own
/// [categories]. [name] is how files refer to it; for a category it is also
/// the note's property.
class ThreadKind {
  const ThreadKind(this.name);
  final String name;

  static const project = ThreadKind('project'), person = ThreadKind('person'), event = ThreadKind('event');
  static const fixed = [project, person, event];
  static List<ThreadKind> get values => [...fixed, for (final c in categories) c.kind];

  bool get own => !fixed.contains(this);

  /// A note has one project and one event, and any number of the rest.
  bool get single => this == project || this == event;

  @override
  bool operator ==(Object other) => other is ThreadKind && other.name == name;
  @override
  int get hashCode => name.hashCode;
}

/// A kind of thread the user made. Renaming changes [label] alone: the
/// property in the notes stays [key].
class OwnKind {
  const OwnKind(this.key, this.label, [this.icon = '']);
  final String key, label, icon;
  ThreadKind get kind => ThreadKind(key);
}

/// The user's own, as last read from the vault. Kept here by the store, since
/// where a note is filed cannot be told without them.
List<OwnKind> categories = const [];

OwnKind? categoryOf(ThreadKind k) => categories.where((c) => c.key == k.name).firstOrNull;

/// The property for a category called [label], unlike any other. Empty when
/// nothing in the name can be one.
String categoryKey(String label) {
  final base = label
      .toLowerCase()
      .trim()
      .replaceAll(RegExp(r'\s+'), '_')
      .replaceAll(RegExp(r'[^\p{L}\p{M}\p{N}_\u200c\u200d]', unicode: true), '')
      .replaceFirst(RegExp(r'^[^\p{L}\p{N}]+', unicode: true), '');
  if (!RegExp(r'\p{L}', unicode: true).hasMatch(base)) return '';
  var key = noteKeys.contains(base) ? '${base}_category' : base;
  for (var i = 2; categories.any((c) => c.key == key); i++) {
    key = '${base}_$i';
  }
  return key;
}

/// Names a new category may not have, in lower case.
Set<String> takenCategories({OwnKind? except}) => {
      for (final w in const ['project', 'person', 'event', 'people', 'all', 'inbox']) ...[w, '${w}s'],
      for (final c in categories) if (c.key != except?.key) c.label.toLowerCase(),
    };

/// A thread is every note filed under one project, person, event or the like.
/// It is worked out from the notes; only its name is saved when it has none yet.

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
      for (final c in categories)
        for (final x in n.others[c.key] ?? const <String>[]) ThreadId(c.kind, x),
    ];

/// Files [n] under exactly [to]; with nothing chosen it goes to the Inbox.
void fileNote(Note n, Iterable<ThreadId> to) {
  n.project = to.where((t) => t.kind == ThreadKind.project).lastOrNull?.name;
  n.event = to.where((t) => t.kind == ThreadKind.event).lastOrNull?.name;
  n.people = [for (final t in to) if (t.kind == ThreadKind.person) t.name];
  final own = {for (final c in categories) c.key: <String>[]};
  for (final t in to) {
    if (t.kind.own) (own[t.kind.name] ??= []).add(t.name);
  }
  n.others = {...n.others, ...own}..removeWhere((_, names) => names.isEmpty);
  if (to.isEmpty) n.project = inboxName;
}
