import 'dart:convert';
import 'dart:io';

import 'package:chitragupta/core/dates.dart';
import 'package:chitragupta/core/habit.dart';
import 'package:chitragupta/core/note.dart';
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

  group('links', () {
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
}
