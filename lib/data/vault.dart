import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../core/dates.dart';
import '../core/filter.dart';
import '../core/habit.dart';
import '../core/links.dart';
import '../core/note.dart';
import '../core/template.dart';
import '../core/threads.dart';

/// What was read from one Markdown file, and when it last changed.
class FileEntry {
  const FileEntry(this.stamp, this.note, this.tags);
  final String stamp;
  final Note? note; // null: not one of our notes, but its tags still count
  final Set<String> tags;
}

/// Reads and writes the vault. Nothing here is a database: the Markdown files
/// are the only copy, and every change re-reads the file first, so an edit
/// made meanwhile in Obsidian (or brought by sync) is built on, not lost.
class Vault {
  Vault(this.root);
  final String root;

  String get home => p.join(root, 'Chitragupta');
  String get habitsDir => p.join(home, 'Habits');
  /// Obsidian's usual place, and our own for a vault that has none.
  List<String> get templateDirs => [p.join(root, 'Templates'), p.join(home, 'Templates')];
  String get habitMediaDir => p.join(habitsDir, 'media');

  // --- Scanning ---

  /// Files changed since [known] was made, and every path still there. Runs
  /// off the UI thread; unchanged files are not opened.
  Future<Map<String, FileEntry>> scan(Map<String, FileEntry> known) async {
    final stamps = {for (final e in known.entries) e.key: e.value.stamp};
    final dir = root;
    final (changed, alive) = await Isolate.run(() => _scan(dir, stamps));
    return {
      for (final path in alive) path: changed[path] ?? known[path]!,
    };
  }

  static (Map<String, FileEntry>, List<String>) _scan(String root, Map<String, String> stamps) {
    final changed = <String, FileEntry>{};
    final alive = <String>[], templates = {for (final d in Vault(root).templateDirs) p.normalize(d)};
    void walk(Directory dir) {
      final List<FileSystemEntity> all;
      try {
        all = dir.listSync(followLinks: false);
      } on FileSystemException {
        return; // a folder we may not read
      }
      final names = {for (final e in all) if (e is File) p.basename(e.path)};
      for (final e in all) {
        final name = p.basename(e.path);
        if (name.startsWith('.')) continue;
        if (e is Directory) {
          if (!templates.contains(p.normalize(e.path))) walk(e);
        } else if (e is File && name.endsWith('.md')) {
          try {
            final stem = p.basenameWithoutExtension(name);
            final ext = mediaExtensions.where((x) => names.contains('$stem.$x')).firstOrNull;
            final stat = e.statSync();
            final stamp = '${stat.modified.microsecondsSinceEpoch}|${stat.size}|$ext';
            final path = _slashes(e.path);
            if (stamps[path] != stamp) {
              final text = utf8.decode(e.readAsBytesSync(), allowMalformed: true);
              changed[path] = _entry(text, path, stamp, ext, stat.modified);
            }
            alive.add(path);
          } on FileSystemException {
            continue; // moved away by a sync while we were reading
          }
        }
      }
    }

    walk(Directory(root));
    return (changed, alive);
  }

  static String _slashes(String path) => path.replaceAll(r'\', '/');

  static FileEntry _entry(String text, String path, String stamp, String? ext, DateTime modified) {
    final note = parseNote(text, dir: p.posix.dirname(path), stem: p.posix.basenameWithoutExtension(path), fallback: modified, mediaExt: ext);
    return FileEntry(stamp, note, {...?note?.tags, ...inlineTags(text.replaceFirst(RegExp(r'^---\n[\s\S]*?\n---'), ''))});
  }

  /// Reads one note again; null if it is gone.
  Future<FileEntry?> read(String path, String? ext) async {
    final f = File(path);
    if (!await f.exists()) return null;
    final stat = await f.stat();
    final text = utf8.decode(await f.readAsBytes(), allowMalformed: true);
    return _entry(text, _slashes(path), '${stat.modified.microsecondsSinceEpoch}|${stat.size}|$ext', ext, stat.modified);
  }

  // --- Writing ---

  /// Writes beside the file and swaps it in, so a crash or a full disk never
  /// leaves half a note.
  static Future<void> _writeText(String path, String text) async {
    final f = File(path);
    await f.parent.create(recursive: true);
    final tmp = File(p.join(f.parent.path, '.${p.basename(path)}.tmp'));
    try {
      await tmp.writeAsString(text, flush: true);
      await tmp.rename(path);
    } on FileSystemException {
      // Some storage refuses to rename over a file, or the target is open elsewhere.
      await f.writeAsString(text, flush: true);
      if (await tmp.exists()) await tmp.delete();
    }
  }

  static Future<void> _moveFile(String from, String to) async {
    await Directory(p.dirname(to)).create(recursive: true);
    try {
      await File(from).rename(to);
    } on FileSystemException {
      await File(from).copy(to); // a different storage volume
      await File(from).delete();
    }
  }

  String _monthDir(String base, DateTime at) => _slashes(p.join(base, '${at.year}', two(at.month)));

  Future<String> _freeStem(String dir, String stem) async {
    final taken = <String>{};
    if (await Directory(dir).exists()) {
      await for (final e in Directory(dir).list()) {
        taken.add(p.basenameWithoutExtension(e.path).toLowerCase());
      }
    }
    var s = stem;
    for (var i = 2; taken.contains(s.toLowerCase()) || taken.contains('${s.toLowerCase()} 1'); i++) {
      s = '$stem ($i)';
    }
    return s;
  }

  /// Creates a note. [media] is a recording or video that becomes the note's
  /// own file; [attachments] are pictures and documents embedded in its body.
  /// Files are copied first and the Markdown written last, so a note never
  /// points at something missing.
  Future<Note> create({
    required NoteType type,
    required DateTime at,
    String? media,
    List<String> attachments = const [],
    void Function(Note)? fill,
  }) async {
    final dir = _monthDir(home, at);
    await Directory(dir).create(recursive: true);
    final prefix = switch (type) { NoteType.voice => 'VN', NoteType.video => 'VID', _ => 'TN' };
    final stem = await _freeStem(dir, '$prefix ${isoDate(at)} ${two(at.hour)}${two(at.minute)}${two(at.second)}');
    String? ext;
    if (media != null) {
      ext = p.extension(media).replaceFirst('.', '').toLowerCase();
      if (!mediaExtensions.contains(ext)) ext = type == NoteType.video ? 'mp4' : 'm4a';
      await File(media).copy('$dir/$stem.$ext');
    }
    final note = Note(stem: stem, dir: dir, created: at, type: type, mediaExt: ext);
    fill?.call(note);
    if (attachments.isNotEmpty) {
      final names = <String>[];
      for (final a in attachments) {
        names.add(await _attach(dir, stem, a, names.length + 1));
      }
      note.body = [note.body.trim(), for (final n in names) embed(n)].where((s) => s.isNotEmpty).join('\n\n');
    }
    await _writeText(note.path, renderNote(note));
    return (await read(note.path, ext))!.note!;
  }

  /// Obsidian shows pictures and PDFs in place; anything else is a plain link.
  static String embed(String name) =>
      [...imageExtensions, ...mediaExtensions, 'pdf'].contains(name.split('.').last.toLowerCase()) ? '![[$name]]' : '[[$name]]';

  Future<String> _attach(String dir, String stem, String file, int index) async {
    var ext = p.extension(file).replaceFirst('.', '').toLowerCase();
    if (ext.isEmpty) ext = 'bin';
    String name;
    if (imageExtensions.contains(ext)) {
      name = '$stem $index.$ext';
    } else {
      // A document keeps its own name, which says what it is.
      final base = cleanName(p.basenameWithoutExtension(file));
      final short = base.isEmpty ? '$stem $index' : (base.length > 80 ? base.substring(0, 80).trim() : base);
      name = '$short.$ext';
      for (var i = 2; await File('$dir/$name').exists(); i++) {
        name = '$short $i.$ext';
      }
    }
    await File(file).copy('$dir/$name');
    return name;
  }

  /// Adds pictures or documents to a note that exists.
  Future<List<String>> attachTo(Note n, List<String> files) async {
    final names = <String>[];
    var i = 1;
    for (final f in files) {
      while (await _pictureTaken(n, i)) {
        i++;
      }
      names.add(await _attach(n.dir, n.stem, f, i));
    }
    return names;
  }

  /// Gives [n], which has none, its own recording.
  Future<Note> addRecording(Note n, String file, Duration? length) async {
    var ext = p.extension(file).replaceFirst('.', '').toLowerCase();
    if (!mediaExtensions.contains(ext)) ext = 'm4a';
    final to = '${n.dir}/${n.stem}.$ext';
    if (await File(to).exists()) throw FileSystemException('A file of this name is already there', to);
    await File(file).copy(to);
    return update((await read(n.path, ext))?.note ?? n, (x) => x.duration = length);
  }

  Future<bool> _pictureTaken(Note n, int i) async {
    for (final x in imageExtensions) {
      if (await File('${n.dir}/${n.stem} $i.$x').exists()) return true;
    }
    return false;
  }

  /// Applies [change] to the note as it is on disk now.
  Future<Note> update(Note n, void Function(Note) change) async {
    final fresh = (await read(n.path, n.mediaExt))?.note;
    if (fresh == null) throw FileSystemException('This note was moved or deleted', n.path);
    change(fresh);
    final text = renderNote(fresh);
    if (text != fresh.raw) await _writeText(fresh.path, text);
    return (await read(n.path, n.mediaExt))!.note!;
  }

  /// The files that belong to [n]: its Markdown, its recording, and pictures
  /// or documents embedded in it that sit in the same folder. Those named
  /// after the note are certainly its own; others are left where they are.
  Future<List<String>> _filesOf(Note n) async => [
        if (n.mediaPath != null) n.mediaPath!,
        for (final name in {...n.bodyParts.images, ...n.bodyParts.files})
          if (name.startsWith(n.stem) && !name.contains('/') && await File('${n.dir}/$name').exists()) '${n.dir}/$name',
        n.path, // last: until it has moved, the note is still whole
      ];

  Future<Note> _moveTo(Note n, String dir) async {
    final files = await _filesOf(n);
    for (final f in files) {
      if (await File('$dir/${p.basename(f)}').exists()) throw FileSystemException('A file of this name is already there', dir);
    }
    for (final f in files) {
      await _moveFile(f, '$dir/${p.basename(f)}');
    }
    return (await read('$dir/${n.stem}.md', n.mediaExt))!.note!;
  }

  Future<Note> archive(Note n) async {
    final from = _slashes(p.relative(n.dir, from: root));
    final moved = await _moveTo(n, _monthDir(p.join(home, 'Archive'), n.created));
    return update(moved, (x) => x.archivedFrom = from);
  }

  Future<Note> unarchive(Note n) async {
    final back = _slashes(p.normalize(p.join(root, n.archivedFrom ?? '')));
    final ok = n.archivedFrom != null && p.isWithin(root, back) && !p.isWithin(p.join(home, 'Archive'), back);
    final moved = await _moveTo(n, ok ? back : _monthDir(home, n.created));
    return update(moved, (x) => x.archivedFrom = null);
  }

  /// Moves the note to the vault's `.trash`, as Obsidian does. Returns what
  /// was moved, for [restore].
  Future<List<(String, String)>> trash(Note n) async {
    final moves = <(String, String)>[];
    final tag = DateTime.now().millisecondsSinceEpoch;
    for (final f in await _filesOf(n)) {
      var to = p.join(root, '.trash', p.basename(f));
      if (await File(to).exists()) to = p.join(root, '.trash', '$tag ${p.basename(f)}');
      await _moveFile(f, to);
      moves.add((f, to));
    }
    return moves;
  }

  // --- Templates ---

  Future<List<Template>> templates() async {
    final out = <Template>[];
    for (final dir in templateDirs) {
      if (!await Directory(dir).exists()) continue;
      await for (final e in Directory(dir).list(recursive: true, followLinks: false)) {
        final name = p.basename(e.path);
        if (e is! File || !name.endsWith('.md') || name.startsWith('.')) continue;
        out.add(Template(p.basenameWithoutExtension(name), e.path, utf8.decode(await e.readAsBytes(), allowMalformed: true)));
      }
    }
    return out..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  Future<void> addTemplate(String name, String text) async {
    final dir = await Directory(templateDirs.first).exists() ? templateDirs.first : templateDirs.last;
    final path = p.join(dir, '${cleanName(name)}.md');
    if (await File(path).exists()) throw FileSystemException('A template of this name is already there', path);
    await _writeText(path, text);
  }

  Future<void> editTemplate(Template t, String text) async {
    if (utf8.decode(await File(t.path).readAsBytes(), allowMalformed: true) != t.text) throw FileSystemException('The file was changed elsewhere. Open it again', t.path);
    await _writeText(t.path, text);
  }

  Future<void> trashTemplate(Template t) => _moveFile(t.path, p.join(root, '.trash', '${DateTime.now().microsecondsSinceEpoch} ${p.basename(t.path)}'));

  /// Leaves a copy of the note in `.trash`, before much of it is replaced.
  Future<void> keepCopy(Note n) async {
    final to = p.join(root, '.trash', '${DateTime.now().microsecondsSinceEpoch} ${n.stem}.md');
    await Directory(p.dirname(to)).create(recursive: true);
    await File(n.path).copy(to);
  }

  /// Moves pictures and files made for [n] that it no longer shows, for
  /// [restore] to bring back.
  Future<List<(String, String)>> trashUnused(Note n, Iterable<String> names) async {
    final kept = {...n.bodyParts.images, ...n.bodyParts.files}, moves = <(String, String)>[];
    for (final name in names) {
      final f = '${n.dir}/$name';
      if (kept.contains(name) || name.contains('/') || !name.startsWith(n.stem) || !await File(f).exists()) continue;
      final to = p.join(root, '.trash', '${DateTime.now().microsecondsSinceEpoch} $name');
      await _moveFile(f, to);
      moves.add((f, to));
    }
    return moves;
  }

  Future<void> restore(List<(String, String)> moves) async {
    for (final (from, to) in moves) {
      if (!await File(from).exists()) await _moveFile(to, from);
    }
  }

  /// Where an embedded file is: beside the note, else anywhere under the
  /// app's folder. Obsidian links by name alone, wherever the file sits.
  String? findFile(Note n, String name) {
    final beside = p.normalize(p.join(n.dir, name));
    if (File(beside).existsSync()) return beside;
    final fromRoot = p.normalize(p.join(root, name));
    if (p.isWithin(root, fromRoot) && File(fromRoot).existsSync()) return fromRoot;
    return null;
  }

  // --- Lists kept beside the notes ---

  Future<Object?> _json(String name) async {
    try {
      return jsonDecode(await File(p.join(home, name)).readAsString());
    } on FileSystemException {
      return null;
    } on FormatException {
      return null;
    }
  }

  Future<void> _saveJson(String name, Object data) =>
      _writeText(p.join(home, name), const JsonEncoder.withIndent('  ').convert(data));

  /// Threads started by name, which exist before their first note.
  Future<Map<ThreadId, DateTime>> loadStarted() async => {
        if (await _json('conversations.json') case final List list)
          for (final e in list)
            if (e is Map)
              if (ThreadKind.values.where((k) => k.name == e['kind']).firstOrNull case final kind?)
                if (ThreadId(kind, '${e['name'] ?? ''}') case final id when id.name.isNotEmpty)
                  id: DateTime.tryParse('${e['at']}') ?? DateTime(2000),
      };

  /// Adds to the file rather than rewriting it, so entries of a kind this app
  /// does not use are kept.
  Future<void> addStarted(ThreadId id) async {
    final f = File(p.join(home, 'conversations.json'));
    final data = await _json('conversations.json');
    if (data is! List && await f.exists()) throw FileSystemException('conversations.json cannot be read, so it was left alone', f.path);
    final list = data is List ? data : [];
    if (list.any((e) => e is Map && e['kind'] == id.kind.name && ThreadId(id.kind, '${e['name']}') == id)) return;
    await _saveJson('conversations.json', [
      ...list,
      {'kind': id.kind.name, 'name': id.name, 'at': DateTime.now().toIso8601String()},
    ]);
  }

  Future<Set<String>> loadKeys(String file) async =>
      {if (await _json(file) case final List l) ...l.whereType<String>()};

  /// Adds or removes one key in `pinned.json` or `closed.json`.
  Future<Set<String>> setKey(String file, String key, bool on) async {
    final keys = await loadKeys(file);
    on ? keys.add(key) : keys.remove(key);
    await _saveJson(file, keys.toList()..sort());
    return keys;
  }

  static List<OwnKind> _categories(Object? data) {
    final out = <OwnKind>[];
    for (final e in data is List ? data : const []) {
      if (e is! Map) continue;
      final key = '${e['key'] ?? ''}'.trim().toLowerCase(), label = '${e['name'] ?? ''}'.trim();
      if (key.isEmpty || label.isEmpty || noteKeys.contains(key) || ThreadKind.fixed.any((k) => k.name == key) || out.any((c) => c.key == key)) continue;
      out.add(OwnKind(key, label, '${e['icon'] ?? ''}'));
    }
    return out;
  }

  Future<List<OwnKind>> loadCategories() async => _categories(await _json('thread_kinds.json'));

  /// Adds or changes [c] in `thread_kinds.json`, or takes it off the list.
  /// Entries and keys this app does not know are kept; notes are not touched.
  Future<List<OwnKind>> saveCategory(OwnKind c, {bool remove = false}) async {
    final f = File(p.join(home, 'thread_kinds.json')), data = await _json('thread_kinds.json');
    if (data is! List && await f.exists()) throw FileSystemException('thread_kinds.json cannot be read, so it was left alone', f.path);
    final list = [...?(data as List?)];
    final i = list.indexWhere((e) => e is Map && '${e['key']}'.trim().toLowerCase() == c.key);
    if (remove) {
      if (i >= 0) list.removeAt(i);
    } else {
      final made = {if (i >= 0) ...list[i] as Map, 'key': c.key, 'name': c.label, 'icon': c.icon};
      i < 0 ? list.add(made) : list[i] = made;
    }
    await _saveJson('thread_kinds.json', list);
    return _categories(list);
  }

  static List<SavedView> _views(Object? data) => [
        if (data is List)
          for (final e in data)
            if (e is Map && '${e['name'] ?? ''}'.trim().isNotEmpty) SavedView('${e['name']}'.trim(), NoteFilter.parse(e)),
      ];

  Future<List<SavedView>> loadViews() async => _views(await _json('views.json'));

  /// Changes the list in `views.json`. Entries and keys this app does not know
  /// are kept. [was] is the name being replaced; without [view] it is removed.
  Future<List<SavedView>> saveView(SavedView? view, {String? was}) async {
    final f = File(p.join(home, 'views.json')), data = await _json('views.json');
    if (data is! List && await f.exists()) throw FileSystemException('views.json cannot be read, so it was left alone', f.path);
    final list = [...?(data as List?)];
    bool named(Object? e, String? name) => name != null && e is Map && '${e['name']}'.trim().toLowerCase() == name.trim().toLowerCase();
    var i = list.indexWhere((e) => named(e, was));
    if (view == null) {
      if (i >= 0) list.removeAt(i);
    } else {
      final old = i < 0 ? const {} : list[i] as Map;
      final made = {...old, 'name': view.name, ...view.filter.toJson()}..removeWhere((_, v) => v == null);
      i < 0 ? list.add(made) : list[i] = made;
    }
    await _saveJson('views.json', list);
    return _views(list);
  }

  // --- Habits ---

  Future<List<Habit>> loadHabits() async {
    final d = Directory(habitsDir);
    if (!await d.exists()) return [];
    final out = <Habit>[];
    await for (final e in d.list(followLinks: false)) {
      if (e is! File || !e.path.endsWith('.md') || p.basename(e.path).startsWith('.')) continue;
      final text = utf8.decode(await e.readAsBytes(), allowMalformed: true);
      if (parseHabit(text, stem: p.basenameWithoutExtension(e.path)) case final h?) out.add(h);
    }
    return out;
  }

  Future<Habit> addHabit(Habit h) async {
    final base = cleanName(h.name).isEmpty ? 'Habit' : cleanName(h.name);
    var stem = base;
    for (var i = 2; await File(p.join(habitsDir, '$stem.md')).exists(); i++) {
      stem = '$base $i';
    }
    h.stem = stem;
    await _writeText(p.join(habitsDir, '$stem.md'), renderHabit(h));
    return h;
  }

  /// Applies [change] to the habit as it is on disk now.
  Future<Habit> updateHabit(String stem, void Function(Habit) change) async {
    final f = File(p.join(habitsDir, '$stem.md'));
    if (!await f.exists()) throw FileSystemException('This habit was moved or deleted', f.path);
    final h = parseHabit(utf8.decode(await f.readAsBytes(), allowMalformed: true), stem: stem);
    if (h == null) throw FileSystemException('This file is no longer a habit', f.path);
    change(h);
    await _writeText(f.path, renderHabit(h));
    return h;
  }

  /// Recordings and photos stay in `Habits/media`; only the file goes to trash.
  Future<(String, String)> trashHabit(String stem) async {
    final from = p.join(habitsDir, '$stem.md');
    var to = p.join(root, '.trash', '$stem.md');
    if (await File(to).exists()) to = p.join(root, '.trash', '${DateTime.now().millisecondsSinceEpoch} $stem.md');
    await _moveFile(from, to);
    return (from, to);
  }

  Future<String> addHabitMedia(String stem, DateTime day, String file) async {
    await Directory(habitMediaDir).create(recursive: true);
    final ext = p.extension(file).toLowerCase();
    var i = 1;
    while (await File(p.join(habitMediaDir, '$stem ${isoDate(day)} $i$ext')).exists()) {
      i++;
    }
    final name = '$stem ${isoDate(day)} $i$ext';
    await File(file).copy(p.join(habitMediaDir, name));
    return name;
  }
}
