import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/dates.dart';
import '../core/filter.dart';
import '../core/habit.dart';
import '../core/links.dart';
import '../core/meeting.dart';
import '../core/note.dart';
import '../core/reminder_plan.dart';
import '../core/sticky.dart';
import '../core/suggest.dart';
import '../core/tasks.dart';
import '../core/template.dart';
import '../core/threads.dart';
import '../services/clipper.dart';
import '../services/native.dart';
import '../services/reminders.dart';
import '../services/sarvam.dart';
import '../services/settings.dart';
import '../services/speech.dart';
import '../services/updater.dart';
import 'vault.dart';

String bundleTitle(DateTime day) => 'Day plan · ${day.day} ${months[day.month - 1]} ${day.year}';

/// What the app knows, and everything it can do to the vault. The screens
/// read from here and call it; none of them touch files.
class Store extends ChangeNotifier {
  Store({required this.settings, required this.notifier, required this.clipper, this.updater, this.speech, Sarvam Function(Settings)? sarvam})
      : _sarvam = sarvam ?? ((s) => Sarvam(apiKey: s.sarvamKey, language: s.language));

  final Settings settings;
  final Notifier notifier;
  final Clipper clipper;
  final Updater? updater; // none in tests, nor when run without a screen
  final Speech? speech;
  final Sarvam Function(Settings) _sarvam;

  Vault? vault;
  bool loaded = false;
  String? error;
  List<Habit> habits = [];

  var _files = <String, FileEntry>{};
  var _started = <ThreadId, DateTime>{};
  var _pins = <String>{};
  var _closed = <String>{};
  List<SavedView> views = [];

  /// Clips of which only a summary could be read: the title it gave, by stem.
  final thin = <String, String>{};

  /// What is happening to a note in the background, by stem; an error stays
  /// until it is tried again.
  final work = <String, ({String text, bool failed})>{};

  // --- Derived, worked out once per change ---

  List<Note>? _notes;
  List<Thread>? _threads;
  Map<String, Note>? _byStem;
  Map<String, List<Note>>? _replies;
  Map<String, List<Note>>? _mentions;
  List<String>? _tags;

  /// Every note, newest first, archived ones included.
  List<Note> get allNotes => _notes ??= [for (final f in _files.values) ?f.note]..sort((a, b) {
      final c = b.created.compareTo(a.created);
      return c != 0 ? c : b.stem.compareTo(a.stem);
    });
  Iterable<Note> get notes => allNotes.where((n) => !n.archived);
  List<Note> get inbox => notes.where((n) => n.isInbox && n.sticky == null).toList();

  /// Goals and renewals on the board, the most pressing first.
  List<Note> get stickies {
    final now = DateTime.now();
    return [for (final n in notes) if (n.sticky case final s? when s.done == null) n]..sort((a, b) {
        final c = Sticky.order(a.sticky!, b.sticky!, now);
        return c != 0 ? c : b.created.compareTo(a.created);
      });
  }

  /// Those finished, the latest first.
  List<Note> get stickiesDone => [for (final n in notes) if (n.sticky?.done != null) n]..sort((a, b) => b.sticky!.done!.compareTo(a.sticky!.done!));
  List<Thread> get threads => _threads ??= buildThreads(notes, started: _started, pins: _pins, closed: _closed);
  Note? byStem(String stem) => (_byStem ??= {for (final n in allNotes.reversed) n.stem.toLowerCase(): n})[stem.toLowerCase()];

  /// Notes that refer to [n], oldest first.
  List<Note> repliesTo(Note n) {
    if (_replies == null) {
      _replies = {};
      for (final x in notes) {
        for (final r in x.refs) {
          (_replies![r.toLowerCase()] ??= []).insert(0, x);
        }
      }
    }
    return _replies![n.stem.toLowerCase()] ?? const [];
  }

  List<Note> _mentioning(String name) {
    if (_mentions == null) {
      _mentions = {};
      for (final x in notes) {
        for (final m in x.mentions) {
          (_mentions![m] ??= []).add(x);
        }
      }
    }
    return _mentions![name.toLowerCase()] ?? const [];
  }

  /// Notes whose words mention [id] but are filed elsewhere, newest first.
  List<Note> mentionsOf(ThreadId id) => [for (final n in _mentioning(id.name)) if (!id.holds(n)) n];

  /// Notes whose words mention [n], other than its replies, newest first.
  List<Note> mentionsOfNote(Note n) => [for (final x in _mentioning(n.stem)) if (x != n && !x.refs.any((r) => r.toLowerCase() == n.stem.toLowerCase())) x];

  /// What a link in running text leads to: a note, or a thread that exists.
  ({Note? note, ThreadId? thread}) follow(String target) {
    if (byStem(target) case final n?) return (note: n, thread: null);
    final name = ThreadId(ThreadKind.person, target).name.toLowerCase();
    return (note: null, thread: threads.map((t) => t.id).where((t) => t.name.toLowerCase() == name).firstOrNull);
  }

  /// Every tag in the vault, most used first.
  List<String> get tags {
    if (_tags != null) return _tags!;
    final count = <String, int>{};
    for (final f in _files.values) {
      for (final t in f.tags) {
        count[t] = (count[t] ?? 0) + 1;
      }
    }
    return _tags = count.keys.toList()
      ..sort((a, b) {
        final c = count[b]!.compareTo(count[a]!);
        return c != 0 ? c : a.toLowerCase().compareTo(b.toLowerCase());
      });
  }

  /// Notes that [f] lets through, newest first.
  List<Note> find(NoteFilter f) {
    final now = DateTime.now();
    return notes.where((n) => f.matches(n, now)).toList();
  }

  Thread threadOf(ThreadId id) => threads.where((t) => t.id == id).firstOrNull ?? Thread(id, []);

  void _changed() {
    _notes = _threads = _tags = null;
    _byStem = null;
    _replies = _mentions = null;
    notifyListeners();
    _remind();
  }

  Timer? _remindSoon;
  void _remind() {
    _remindSoon?.cancel();
    _remindSoon = Timer(const Duration(milliseconds: 400), () => notifier.sync(pendingReminders(notes, habits, DateTime.now())));
  }

  @override
  void dispose() {
    _remindSoon?.cancel();
    super.dispose();
  }

  // Changes to the vault run one after another, so two never cross.
  Future<void> _queue = Future.value();
  Future<T> _inTurn<T>(Future<T> Function() f) {
    final r = _queue.then((_) => f());
    _queue = r.then((_) {}, onError: (_) {});
    return r;
  }

  /// Resolves once every change asked for so far is on disk.
  Future<void> written() => _queue;

  // --- Loading ---

  Future<void> open(String root) async {
    settings.vault = root;
    vault = Vault(root);
    _files = {};
    loaded = false;
    notifyListeners();
    await refresh();
  }

  Future<void> close() async {
    settings.vault = null;
    vault = null;
    loaded = false;
    _files = {};
    habits = [];
    views = [];
    categories = const [];
    _changed();
  }

  /// Picks up what changed on disk since last time.
  Future<void> refresh() => _inTurn(() async {
        final v = vault;
        if (v == null) return;
        await settings.reload();
        _suggestions = null;
        try {
          if (!await Directory(v.root).exists()) throw FileSystemException('The folder is not there', v.root);
          final files = await v.scan(_files);
          final list = await v.loadHabits();
          categories = await v.loadCategories(); // first: threads are read by them
          _started = await v.loadStarted();
          _pins = await v.loadKeys('pinned.json');
          _closed = await v.loadKeys('closed.json');
          views = await v.loadViews();
          _files = files;
          habits = _sortHabits(list);
          error = null;
        } on FileSystemException catch (e) {
          error = '${e.message}${e.path == null ? '' : ': ${e.path}'}';
        }
        loaded = true;
        _changed();
      });

  static List<Habit> _sortHabits(List<Habit> h) => h
    ..sort((a, b) {
      final c = (a.order ?? 1 << 20).compareTo(b.order ?? 1 << 20);
      if (c != 0) return c;
      final t = (a.remind ?? 1 << 20).compareTo(b.remind ?? 1 << 20);
      return t != 0 ? t : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });

  void _put(Note n) => _files[n.path] = FileEntry('', n, {...n.tags, ...inlineTags(n.body)});

  // --- Capturing ---

  Future<Note> _create(NoteType type,
      {DateTime? at, String? media, List<String> attachments = const [], List<ThreadId> to = const [], List<String> refs = const [], required void Function(Note) fill}) {
    return _inTurn(() async {
      final n = await vault!.create(
          type: type,
          at: at ?? DateTime.now(),
          media: media,
          attachments: attachments,
          fill: (n) {
            fileNote(n, to);
            n.refs = refs;
            fill(n);
          });
      _put(n);
      _changed();
      return n;
    });
  }

  /// Text becomes a note; text holding a link also gets that page clipped.
  Future<Note> addText(String text, {String subject = '', List<ThreadId> to = const [], List<String> refs = const []}) async {
    final body = text.trim(), url = firstUrl(body);
    final n = await _create(url == null ? NoteType.text : NoteType.clip, to: to, refs: refs, fill: (n) {
      n.body = body;
      n.tags = inlineTags(body.replaceAll(RegExp(r'https?://\S+'), '')).toList();
      if (url != null) {
        n.source = '$url';
        n.site = Clipper.siteName(url);
        n.title = subject.trim();
      }
    });
    if (url != null) unawaited(clip(n));
    return n;
  }

  /// A note begun from [t]. Outside a thread, it goes where the template says.
  Future<Note> addFromTemplate(Template t, {List<ThreadId> to = const [], List<String> refs = const []}) =>
      _create(NoteType.text, to: to.isEmpty ? t.threads : to, refs: refs, fill: t.fill);

  Future<Note> addVoice(String path, {Duration? length, DateTime? at, String caption = '', List<ThreadId> to = const [], List<String> refs = const []}) async {
    length ??= await Native.duration(path);
    final n = await _create(NoteType.voice, at: at, media: path, to: to, refs: refs, fill: (n) {
      n.duration = length;
      n.body = caption.trim();
    });
    if (settings.autoTranscribe && canTranscribe) unawaited(transcribe(n));
    return n;
  }

  /// A meeting or call to come. It is a note, so what is written or recorded
  /// there stays with it.
  Future<Note> addMeeting(Meeting m, {String title = '', List<String> people = const [], List<ThreadId> to = const []}) =>
      _create(NoteType.text, to: {...to, for (final p in people) ThreadId(ThreadKind.person, p)}.toList(), fill: (n) {
        n.title = title.trim().isEmpty ? meetingTitle(m, people) : title.trim();
        n.meeting = m;
      });

  Future<Note> addSticky(Sticky s, {required String title, String text = '', List<String> steps = const [], List<ThreadId> to = const []}) => _create(NoteType.text, to: to, fill: (n) {
        n.title = title.trim();
        n.body = text.trim();
        n.tasks = [for (final t in steps) Task(t)];
        n.sticky = s;
      });

  /// Renewed, or reached. What comes back starts again with its steps to do.
  Future<Note> finishSticky(Note n) => update(n, (x) {
        x.sticky = x.sticky?.finish(DateTime.now());
        if (x.sticky?.done == null) {
          for (final t in x.tasks) {
            if (t.repeat == null) t.done = false;
          }
        }
      });

  static String meetingTitle(Meeting m, List<String> people) => people.isEmpty ? m.word : '${m.word} with ${people.join(', ')}';

  /// Meetings on [day], and with [day] today those of it still to come or on.
  List<Note> meetingsOn(DateTime day) => [
        for (final n in notes)
          if (n.meeting case final m? when dateOnly(m.at) == dateOnly(day)) n,
      ]..sort((a, b) => a.meeting!.at.compareTo(b.meeting!.at));

  /// Puts a recording in [n] itself. A second one becomes an answer to it.
  Future<Note> recordInto(Note n, String path, {Duration? length}) async {
    final now = byStem(n.stem) ?? n;
    if (now.hasMedia) return addVoice(path, length: length, to: threadsOf(now), refs: [now.stem]);
    length ??= await Native.duration(path);
    final done = await _inTurn(() async {
      final x = await vault!.addRecording(now, path, length);
      _put(x);
      _changed();
      return x;
    });
    if (settings.autoTranscribe && canTranscribe) unawaited(transcribe(done));
    return done;
  }

  /// Files what the widget recorded. Each waiting copy goes only once its note
  /// is in the vault; one that fails stays for the next time.
  Future<List<Note>> takeRecordings() {
    // One at a time: opening the app asks from more than one place.
    final mine = _recordings.then((_) => _takeRecordings());
    _recordings = mine.then((_) {}, onError: (_) {});
    return mine;
  }

  Future<void> _recordings = Future.value();

  Future<List<Note>> _takeRecordings() async {
    final out = <Note>[];
    for (final r in await Native.takeRecordings()) {
      out.add(await addVoice(r.path, length: r.length, at: r.at));
      await Native.filed(r.path);
    }
    return out;
  }

  /// Resolves when nothing is being transcribed or clipped any more.
  Future<void> settled() async {
    while (work.values.any((w) => !w.failed)) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
  }

  Future<Note> addVideo(String path, {String caption = '', List<ThreadId> to = const [], List<String> refs = const []}) async {
    final length = await Native.duration(path);
    return _create(NoteType.video, media: path, to: to, refs: refs, fill: (n) {
      n.duration = length;
      n.body = caption.trim();
      n.tags = inlineTags(caption).toList();
    });
  }

  /// Pictures or documents, with a caption.
  Future<Note> addFiles(List<String> paths, {String caption = '', List<ThreadId> to = const [], List<String> refs = const []}) => _create(
      paths.every((f) => imageExtensions.contains(extensionOf(f))) ? NoteType.photo : NoteType.document,
      attachments: paths,
      to: to,
      refs: refs,
      fill: (n) {
        n.body = caption.trim();
        n.tags = inlineTags(caption).toList();
      });

  static String extensionOf(String path) => path.contains('.') ? path.split('.').last.toLowerCase() : '';

  /// Files of any mix, as WhatsApp sends them: pictures together in one note,
  /// each video and recording in its own. The caption goes on the first.
  Future<List<Note>> addMedia(List<String> paths, {String caption = '', List<ThreadId> to = const [], List<String> refs = const []}) async {
    final images = <String>[], videos = <String>[], audio = <String>[], files = <String>[];
    for (final f in paths) {
      final e = extensionOf(f);
      (imageExtensions.contains(e) ? images : videoExtensions.contains(e) ? videos : mediaExtensions.contains(e) ? audio : files).add(f);
    }
    final out = <Note>[];
    String once() => out.isEmpty ? caption : '';
    if (images.isNotEmpty) out.add(await addFiles(images, caption: once(), to: to, refs: refs));
    for (final v in videos) {
      out.add(await addVideo(v, caption: once(), to: to, refs: refs));
    }
    for (final a in audio) {
      out.add(await addVoice(a, caption: once(), to: to, refs: refs));
    }
    if (files.isNotEmpty) out.add(await addFiles(files, caption: once(), to: to, refs: refs));
    return out;
  }

  /// How many notes wait to be filed. Today's tasks and meetings to come are
  /// not counted: they sit in the Inbox for now, and need nothing done.
  int get toFile {
    final today = bundle(DateTime.now())?.stem;
    return inbox.where((n) => n.stem != today && !(n.meeting?.end.isAfter(DateTime.now()) ?? false)).length;
  }

  /// Today's bundle, or [day]'s: one checklist a day, shared with the older app.
  Note? bundle(DateTime day) {
    final title = bundleTitle(day);
    return notes.where((n) => n.type == NoteType.todo && n.title == title).firstOrNull;
  }

  Future<void> addTasks(DateTime day, List<String> texts) async {
    if (texts.isEmpty) return;
    final existing = bundle(day);
    if (existing != null) {
      await update(existing, (n) => n.tasks = [...n.tasks, for (final t in texts) Task(t)]);
      return;
    }
    final now = DateTime.now();
    await _create(NoteType.todo, at: DateTime(day.year, day.month, day.day, now.hour, now.minute, now.second), fill: (n) {
      n.title = bundleTitle(day);
      n.tasks = [for (final t in texts) Task(t)];
    });
  }

  /// Checklist of its own, in a thread.
  Future<Note> addChecklist(String title, List<String> texts, {List<ThreadId> to = const [], List<String> refs = const []}) =>
      _create(NoteType.todo, to: to, refs: refs, fill: (n) {
        n.title = title.trim();
        n.tasks = [for (final t in texts) Task(t)];
      });

  /// Unfinished tasks of earlier bundles, newest first, back to a fortnight.
  List<(Note, Task)> leftOver(DateTime today) => [
        for (var i = 1; i <= 14; i++)
          if (bundle(addDays(today, -i)) case final b?)
            for (final t in b.tasks)
              if (!t.done && t.due == null) (b, t),
      ];

  /// Moves what is left over into today's bundle. Added before removed: if it
  /// stops half way a task may show twice, but none is lost.
  Future<void> carryOver(DateTime today) async {
    final left = leftOver(today);
    await addTasks(today, [for (final (_, t) in left) t.text]);
    for (final b in {for (final (b, _) in left) b}) {
      final gone = {for (final (x, t) in left) if (x == b) t.text};
      await update(b, (n) => n.tasks = [...n.tasks.where((t) => t.done || t.due != null || !gone.contains(t.text))]);
    }
  }

  // --- Changing ---

  Future<Note> update(Note n, void Function(Note) change) => _inTurn(() async {
        final fresh = await vault!.update(n, change);
        _put(fresh);
        _changed();
        return fresh;
      });

  Future<void> updateAll(Iterable<Note> list, void Function(Note) change) async {
    for (final n in list.toList()) {
      await update(n, change);
    }
  }

  /// Sets one task, found by its text in case the file changed meanwhile.
  Future<void> updateTask(Note n, Task task, void Function(Task) change) => update(n, (x) {
        final t = x.tasks.where((t) => t.id == task.id).firstOrNull ?? x.tasks.where((t) => t.text == task.text).firstOrNull;
        if (t != null) change(t);
      });

  /// Ticks a task or takes the tick away; one that repeats leaves its next turn.
  Future<void> tickTask(Note n, Task task, bool done) => update(n, (x) {
        final t = x.tasks.where((t) => t.id == task.id).firstOrNull ?? x.tasks.where((t) => t.text == task.text).firstOrNull;
        if (t != null) x.tasks = tick(x.tasks, t, done, DateTime.now());
      });

  /// Done with this reminder: one that repeats moves on to its next time.
  Future<void> doneReminder(Note n) => update(n, (x) {
        final at = x.reminder;
        x.reminder = at == null ? null : x.repeat?.next(at, DateTime.now());
      });

  Future<void> archive(Iterable<Note> list, {bool on = true}) async {
    for (final n in list.toList()) {
      await _inTurn(() async {
        final moved = on ? await vault!.archive(n) : await vault!.unarchive(n);
        _files.remove(n.path);
        _put(moved);
        _changed();
      });
    }
  }

  /// Moves notes to the vault's trash; the result undoes it.
  Future<Future<void> Function()> trash(Iterable<Note> list) async {
    final moves = <(String, String)>[], gone = list.toList();
    for (final n in gone) {
      await _inTurn(() async {
        moves.addAll(await vault!.trash(n));
        _files.remove(n.path);
        _changed();
      });
    }
    return () => _inTurn(() async {
          await vault!.restore(moves);
          gone.forEach(_put);
          _changed();
        });
  }

  Future<void> attach(Note n, List<String> files) => _inTurn(() async {
        final names = await vault!.attachTo(n, files);
        _put(await vault!.update(n, (x) => x.body = [x.body.trim(), for (final f in names) Vault.embed(f)].where((s) => s.isNotEmpty).join('\n\n')));
        _changed();
      });

  // --- Threads ---

  Future<void> startThread(ThreadId id) => _inTurn(() async {
        await vault!.addStarted(id);
        _started[id] = DateTime.now();
        _changed();
      });

  /// Adds a category, or changes the name and icon of one there is.
  Future<void> saveCategory(OwnKind c) => _inTurn(() async {
        categories = await vault!.saveCategory(c);
        _started = await vault!.loadStarted();
        _changed();
      });

  /// Takes a category off the list. Notes keep what they say, so making it
  /// again brings everything back.
  Future<void> removeCategory(OwnKind c) => _inTurn(() async {
        categories = await vault!.saveCategory(c, remove: true);
        _started = await vault!.loadStarted();
        _changed();
      });

  Future<void> pin(ThreadId id, bool on) => _inTurn(() async {
        _pins = await vault!.setKey('pinned.json', id.key, on);
        _changed();
      });

  /// Marks a project finished: it stays, below the ones still going.
  Future<void> finish(ThreadId id, bool on) => _inTurn(() async {
        _closed = await vault!.setKey('closed.json', id.key, on);
        _changed();
      });

  /// Keeps [view], in place of the one named [was] if given.
  Future<void> saveView(SavedView view, {String? was}) => _inTurn(() async {
        views = await vault!.saveView(view, was: was);
        _changed();
      });

  Future<void> removeView(SavedView view) => _inTurn(() async {
        views = await vault!.saveView(null, was: view.name);
        _changed();
      });

  // --- Background work ---

  void _work(Note n, String? text, {bool failed = false}) {
    text == null ? work.remove(n.stem) : work[n.stem] = (text: text, failed: failed);
    notifyListeners();
  }

  /// Reads the page a clip points at into the note. The link itself is
  /// already saved, so nothing is lost if this fails. The result undoes it.
  Future<Future<void> Function()?> clip(Note n) async {
    final url = Uri.tryParse(n.source ?? '');
    if (url == null || work[n.stem]?.failed == false) return null;
    _work(n, 'Reading the page…');
    try {
      final c = await clipper.clip(url);
      if (c.title.isEmpty && c.markdown.isEmpty) {
        _work(n, 'No preview available. The link is saved', failed: true);
        return null;
      }
      // Reading again must not swap a whole article for a summary.
      final had = byStem(n.stem) ?? n;
      if (c.thin && had.clipNote != null && plainLinks(had.bodyParts.text).length > c.excerpt.length + had.clipNote!.length + 280) {
        await _drop(c);
        _work(n, 'Only a summary could be read now, so the note is unchanged', failed: true);
        return null;
      }
      final undo = await _fill(n, c);
      c.thin ? thin[n.stem] = c.title : thin.remove(n.stem);
      _work(n, null);
      return undo;
    } catch (e) {
      debugPrint('Clip: $e');
      _work(n, 'The page could not be read. The link is saved', failed: true);
      return null;
    }
  }

  /// Puts a page open in the app's browser, or the part of it chosen, into
  /// the note in place of what was read before. The result undoes it.
  Future<Future<void> Function()> clipOpen(Note n, String page, Uri url, {String? selection}) async {
    final c = await clipper.read(page, url, selection: selection);
    if (c.markdown.isEmpty) {
      await _drop(c);
      throw const FormatException('there is no text here to save');
    }
    final undo = await _fill(n, c);
    c.thin ? thin[n.stem] = c.title : thin.remove(n.stem);
    _work(n, null);
    return undo;
  }

  static Future<void> _drop(Clip c) async {
    for (final f in c.images) {
      await File(f).delete().then((_) {}, onError: (_) {});
    }
  }

  Future<Future<void> Function()> _fill(Note n, Clip c) async {
    try {
      return await _inTurn(() async {
        final now = byStem(n.stem) ?? n, moves = <(String, String)>[];
        // Something may have been written into the page since it was read in.
        if (now.clipNote != null) await vault!.keepCopy(now);
        final names = await vault!.attachTo(now, c.images);
        final text = c.markdown.replaceAllMapped(RegExp(r'⟦img:(\d+)⟧'), (m) => Vault.embed(names[int.parse(m[1]!)]));
        late Note before;
        var pictures = <String>[];
        final after = await vault!.update(now, (x) {
          before = Note(stem: x.stem, dir: x.dir, created: x.created, type: x.type, title: x.title, body: x.body, source: x.source, site: x.site, author: x.author, clipNote: x.clipNote);
          pictures = [...x.bodyParts.images];
          final said = _saidWith(x);
          // A summary may carry the title of a sign-in page.
          if (x.title.isEmpty || x.title == x.source || (c.title.isNotEmpty && x.title == thin[x.stem])) x.title = c.title;
          if (c.site.isNotEmpty) x.site = c.site;
          if (c.author.isNotEmpty) x.author = c.author;
          x.source = '${c.url}';
          x.clipNote = said;
          x.body = [said, text].where((s) => s.isNotEmpty).join('\n\n');
        });
        moves.addAll(await vault!.trashUnused(after, pictures));
        _put(after);
        _changed();
        return () => _inTurn(() async {
              await vault!.restore(moves);
              final back = await vault!.update(byStem(n.stem) ?? after, (x) => x
                ..title = before.title
                ..body = before.body
                ..source = before.source
                ..site = before.site
                ..author = before.author
                ..clipNote = before.clipNote);
              await vault!.trashUnused(back, names);
              _put(back);
              _changed();
            });
      });
    } finally {
      await _drop(c);
    }
  }

  /// What was written with the link, which stays above the page. A bare link
  /// need not be repeated, as it is kept as the source.
  static String _saidWith(Note x) {
    final body = x.body.trim();
    if (x.clipNote case final said?) return body.startsWith(said.trim()) ? said.trim() : '';
    if (body == x.source || body == '${firstUrl(body)}') return '';
    // Read in by an earlier version, which left no mark: a page took the bare link's place.
    if (x.title.isNotEmpty && !body.contains('${x.source}')) return '';
    return body;
  }

  /// Recordings stay on this device. Some old phones cannot do it.
  bool get onDevice => settings.onDevice && (speech?.available ?? false);

  /// Set up, one way or the other.
  bool get canTranscribe => onDevice ? speech!.has(settings.speechLanguage) : settings.sarvamKey.isNotEmpty;

  /// Writes down what [n] says: as chosen in Settings, or [by] `sarvam` or a
  /// language on this device. What was written before is kept in `.trash`.
  Future<void> transcribe(Note n, {String? by}) async {
    final language = by == null ? (onDevice ? settings.speechLanguage ?? '' : null) : (by == 'sarvam' ? null : by);
    if (n.mediaPath == null || (n.excludeFromAi && language == null) || work[n.stem]?.failed == false) return;
    settings.waiting = settings.waiting..add(n.stem);
    _work(n, 'Transcribing…');
    try {
      final text = language == null
          ? await _sarvam(settings).transcribe(File(n.mediaPath!), length: n.duration)
          : await speech!.transcribe(n.mediaPath!, language, heard: (x) {
              if (x > 0 && work[n.stem]?.failed == false) _work(n, 'Transcribing… ${(x * 100).round()}%');
            });
      if (text.isEmpty) {
        _work(n, 'No speech was heard', failed: true);
      } else {
        // By now it may have been filed, archived or edited.
        final now = byStem(n.stem) ?? n;
        if (now.transcript.isNotEmpty) await vault!.keepCopy(now);
        final said = await update(now, (x) => x.transcript = text);
        _work(n, null);
        if (settings.suggestTasks && settings.sarvamKey.isNotEmpty) {
          try {
            await suggest(said);
          } catch (e) {
            debugPrint('Suggest: $e'); // the transcript is what was asked for
          }
        }
      }
      settings.waiting = settings.waiting..remove(n.stem);
    } catch (e) {
      debugPrint('Transcribe: $e');
      _work(n, e is TranscribeException ? e.message : 'Could not transcribe. Try again', failed: true);
    }
  }

  /// Tasks heard in [n] that were neither added nor dismissed.
  List<Suggestion> suggestionsFor(Note n) => (_suggestions ??= settings.suggestions)[n.stem] ?? const [];
  Map<String, List<Suggestion>>? _suggestions;

  void _suggest(String stem, List<Suggestion> list) {
    final all = settings.suggestions..remove(stem);
    if (list.isNotEmpty) all[stem] = list;
    settings.suggestions = all;
    _suggestions = all;
    notifyListeners();
  }

  /// Asks Sarvam which tasks the words of [n] speak of. Returns how many are
  /// new; nothing is added to the note until each is agreed to.
  Future<int> suggest(Note n) async {
    if (n.excludeFromAi || work[n.stem]?.failed == false) return 0;
    final words = [plainLinks(n.bodyParts.text), n.transcript].where((s) => s.trim().isNotEmpty).join('\n\n');
    if (words.isEmpty) return 0;
    _work(n, 'Looking for tasks…');
    try {
      final found = await _sarvam(settings).tasksIn(words, said: n.created, now: DateTime.now());
      final have = {for (final t in (byStem(n.stem) ?? n).tasks) t.text.toLowerCase()};
      final fresh = [for (final s in found) if (!have.contains(s.text.toLowerCase())) s];
      _suggest(n.stem, fresh);
      return fresh.length;
    } finally {
      _work(n, null);
    }
  }

  Future<void> takeSuggestions(Note n, List<Suggestion> list) async {
    await update(n, (x) => x.tasks = [...x.tasks, for (final s in list) Task(s.text, due: s.due)]);
    dropSuggestions(n, list);
  }

  void dropSuggestions(Note n, List<Suggestion> list) => _suggest(n.stem, [...suggestionsFor(n).where((s) => !list.contains(s))]);

  /// Tries again what was left waiting by a lost connection or a closed app.
  Future<void> resumeWaiting() async {
    if (!settings.autoTranscribe || !canTranscribe) return;
    for (final stem in settings.waiting) {
      final n = byStem(stem);
      if (n == null || n.transcript.isNotEmpty) {
        settings.waiting = settings.waiting..remove(stem);
      } else if (work[stem] == null) {
        await transcribe(n);
        // Without a connection the rest would fail too. Here, each has its own reason.
        if ((work[stem]?.failed ?? false) && !onDevice) return;
      }
    }
  }

  // --- Habits ---

  Future<void> addHabit(Habit h) => _inTurn(() async {
        h.order ??= habits.fold<int>(-1, (m, x) => (x.order ?? -1) > m ? x.order! : m) + 1;
        habits = _sortHabits([...habits, await vault!.addHabit(h)]);
        _changed();
      });

  Future<void> updateHabit(Habit h, void Function(Habit) change) => _inTurn(() async {
        final fresh = await vault!.updateHabit(h.stem!, change);
        habits = _sortHabits([for (final x in habits) x.stem == h.stem ? fresh : x]);
        _changed();
      });

  Future<Future<void> Function()> trashHabit(Habit h) => _inTurn(() async {
        final move = await vault!.trashHabit(h.stem!);
        habits = [...habits.where((x) => x.stem != h.stem)];
        _changed();
        return () => _inTurn(() async {
              await vault!.restore([move]);
              habits = _sortHabits([...habits, h]);
              _changed();
            });
      });

  UnmodifiableMapView<ThreadId, DateTime> get started => UnmodifiableMapView(_started);
}
