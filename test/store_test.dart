import 'dart:convert';
import 'dart:io';

import 'package:http/testing.dart';
import 'package:crypto/crypto.dart';
import 'package:chitragupta/services/sarvam.dart';
import 'package:chitragupta/services/speech.dart';
import 'package:chitragupta/services/updater.dart';
import 'package:chitragupta/core/repeat.dart';
import 'package:chitragupta/core/meeting.dart';
import 'package:chitragupta/core/dates.dart';
import 'package:chitragupta/core/filter.dart';
import 'package:chitragupta/core/habit.dart';
import 'package:chitragupta/core/note.dart';
import 'package:chitragupta/core/starters.dart';
import 'package:chitragupta/core/sticky.dart';
import 'package:chitragupta/core/template.dart';
import 'package:chitragupta/core/threads.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'support/harness.dart';

final ravi = ThreadId(ThreadKind.person, 'Ravi'), web = ThreadId(ThreadKind.project, 'Web');

Future<void> settle(Harness h, String stem) async {
  for (var i = 0; i < 200 && h.store.work[stem]?.failed == false; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('text lands in the Inbox and leaves it when filed', () async {
    final h = await Harness.start();
    final n = await h.store.addText('Call the printer #work');
    expect(h.store.inbox.single.stem, n.stem);
    expect(n.tags, ['work']);
    await h.store.update(n, (x) => fileNote(x, [ravi]));
    expect(h.store.inbox, isEmpty);
    expect(h.store.threadOf(ravi).notes.single.body, 'Call the printer #work');
    await h.store.refresh();
    expect(h.store.threadOf(ravi).notes, hasLength(1));
    h.end();
  });

  test('two notes in the same second do not collide', () async {
    final h = await Harness.start();
    final made = await Future.wait([for (var i = 0; i < 5; i++) h.store.addText('n$i')]);
    expect({for (final n in made) n.path}, hasLength(5));
    await h.store.refresh();
    expect(h.store.notes, hasLength(5));
    h.end();
  });

  test('an edit made in Obsidian meanwhile is kept', () async {
    final h = await Harness.start();
    final n = await h.store.addText('one');
    final f = File(n.path);
    f.writeAsStringSync('${f.readAsStringSync()}\n## From Obsidian\nkeep me\n');
    await h.store.update(n, (x) => x.starred = true);
    expect(f.readAsStringSync(), allOf(contains('keep me'), contains('starred: true')));
    h.end();
  });

  test('a mixed share: photos together, video alone, caption on the first', () async {
    final h = await Harness.start();
    final notes = await h.store.addMedia([h.file('a.jpg', png).path, h.file('v.mp4').path, h.file('b.png', png).path], caption: 'Site visit', to: [web], refs: ['Old note']);
    expect(notes.map((n) => n.type), [NoteType.photo, NoteType.video]);
    expect(notes.first.bodyParts.images, hasLength(2));
    expect((notes.first.bodyParts.text, notes.last.body), ('Site visit', ''));
    expect(notes.every((n) => n.refs.single == 'Old note' && n.project == 'Web'), isTrue);
    expect(File(notes.last.mediaPath!).existsSync(), isTrue);
    for (final i in notes.first.bodyParts.images) {
      expect(h.store.vault!.findFile(notes.first, i), isNotNull);
    }
    expect(h.file('a.jpg').existsSync(), isTrue, reason: 'the original is the person’s own file');
    h.end();
  });

  test('a video caption is read back with its video', () async {
    final h = await Harness.start();
    final n = await h.store.addVideo(h.file('v.mp4').path, caption: 'Puja');
    await h.store.refresh();
    expect((h.store.byStem(n.stem)!.body, h.store.byStem(n.stem)!.type), ('Puja', NoteType.video));
    h.end();
  });

  test('a document keeps its name', () async {
    final h = await Harness.start();
    final n = await h.store.addFiles([h.file('Invoice [March].pdf').path]);
    expect((n.type, n.bodyParts.files.single), (NoteType.document, 'Invoice March.pdf'));
    h.end();
  });

  test('answers point both ways', () async {
    final h = await Harness.start();
    final a = await h.store.addText('a', to: [web]), b = await h.store.addText('b', to: [ravi]);
    final r = await h.store.addText('both', refs: [a.stem, b.stem]);
    expect(h.store.repliesTo(a).single.stem, r.stem);
    expect(h.store.repliesTo(b).single.stem, r.stem);
    h.end();
  });

  test('today’s bundle is one note; leftovers move without loss', () async {
    final h = await Harness.start();
    final today = dateOnly(DateTime.now()), before = addDays(today, -1);
    await h.store.addTasks(before, ['a', 'b']);
    await h.store.updateTask(h.store.bundle(before)!, h.store.bundle(before)!.tasks.first, (t) => t.done = true);
    await h.store.addTasks(today, ['c']);
    await h.store.addTasks(today, ['d']);
    expect(h.store.notes, hasLength(2));
    expect(h.store.bundle(today)!.isInbox, isTrue);
    await h.store.carryOver(today);
    expect(h.store.bundle(today)!.tasks.map((t) => t.text), ['c', 'd', 'b']);
    expect(h.store.bundle(before)!.tasks.map((t) => t.text), ['a']);
    expect(h.store.leftOver(today), isEmpty);
    h.end();
  });

  test('archive and trash carry the files and can be undone', () async {
    final h = await Harness.start();
    var n = await h.store.addFiles([h.file('a.jpg', png).path], caption: 'x');
    await h.store.archive([n]);
    expect(h.store.notes, isEmpty);
    n = h.store.byStem(n.stem)!;
    expect(n.path, contains('/Archive/'));
    expect(h.store.vault!.findFile(n, n.bodyParts.images.single), contains('/Archive/'));
    await h.store.archive([n], on: false);
    n = h.store.byStem(n.stem)!;
    expect(n.path, isNot(contains('/Archive/')));
    final undo = await h.store.trash([n]);
    expect(h.store.notes, isEmpty);
    expect(Directory('${h.dir.path}/.trash').listSync(), hasLength(2));
    await undo();
    await h.store.refresh();
    expect(h.store.vault!.findFile(h.store.notes.single, n.bodyParts.images.single), isNotNull);
    h.end();
  });

  test('started, pinned and finished threads persist; unknown entries stay', () async {
    final h = await Harness.start(
        seed: (d) => File('${d.path}/Chitragupta/conversations.json')
          ..createSync(recursive: true)
          ..writeAsStringSync('[{"kind":"task","name":"old","done":true},{"kind":"person","name":"Mira","at":"2026-01-01T00:00:00"}]'));
    await h.store.startThread(web);
    await h.store.pin(ravi, true);
    await h.store.finish(web, true);
    await h.store.refresh();
    expect(h.store.threads.map((t) => t.id.name), ['Mira', 'Web']);
    expect(h.store.threadOf(web).closed, isTrue);
    expect(File('${h.dir.path}/Chitragupta/conversations.json').readAsStringSync(), contains('"task"'));
    h.end();
  });

  test('habit notes for a past day', () async {
    final h = await Harness.start();
    await h.store.addHabit(Habit('Morning japa', start: DateTime(2026, 12, 1)));
    final day = DateTime(2026, 12, 3);
    await h.store.updateHabit(h.store.habits.single, (x) => x
      ..toggle(day)
      ..setEntry(HabitEntry(day, mood: 5, text: 'Steady\n## not a section')));
    await h.store.refresh();
    final x = h.store.habits.single;
    expect((x.log.single, x.entries[day]!.text, x.entries[day]!.mood), (day, 'Steady\n## not a section', 5));
    h.end();
  });

  test('widget recordings are filed once, dated when spoken, and kept if saving fails', () async {
    final h = await Harness.start();
    final f = h.file('1.m4a'), at = DateTime(2026, 5, 6, 7, 8, 9);
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('chitragupta/native'), (c) async {
      if (c.method == 'filed') File(c.arguments as String).deleteSync();
      if (c.method != 'takeRecordings') return null;
      return [if (f.existsSync()) {'path': f.path, 'at': at.millisecondsSinceEpoch, 'ms': 4000}];
    });
    addTearDown(() => m.setMockMethodCallHandler(const MethodChannel('chitragupta/native'), null));
    final home = h.store.vault!;
    h.store.vault = null;
    await expectLater(h.store.takeRecordings(), throwsA(anything));
    expect(f.existsSync(), isTrue);
    h.store.vault = home;
    await Future.wait([h.store.takeRecordings(), h.store.takeRecordings()]);
    final n = h.store.inbox.single;
    expect((n.type, n.created, n.duration), (NoteType.voice, at, const Duration(seconds: 4)));
    expect(File(n.mediaPath!).existsSync(), isTrue);
    expect(f.existsSync(), isFalse);
    h.end();
  });

  test('mentions: beside the thread they name, never filed there', () async {
    final h = await Harness.start();
    final a = await h.store.addText('Quote is in', to: [web]);
    final b = await h.store.addText('Ask [[ravi]] about [[${a.stem}|the quote]]');
    await h.store.addText('[[Ravi]] again', to: [ravi]);
    expect(h.store.mentionsOf(ravi).map((n) => n.stem), [b.stem]);
    expect(h.store.mentionsOfNote(a).map((n) => n.stem), [b.stem]);
    expect(b.isInbox, isTrue);
    expect(h.store.follow('RAVI').thread, ravi);
    expect(h.store.follow(a.stem).note, a);
    expect(h.store.follow('Nobody'), (note: null, thread: null));
    await h.store.update(b, (n) => n.refs = [a.stem]);
    expect(h.store.mentionsOfNote(a), isEmpty, reason: 'it already shows as a reply');
    await h.store.archive([h.store.byStem(b.stem)!]);
    expect(h.store.mentionsOf(ravi), isEmpty);
    h.end();
  });

  test('templates: read from both folders, never taken for notes, trashed not lost', () async {
    final h = await Harness.start(seed: (d) {
      File('${d.path}/Templates/Work/Meeting.md')
        ..createSync(recursive: true)
        ..writeAsStringSync('---\ntype: text\ntitle: "Meeting {{date:D MMM}}"\ntags: [work]\nproject: "[[Garden]]"\n---\nWith:\n\n## Agenda\n- [ ] Send notes\n- [x] Book room ⏰ {{date}} 18:00\n');
    });
    addTearDown(h.end);
    expect(h.store.notes, isEmpty);
    final t = (await h.store.vault!.templates()).single;
    final n = await h.store.addFromTemplate(t);
    expect(n.title, 'Meeting ${n.created.day} ${months[n.created.month - 1]}');
    expect([n.project, n.tags, n.bodyParts.text], ['Garden', ['work'], 'With:\n\n### Agenda']);
    expect([for (final x in n.tasks) (x.text, x.done, x.due?.hour)], [('Send notes', false, null), ('Book room', false, 18)]);
    final here = await h.store.addFromTemplate(t, to: [ThreadId(ThreadKind.person, 'Asha')]);
    expect([here.people, here.isInbox || here.project == null], [['Asha'], true]);

    await h.store.vault!.addTemplate('Again', Template.of(n));
    await expectLater(h.store.vault!.addTemplate('Again', 'x'), throwsA(isA<FileSystemException>()));
    await h.store.refresh();
    expect(h.store.notes, hasLength(2));
    final again = (await h.store.vault!.templates()).first;
    final m = await h.store.addFromTemplate(again);
    expect([m.project, m.tags, m.bodyParts.text, m.tasks.length], [n.project, n.tags, n.bodyParts.text, 2]);
    await h.store.vault!.trashTemplate(again);
    expect(await h.store.vault!.templates(), hasLength(1));
    expect(Directory('${h.dir.path}/.trash').listSync().single.path, endsWith('Again.md'));
  });

  test('ready-made templates: whole, customised in the vault, edited without losing anything', () async {
    final h = await Harness.start();
    addTearDown(h.end);
    final v = h.store.vault!;
    expect({for (final s in starters) s.name}, hasLength(8));
    for (final s in starters) {
      final n = await h.store.addFromTemplate(s);
      expect(n.title + n.body, isNot(contains('{{')), reason: s.name);
      expect(n.tasks.length, '- [ ]'.allMatches(s.text).length, reason: s.name);
      expect([for (final t in n.tasks) t.due].nonNulls, isEmpty, reason: s.name);
      expect(n.tags, isEmpty);
      expect(n.bodyParts.text, n.body, reason: s.name);
    }
    expect(Directory('${h.dir.path}/Templates').existsSync() || (await v.templates()).isNotEmpty, isFalse, reason: 'using one adds only the note');

    final trip = starters.firstWhere((s) => s.name == 'Trip plan');
    await v.addTemplate(trip.name, trip.withWords('Yatra {{date:YYYY}}', '${trip.words.$2}\n- [ ] Carry a shawl'));
    final own = (await v.templates()).single;
    expect((own.name, own.words.$1, own.words.$2.endsWith('Carry a shawl')), ('Trip plan', 'Yatra {{date:YYYY}}', true));
    File(own.path).writeAsStringSync('---\nproject: "[[Garden]]"\n# mine\ntags: [a]\n---\nOld\n');
    final t = (await v.templates()).single;
    await expectLater(v.editTemplate(own, 'x'), throwsA(isA<FileSystemException>()), reason: 'changed elsewhere');
    await v.editTemplate(t, t.withWords('', 'New'));
    expect(File(own.path).readAsStringSync(), '---\nproject: "[[Garden]]"\n# mine\ntags: [a]\n---\n\nNew\n');
  });

  test('views persist, are renamed and removed; unknown entries stay', () async {
    final h = await Harness.start(seed: (d) => File('${d.path}/Chitragupta/views.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('[7, {"name": "Old", "starred": true, "colour": "red"}]'));
    expect(h.store.views.single.filter.starred, isTrue);
    await h.store.addText('for Ravi', to: [ravi]);
    await h.store.addText('for nobody');
    await h.store.saveView(SavedView('With Ravi', NoteFilter(threads: {ravi}, days: 30)));
    expect(h.store.find(h.store.views.last.filter).single.body, 'for Ravi');
    await h.store.saveView(const SavedView('New', NoteFilter(words: 'x')), was: 'Old');
    await h.store.refresh();
    expect(h.store.views.map((v) => v.name), ['New', 'With Ravi']);
    await h.store.removeView(h.store.views.last);
    expect(jsonDecode(File('${h.dir.path}/Chitragupta/views.json').readAsStringSync()), [
      7,
      {'name': 'New', 'colour': 'red', 'words': 'x'}
    ]);
    h.end();
  });

  test('own categories: several a note, renamed, taken away and brought back', () async {
    const old = '[{"id": "a", "name": "Satsang", "color": 1}]';
    final h = await Harness.start(seed: (d) {
      File('${d.path}/Chitragupta/categories.json')
        ..createSync(recursive: true)
        ..writeAsStringSync(old);
      File('${d.path}/Chitragupta/thread_kinds.json').writeAsStringSync('[7, {"key": "book", "name": "Book", "colour": "red"}]');
      File('${d.path}/Chitragupta/old.md').writeAsStringSync('---\ntype: text\nPlace: Ujjain # by hand\nmood: 4\n---\n\n## Note\nOld\n');
    });
    final s = h.store, key = categoryKey('Place'), place = ThreadKind(key), book = const ThreadKind('book');
    await s.saveCategory(OwnKind(key, 'Place', 'place'));
    expect([for (final t in s.threads) t.id], [ThreadId(place, 'Ujjain')], reason: 'what was written by hand counts');

    final n = await s.addText('Trip', to: [ThreadId(place, 'Somnath'), ThreadId(place, 'Dwarka'), ThreadId(book, 'Gita'), web]);
    expect(File(n.path).readAsStringSync(), contains('book:\n  - "[[Gita]]"\nplace:\n  - "[[Somnath]]"\n  - "[[Dwarka]]"\n'));
    expect([for (final t in threadsOf(n)) t.name], ['Web', 'Gita', 'Somnath', 'Dwarka']);
    final only = await s.addText('Only a place', to: [ThreadId(place, 'Somnath')]);
    expect(only.isInbox, isFalse);
    expect(s.find(NoteFilter(threads: {ThreadId(place, 'somnath')})), hasLength(2));
    expect(s.find(const NoteFilter(words: 'dwarka')).single.stem, n.stem);

    // Adding to a note written by hand keeps its spelling and everything else.
    final hand = s.notes.firstWhere((n) => n.stem == 'old');
    await s.updateAll([hand], (n) => fileNote(n, [...threadsOf(n), ThreadId(place, 'Omkareshwar')]));
    expect(File(hand.path).readAsStringSync(), '---\ntype: text\nPlace:\n  - "[[Ujjain]]"\n  - "[[Omkareshwar]]"\nmood: 4\n---\n\n## Note\nOld\n');

    await s.startThread(ThreadId(place, 'Kashi'));
    await s.saveCategory(OwnKind(key, 'Tirtha', 'temple'));
    expect(categoryKey('Place'), 'place_2', reason: 'the first still uses the property');
    await s.refresh();
    expect(categories.map((c) => '${c.key} ${c.label} ${c.icon}'), ['book Book ', 'place Tirtha temple']);
    expect(s.threads.map((t) => t.id.name), contains('Kashi'));

    final view = NoteFilter.parse(NoteFilter(threads: {ThreadId(place, 'Somnath')}).toJson()), before = File(n.path).readAsStringSync();
    await s.removeCategory(categories.last);
    expect(s.threads.map((t) => t.id.name), unorderedEquals(['Gita', 'Web']));
    expect(s.find(view), isEmpty, reason: 'not everything');
    await s.updateAll([n], (n) => fileNote(n, [ravi]));
    expect(File(n.path).readAsStringSync(), contains('"[[Somnath]]"'), reason: 'filing leaves what it does not know');
    expect(before, contains('"[[Somnath]]"'));
    await s.saveCategory(OwnKind(categoryKey('Place'), 'Place'));
    expect(s.threads.map((t) => t.id.name), containsAll(['Somnath', 'Dwarka', 'Kashi', 'Ujjain']));

    expect((jsonDecode(File('${h.dir.path}/Chitragupta/thread_kinds.json').readAsStringSync()) as List).take(2), [
      7,
      {'key': 'book', 'name': 'Book', 'colour': 'red'}
    ]);
    expect(File('${h.dir.path}/Chitragupta/categories.json').readAsStringSync(), old);
    h.end();
    categories = const [];
  });

  test('names a category can have', () {
    expect([for (final n in ['Holy Place', 'ગ્રંથ', 'Author', 'Category', '"Q&A: x', '- - -', '2027', '#1 goal']) categoryKey(n)],
        ['holy_place', 'ગ્રંથ', 'author_category', 'category_category', 'qa_x', '', '', '1_goal']);
    expect(takenCategories(), containsAll(['people', 'persons', 'projects', 'event']));
  });

  test('a category file that cannot be read is left alone', () async {
    final h = await Harness.start(seed: (d) => File('${d.path}/Chitragupta/thread_kinds.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('[{"key": '));
    await expectLater(h.store.saveCategory(const OwnKind('place', 'Place')), throwsA(isA<FileSystemException>()));
    expect(File('${h.dir.path}/Chitragupta/thread_kinds.json').readAsStringSync(), '[{"key": ');
    h.end();
  });

  test('a template can name a category', () async {
    final h = await Harness.start();
    await h.store.saveCategory(const OwnKind('place', 'Place'));
    final n = await h.store.addText('x', to: [ThreadId(const ThreadKind('place'), 'Somnath')]);
    expect(Template('T', '', Template.of(n)).threads, [ThreadId(const ThreadKind('place'), 'Somnath')]);
    h.end();
    categories = const [];
  });

  test('a views file that cannot be read is left alone', () async {
    final h = await Harness.start(seed: (d) => File('${d.path}/Chitragupta/views.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('[{"name": '));
    await expectLater(h.store.saveView(const SavedView('A', NoteFilter(starred: true))), throwsA(isA<FileSystemException>()));
    expect(File('${h.dir.path}/Chitragupta/views.json').readAsStringSync(), '[{"name": ');
    h.end();
  });

  group('links', () {
    final long = 'Words enough to be counted as the text of an article, with commas, and so on. ' * 5;
    String article(String s) => '<html><head><title>T</title><meta property="og:description" content="Summary"></head><body><article><p>$s $long</p><img src="/p.png"></article></body></html>';
    Future<http.Response> Function(http.Request) serve(String Function() page) =>
        (r) async => r.url.path.endsWith('.png') ? http.Response.bytes(png, 200) : http.Response(page(), 200, headers: {'content-type': 'text/html; charset=utf-8'});

    test('reading a page again replaces it, keeps what was written, and can be undone', () async {
      var page = article('First');
      final h = await Harness.start(web: serve(() => page));
      final n = await h.store.addText('For the workshop\n\nhttps://example.com/a\n\nAnd ask Ravi');
      await settle(h, n.stem);
      final one = h.store.byStem(n.stem)!;
      expect(one.body, allOf(startsWith('For the workshop'), contains('And ask Ravi'), contains('First')));
      page = article('Second');
      final undo = await h.store.clip(one);
      final two = h.store.byStem(n.stem)!;
      expect(two.body, allOf(startsWith('For the workshop'), contains('And ask Ravi'), contains('Second'), isNot(contains('First'))));
      expect('For the workshop'.allMatches(two.body), hasLength(1));
      expect(Directory(n.dir).listSync().where((f) => f.path.endsWith('.png')), hasLength(1), reason: 'the old picture went to the trash');
      expect(Directory('${h.dir.path}/.trash').listSync().whereType<File>().where((f) => f.path.endsWith('.md')).single.readAsStringSync(), contains('First'));
      await undo!();
      final back = h.store.byStem(n.stem)!;
      expect(back.body, one.body);
      expect(File('${n.dir}/${back.bodyParts.images.single}').existsSync(), isTrue);
      expect(Directory(n.dir).listSync().where((f) => f.path.endsWith('.png')), hasLength(1));
      h.end();
    });

    test('a page read in by an earlier version is not doubled', () async {
      final h = await Harness.start(web: serve(() => article('New')));
      final n = await h.store.addText('Old article text');
      final f = File(n.path);
      f.writeAsStringSync(f.readAsStringSync().replaceFirst('type: text', 'type: clip\nsource: "https://example.com/a"').replaceFirst('title: ""', 'title: "T"'));
      await h.store.refresh();
      await h.store.clip(h.store.byStem(n.stem)!);
      expect(h.store.byStem(n.stem)!.body, allOf(contains('New'), isNot(contains('Old article'))));
      h.end();
    });

    test('a summary never replaces an article', () async {
      var page = article('Whole');
      final h = await Harness.start(web: serve(() => page));
      final n = await h.store.addText('https://example.com/a');
      await settle(h, n.stem);
      final had = h.store.byStem(n.stem)!.body;
      page = '<html><head><title>T</title><meta property="og:description" content="Summary"></head><body>Please sign in</body></html>';
      expect(await h.store.clip(h.store.byStem(n.stem)!), isNull);
      expect(h.store.byStem(n.stem)!.body, had);
      expect(h.store.work[n.stem]!.failed, isTrue);
      h.end();
    });

    test('a page opened in the app is saved whole, or only what was chosen', () async {
      final h = await Harness.start(web: serve(() => '<html><head><title>T</title><meta property="og:description" content="Summary"></head><body>Please sign in</body></html>'));
      final n = await h.store.addText('Read later https://example.com/a');
      await settle(h, n.stem);
      expect(h.store.thin.keys, [n.stem]);
      final undo = await h.store.clipOpen(h.store.byStem(n.stem)!, article('Members only').replaceFirst('<title>T<', '<title>Real title<'), Uri.parse('https://example.com/full'));
      var now = h.store.byStem(n.stem)!;
      expect(now.body, allOf(startsWith('Read later'), contains('Members only'), isNot(contains('Summary'))));
      expect(now.source, 'https://example.com/full');
      expect(now.title, 'Real title');
      expect(h.store.thin, isEmpty);
      await undo();
      now = h.store.byStem(n.stem)!;
      expect(now.source, 'https://example.com/a');
      expect(now.title, 'T');
      expect(now.body, contains('Summary'));
      await h.store.clipOpen(now, article('Members only'), Uri.parse('https://example.com/a'), selection: 'just <b>this</b> <a href="/x">bit</a>');
      now = h.store.byStem(n.stem)!;
      expect(now.body, 'Read later https://example.com/a\n\njust **this** [bit](https://example.com/x)');
      h.end();
    });

    test('YouTube: title, channel and picture', () async {
      final h = await Harness.start(
          web: (r) async => r.url.host == 'i.ytimg.com'
              ? http.Response.bytes(png, 200)
              : http.Response.bytes(utf8.encode(jsonEncode({'title': 'ગીતા અધ્યાય ૧', 'author_name': 'Kirtan'})), 200));
      final n = await h.store.addText('Watch this\nhttps://youtu.be/dQw4w9WgXcQ?si=x');
      await settle(h, n.stem);
      final c = h.store.byStem(n.stem)!;
      expect((c.type, c.title, c.author, c.site), (NoteType.clip, 'ગીતા અધ્યાય ૧', 'Kirtan', 'YouTube'));
      expect(c.bodyParts.images, hasLength(1));
      expect(c.bodyParts.text, startsWith('Watch this'));
      expect(c.isInbox, isTrue);
      h.end();
    });

    test('an article is kept with its headings, links and pictures', () async {
      final para = 'A paragraph long enough to count as the text of an article, with commas, and more. ' * 3;
      final page = '<html><head><title>T</title><meta property="og:title" content="The Title"><meta property="og:image" content="/cover.png"></head><body>'
          '<nav><a href="/x">Menu menu menu menu menu menu</a></nav>'
          '<article><h1>Top</h1><p>$para<a href="/more">more</a> and <b>bold</b>.</p><h2>Part</h2><ul><li>first item</li><li>second</li></ul>'
          '<figure><img src="/pic.png"></figure><p>$para</p><script>bad()</script></article><footer>foot</footer></body></html>';
      final h = await Harness.start(
          web: (r) async => r.url.path.endsWith('.png') ? http.Response.bytes(png, 200) : http.Response(page, 200, headers: {'content-type': 'text/html; charset=utf-8'}));
      final n = await h.store.addText('https://example.com/a');
      await settle(h, n.stem);
      final c = h.store.byStem(n.stem)!;
      expect(c.title, 'The Title');
      expect(c.body, allOf(contains('### Part'), contains('- first item'), contains('[more](https://example.com/more)'), contains('**bold**')));
      expect(c.body, isNot(anyOf(contains('Menu'), contains('bad()'), contains('foot'))));
      expect(c.bodyParts.images, hasLength(2));
      expect(Directory('${h.dir.path}/.cache').listSync(), isEmpty);
      h.end();
    });

    test('a page that fails still leaves the link', () async {
      final h = await Harness.start(web: (_) async => throw const SocketException('offline'));
      final n = await h.store.addText('https://example.com/a');
      await settle(h, n.stem);
      expect(h.store.work[n.stem]!.failed, isTrue);
      expect(h.store.inbox.single.source, 'https://example.com/a');
      h.end();
    });
  });

  group('transcription', () {
    Future<http.Response> sarvam(http.Request r) async {
      http.Response j(Object o) => http.Response.bytes(utf8.encode(jsonEncode(o)), 200);
      expect(r.url.host == 'store.example' || r.headers['api-subscription-key'] == 'k', isTrue);
      final p = r.url.path;
      if (r.url.host == 'store.example') {
        expect(r.headers.containsKey('api-subscription-key'), isFalse, reason: 'the key goes to Sarvam alone');
        return r.method == 'PUT' ? http.Response('', 201) : j({'transcript': 'લાંબી નોંધ'});
      }
      if (p == '/speech-to-text') return j({'transcript': 'ટૂંકી નોંધ'});
      if (p.endsWith('/upload-files')) {
        return j({
          'upload_urls': {
            'note.m4a': {'file_url': 'https://store.example/up'}
          }
        });
      }
      if (p.endsWith('/status')) {
        return j({
          'job_state': 'Completed',
          'job_details': [
            {
              'outputs': [
                {'file_name': '0.json'}
              ]
            }
          ]
        });
      }
      if (p.endsWith('/download-files')) {
        return j({
          'download_urls': {
            '0.json': {'file_url': 'https://store.example/0'}
          }
        });
      }
      return j({'job_id': 'j1'});
    }

    test('short and long recordings', () async {
      final h = await Harness.start(key: 'k', web: sarvam);
      final a = await h.store.addVoice(h.file('a.m4a').path, length: const Duration(seconds: 9));
      final b = await h.store.addVoice(h.file('b.m4a').path, length: const Duration(minutes: 5));
      await settle(h, a.stem);
      await settle(h, b.stem);
      expect((h.store.byStem(a.stem)!.transcript, h.store.byStem(b.stem)!.transcript), ('ટૂંકી નોંધ', 'લાંબી નોંધ'));
      expect(h.store.settings.waiting, isEmpty);
      h.end();
    });

    test('on this device: nothing is sent, private notes too, and another way when asked', () async {
      final h = await Harness.start(web: (r) => fail('sent to ${r.url}'), speech: Harness.hears());
      final s = h.store;
      final early = await s.addVoice(h.file('a.m4a').path);
      expect((s.onDevice, s.canTranscribe, s.byStem(early.stem)!.transcript), (true, false, ''), reason: 'no language chosen yet');
      s.settings.speechLanguage = 'gu';
      final a = await s.addVoice(h.file('b.m4a').path);
      await settle(h, a.stem);
      expect(s.byStem(a.stem)!.transcript, 'સાંભળ્યું (gu)');
      final private = await s.update(s.byStem(early.stem)!, (x) => x.excludeFromAi = true);
      await s.transcribe(private);
      expect(s.byStem(early.stem)!.transcript, 'સાંભળ્યું (gu)');
      await s.transcribe(s.byStem(early.stem)!, by: 'sarvam'); // refused: it is private
      expect(s.work, isEmpty);

      await s.update(s.byStem(a.stem)!, (x) => x.transcript = 'Put right by hand');
      await s.transcribe(s.byStem(a.stem)!, by: 'pa');
      expect(s.byStem(a.stem)!.transcript, 'સાંભળ્યું (pa)');
      expect(Directory('${h.dir.path}/.trash').listSync().whereType<File>().single.readAsStringSync(), contains('Put right by hand'));
      await s.transcribe(s.byStem(a.stem)!, by: 'hi');
      expect(s.work[a.stem]!.text, contains('Download हिन्दी'));
      expect(s.byStem(a.stem)!.transcript, 'સાંભળ્યું (pa)');
      h.end();
    });

    test('on this device: one that cannot be read does not hold up the rest', () async {
      final h = await Harness.start(speech: Harness.hears());
      final s = h.store..settings.speechLanguage = 'gu';
      s.settings.autoTranscribe = false;
      final bad = await s.addVoice(h.file('bad.m4a', [0]).path), good = await s.addVoice(h.file('good.m4a').path);
      s.settings.autoTranscribe = true;
      s.settings.waiting = {bad.stem, good.stem};
      await s.resumeWaiting();
      expect((s.work[bad.stem]!.failed, s.byStem(good.stem)!.transcript), (true, 'સાંભળ્યું (gu)'));
      h.end();
    });

    test('a key already there keeps Sarvam until the choice is changed', () async {
      final h = await Harness.start(key: 'k', web: sarvam, speech: Harness.hears());
      expect((h.store.onDevice, h.store.canTranscribe), (false, true));
      h.store.settings.onDevice = true;
      expect((h.store.onDevice, h.store.canTranscribe), (true, false));
      h.end();
    });

    test('a language: what arrives damaged is not kept', () async {
      final d = Directory.systemTemp.createTempSync('speech');
      final s = Speech(dir: d.path, available: true, client: MockClient((_) async => http.Response('not it', 200)));
      await expectLater(s.fetch('gu'), throwsA(isA<HttpException>()));
      expect([s.fetching, ...s.ready, ...d.listSync()], [null]);
      expect({for (final l in Speech.languages.values) l.file.name}, hasLength(5));
      d.deleteSync(recursive: true);
    });

    // SPEECH_LIB is the built library, SPEECH_FILES a folder with the packed
    // language files, and SPEECH_SAY a recording in Gujarati.
    test('a language: fetched, unpacked and heard with the real library', () async {
      final e = Platform.environment, d = Directory.systemTemp.createTempSync('speech');
      final s = Speech(dir: d.path, library: e['SPEECH_LIB'], client: MockClient((r) async => http.Response.bytes(File('${e['SPEECH_FILES']}/${r.url.pathSegments.last}').readAsBytesSync(), 200)));
      expect(s.available, isTrue);
      final seen = <double>[];
      s.addListener(() => seen.add(s.progress));
      await s.fetch('gu');
      expect([...s.ready, s.toFetch('hi'), seen.last > 0.95], ['gu', 'pa', 'or', 'as', 'si', 31845599, true]);
      final heard = <double>[];
      final said = await Future.wait([s.transcribe(e['SPEECH_SAY']!, 'gu', heard: heard.add), s.transcribe(e['SPEECH_SAY']!, 'gu')]);
      expect(said.first, matches(RegExp('[અ-હ]{3}')));
      expect(said.first, said.last);
      await expectLater(s.transcribe(Platform.resolvedExecutable, 'gu'), throwsA(isA<TranscribeException>()));
      stdout.writeln('${said.first.substring(0, 60)} $heard');
      d.deleteSync(recursive: true);
    }, skip: Platform.environment['SPEECH_LIB'] == null ? 'needs the built library' : false, timeout: const Timeout(Duration(minutes: 2)));

    test('offline: the recording is safe, and is tried again later', () async {
      var online = false;
      final h = await Harness.start(key: 'k', web: (r) => online ? sarvam(r) : throw const SocketException('offline'));
      final a = await h.store.addVoice(h.file('a.m4a').path, length: const Duration(seconds: 9));
      await settle(h, a.stem);
      expect(h.store.work[a.stem], (text: 'No connection to Sarvam', failed: true));
      expect(File(a.mediaPath!).existsSync(), isTrue);
      online = true;
      h.store.work.clear(); // as after the app is opened again
      await h.store.resumeWaiting();
      expect(h.store.byStem(a.stem)!.transcript, 'ટૂંકી નોંધ');
      h.end();
    });

    group('tasks from a transcript', () {
      Future<http.Response> both(http.Request r) async {
        if (r.url.path != '/v1/chat/completions') return sarvam(r);
        final asked = jsonDecode(r.body) as Map;
        expect(asked['model'], 'sarvam-105b');
        expect('${asked['messages']}', contains('ટૂંકી નોંધ'));
        return http.Response.bytes(utf8.encode(jsonEncode({
          'choices': [
            {'message': {'role': 'assistant', 'content': jsonEncode({'tasks': [{'text': 'Call Ravi', 'due': null}, {'text': 'Buy paper', 'due': null}]})}}
          ]
        })), 200);
      }

      test('wait for a yes, and outlast a restart', () async {
        final h = await Harness.start(key: 'k', web: both);
        final v = await h.store.addVoice(h.file('a.m4a').path, length: const Duration(seconds: 9));
        await settle(h, v.stem);
        for (var i = 0; i < 100 && h.store.suggestionsFor(v).isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(h.store.byStem(v.stem)!.tasks, isEmpty, reason: 'nothing is added by itself');
        await h.store.refresh();
        final list = h.store.suggestionsFor(v);
        expect([for (final s in list) s.text], ['Call Ravi', 'Buy paper']);
        await h.store.takeSuggestions(v, [list.first]);
        h.store.dropSuggestions(v, [list.last]);
        expect([for (final t in h.store.byStem(v.stem)!.tasks) t.text], ['Call Ravi']);
        expect(h.store.suggestionsFor(v), isEmpty);
        expect(h.store.settings.suggestions, isEmpty);
        h.end();
      });

      test('a failure leaves the transcript, and options not taken are dropped', () async {
        var asked = 0;
        final h = await Harness.start(key: 'k', web: (r) async => r.url.path != '/v1/chat/completions' ? sarvam(r) : (asked++, http.Response('{"error":{"message":"no"}}', 400)).$2);
        final v = await h.store.addVoice(h.file('a.m4a').path, length: const Duration(seconds: 9));
        await settle(h, v.stem);
        await h.store.settled();
        for (var i = 0; i < 100 && asked < 2; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        await h.store.settled();
        expect((h.store.byStem(v.stem)!.transcript, asked, h.store.work[v.stem]), ('ટૂંકી નોંધ', 2, null));
        h.end();
      });

      test('never for a private note, nor when switched off', () async {
        final h = await Harness.start(key: 'k', web: (r) => r.url.path == '/v1/chat/completions' ? fail('sent') : sarvam(r));
        h.store.settings.suggestTasks = false;
        final v = await h.store.addVoice(h.file('a.m4a').path, length: const Duration(seconds: 9));
        await settle(h, v.stem);
        await h.store.settled();
        final p = await h.store.update(v, (n) => n.excludeFromAi = true);
        expect(await h.store.suggest(p), 0);
        h.end();
      });
    });

    test('a note marked private is never sent', () async {
      final h = await Harness.start(key: 'k', web: (_) => fail('sent'));
      h.store.settings.autoTranscribe = false;
      final a = await h.store.addVoice(h.file('a.m4a').path, length: const Duration(seconds: 9));
      final p = await h.store.update(a, (n) => n.excludeFromAi = true);
      await h.store.transcribe(p);
      expect(h.store.work, isEmpty);
      h.end();
    });
  });

  test('a sticky note: off the Inbox, renewed with its steps to do again, finished', () async {
    final h = await Harness.start();
    final s = h.store, today = dateOnly(DateTime.now());
    final n = await s.addSticky(Sticky(renewal: true, due: addDays(today, 3), every: Repeat.parse('every year')), title: 'Insurance', text: 'Policy 12', steps: ['Get quotes']);
    await s.addSticky(const Sticky(), title: 'Book', to: [web]);
    expect([s.inbox.length, s.toFile, for (final x in s.stickies) x.title], [0, 0, 'Insurance', 'Book']);
    await s.tickTask(n, n.tasks.single, true);
    final next = await s.finishSticky(n);
    expect((next.sticky!.done, next.sticky!.due!.isAfter(addDays(today, 300)), next.tasks.single.done, next.body), (null, true, false, 'Policy 12'));
    await s.finishSticky(s.stickies.firstWhere((x) => x.title == 'Book'));
    await s.refresh();
    expect(([for (final x in s.stickies) x.title].join(), s.stickiesDone.single.title, s.notes.length), ('Insurance', 'Book', 2));
    h.end();
  });

  test('a meeting: with its person, recorded in the same note, a second time beside it', () async {
    final h = await Harness.start();
    final at = DateTime.now().add(const Duration(hours: 3));
    final n = await h.store.addMeeting(Meeting(at), people: ['Asha']);
    expect((n.title, n.isInbox), ('Meeting with Asha', false));
    expect(h.store.threads.single.id.name, 'Asha');
    final r = await h.store.recordInto(n, h.file('a.m4a').path, length: const Duration(minutes: 40));
    expect((r.stem, r.hasMedia, r.duration, r.meeting!.minutes), (n.stem, true, const Duration(minutes: 40), 30));
    await h.store.refresh();
    expect(h.store.allNotes, hasLength(1));
    final second = await h.store.recordInto(n, h.file('b.m4a').path, length: const Duration(minutes: 2));
    expect([...second.refs, ...second.people], [n.stem, 'Asha']);
    expect(h.store.byStem(n.stem)!.duration, const Duration(minutes: 40));
    final alone = await h.store.addMeeting(Meeting(at));
    expect((alone.isInbox, h.store.toFile), (true, 0), reason: 'one still to come need not be filed yet');
    h.end();
  });

  test('a repeating task and reminder move on when done', () async {
    final h = await Harness.start();
    final today = dateOnly(DateTime.now()), at = addDays(DateTime(today.year, today.month, today.day, 9), -2);
    await h.store.addTasks(today, ['Water plants']);
    await h.store.updateTask(h.store.bundle(today)!, h.store.bundle(today)!.tasks.single, (t) => t
      ..due = at
      ..repeat = Repeat.parse('every day'));
    await h.store.tickTask(h.store.bundle(today)!, h.store.bundle(today)!.tasks.single, true);
    final tasks = h.store.bundle(today)!.tasks;
    expect([for (final t in tasks) t.done], [true, false]);
    expect(tasks.last.due!.isAfter(DateTime.now()), isTrue);
    final n = await h.store.addText('Pay rent');
    await h.store.update(n, (x) => x
      ..reminder = at
      ..repeat = Repeat.parse('every month'));
    await h.store.doneReminder(n);
    expect(h.store.byStem(n.stem)!.reminder!.isAfter(DateTime.now()), isTrue);
    await h.store.update(n, (x) => x.repeat = null);
    await h.store.doneReminder(n);
    expect(h.store.byStem(n.stem)!.reminder, isNull);
    h.end();
  });

  group('updates', () {
    final file = List<int>.generate(5000, (i) => i % 251);
    Map<String, Object?> release(String tag, {String? sum, int? size}) => {
          'tag_name': tag,
          'assets': [
            {'name': 'chitragupta-windows.zip', 'size': 1, 'digest': 'sha256:${'0' * 64}', 'browser_download_url': 'https://github.com/shardul-vadodara/chitragupta-app/releases/download/$tag/chitragupta-windows.zip'},
            {
              'name': 'chitragupta-android.apk',
              'size': size ?? file.length,
              'digest': 'sha256:${sum ?? sha256.convert(file)}',
              'browser_download_url': 'https://github.com/shardul-vadodara/chitragupta-app/releases/download/$tag/chitragupta-android.apk',
            },
          ],
        };
    Future<(Harness, Updater, List<Uri>)> start(Map<String, Object?> Function() latest) async {
      final asked = <Uri>[];
      final h = await Harness.start();
      final client = MockClient((r) async {
        asked.add(r.url);
        return r.url.host == 'api.github.com' ? http.Response(jsonEncode(latest()), 200) : http.Response.bytes(file, 200);
      });
      return (h, Updater(settings: h.store.settings, tempDir: '${h.dir.path}/.cache', client: client, installed: '1.9.2', phone: true), asked);
    }

    test('later means later, not longer or alphabetical', () {
      expect(isNewer('1.10.0', '1.9.2'), isTrue);
      expect(isNewer('1.4.0', '1.4.0+9'), isFalse);
      expect(isNewer('1.3.9', '1.4.0'), isFalse);
    });

    test('found once a day, downloaded and checked', () async {
      final (h, u, asked) = await start(() => release('v1.10.0'));
      await u.daily();
      await u.daily();
      expect(asked, hasLength(1));
      expect((u.found!.version, u.ready), ('1.10.0', false));
      final again = Updater(settings: h.store.settings, tempDir: '${h.dir.path}/.cache', client: MockClient((_) async => http.Response(jsonEncode(release('v1.10.0')), 200)), installed: '1.9.2', phone: true);
      await again.daily();
      expect(again.found, isNotNull, reason: 'still offered after a restart the same day');
      await u.download();
      expect((u.ready, u.progress), (true, null));
      expect(File('${h.dir.path}/.cache/update/chitragupta-1.10.0.apk').readAsBytesSync(), file);
      h.end();
    });

    test('one that arrives changed is refused', () async {
      for (final bad in [release('v2.0.0', sum: 'a' * 64), release('v2.0.0', size: 4000)]) {
        final (h, u, _) = await start(() => bad);
        await u.check();
        await expectLater(u.download(), throwsA(isA<HttpException>()));
        expect((u.ready, u.progress), (false, null));
        h.end();
      }
    });

    test('nothing is offered without files, from elsewhere, or for the same version', () async {
      expect(Updater.read({'tag_name': 'v2.0.0', 'assets': <Object>[]}, phone: true), isNull);
      final other = release('v2.0.0');
      ((other['assets']! as List).last as Map)['browser_download_url'] = 'https://example.com/chitragupta-android.apk';
      expect(Updater.read(other, phone: true), isNull);
      final (h, u, _) = await start(() => release('v1.9.2'));
      expect(await u.check(), isNull);
      h.end();
    });
  });
}
