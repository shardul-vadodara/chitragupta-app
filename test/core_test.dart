import 'package:chitragupta/core/habit.dart';
import 'package:chitragupta/core/links.dart';
import 'package:chitragupta/core/note.dart';
import 'package:chitragupta/core/reminder_plan.dart';
import 'package:chitragupta/core/tasks.dart';
import 'package:chitragupta/core/threads.dart';
import 'package:flutter_test/flutter_test.dart';

const voice = '''---
title: "Call with Ravi"
aliases: [ravi call]
tags:
  - "work"
created: 2026-12-20T09:15:00
duration: "2:05"
type: voice
category: "Office"   # added by hand
project: "[[Website]]"
---

## Context
Asked about the logo.

![[VN 2026-12-20 091500.m4a]]

## My own section
Written in Obsidian.

## Tasks
Things to do:
- [ ] Send draft ⏰ 2026-12-21 14:00-15:30
    - [x] Find the file
- plain bullet

## Transcript
Hello.
''';

Note read(String t, {String? ext = 'm4a'}) => parseNote(t, dir: '/v', stem: 'n', fallback: DateTime(2026), mediaExt: ext)!;

void main() {
  group('notes', () {
    test('reads what the older app wrote', () {
      final n = read(voice);
      expect(n.title, 'Call with Ravi');
      expect(n.project, 'Website');
      expect(n.duration, const Duration(minutes: 2, seconds: 5));
      expect(n.body, 'Asked about the logo.');
      expect(n.transcript, 'Hello.');
      expect(n.tasks.map((t) => t.text), ['Send draft', 'Find the file']);
      expect(n.tasks.first.minutes, 90);
    });

    test('writing back an unchanged note changes nothing', () => expect(renderNote(read(voice)), voice));

    test('an edit touches only its own lines', () {
      final n = read(voice);
      n.tasks.first.done = true;
      n.people = ['Ravi'];
      final before = voice.split('\n').toSet(), after = renderNote(n).split('\n').toSet();
      expect(before.difference(after), {'- [ ] Send draft ⏰ 2026-12-21 14:00-15:30'});
      expect(after.difference(before), {'- [x] Send draft ⏰ 2026-12-21 14:00-15:30', 'people:', '  - "[[Ravi]]"'});
    });

    test('several references survive, the first where the older app looks', () {
      final n = read(voice)..refs = ['A', 'B', 'C'];
      final text = renderNote(n);
      expect(text, contains('reply_to: "[[A]]"'));
      expect(read(text).refs, ['A', 'B', 'C']);
      expect(renderNote(read(text)..refs = []), voice);
    });

    test('a heading typed in a note does not end it', () {
      final n = Note(stem: 'n', dir: '/v', created: DateTime(2026), type: NoteType.text)..body = 'one\n## two\nthree';
      final back = read(renderNote(n), ext: null);
      expect(back.body, 'one\n## two\nthree');
      expect(renderNote(back), renderNote(n));
    });

    test('Gujarati titles, tags and text come back whole', () {
      final n = Note(stem: 'n', dir: '/v', created: DateTime(2026), type: NoteType.text)
        ..title = 'સવારની "નોંધ"'
        ..tags = ['સંસ્કૃત']
        ..body = 'આજે શું કર્યું';
      final back = read(renderNote(n), ext: null);
      expect((back.title, back.tags.single, back.body), (n.title, 'સંસ્કૃત', n.body));
    });

    test('broken properties are left alone', () {
      const bad = '---\ntitle: "unclosed\ntype: text\n---\n## Note\nhi\n';
      expect(parseNote(bad, dir: '/v', stem: 'n', fallback: DateTime(2026)), isNull);
    });

    test('ordinary Markdown is not one of ours', () {
      expect(parseNote('# Hello', dir: '/v', stem: 'n', fallback: DateTime(2026)), isNull);
      expect(parseNote('---\ntype: habit\n---\n', dir: '/v', stem: 'n', fallback: DateTime(2026)), isNull);
    });

    test('pictures and files are told apart from words', () {
      final b = BodyParts.of('Look\n\n![[a 1.jpg]]\n\n[[Terms.docx]] and [[Ravi]]\n\n![[b.pdf]]');
      expect(b.images, ['a 1.jpg']);
      expect(b.files, ['b.pdf', 'Terms.docx']);
      expect(b.text, 'Look\n\n and [[Ravi]]');
    });
  });

  test('pasted lines become tasks', () {
    expect(splitTaskLines('- [ ] Milk\n\n2. Call Ravi\n• 3 eggs\n5 pushups'), ['Milk', 'Call Ravi', '3 eggs', '5 pushups']);
  });

  test('removing and adding tasks keeps other lines', () {
    const s = 'intro\n- [ ] a\n- [ ] b\noutro';
    final t = parseTasks(s)..removeAt(0);
    expect(mergeTasks(s, [...t, Task('c')]), 'intro\n- [ ] b\noutro\n- [ ] c');
  });

  test('links', () {
    expect(linkNames(['[[A|x]]', '[[B#h]]']), ['A', 'B']);
    expect(firstUrl('see https://youtu.be/dQw4w9WgXcQ?si=1).')!.host, 'youtu.be');
    expect(firstUrl('nothing'), isNull);
  });

  test('threads: inbox until filed, several people, finished last', () {
    Note n(int d) => Note(stem: '$d', dir: '/v', created: DateTime(2026, 1, d), type: NoteType.text);
    final a = n(1), b = n(2);
    fileNote(a, []);
    expect(a.isInbox, isTrue);
    fileNote(a, [ThreadId(ThreadKind.person, 'Ravi'), ThreadId(ThreadKind.person, 'Mira')]);
    expect(a.isInbox, isFalse);
    expect(a.project, isNull);
    fileNote(b, [ThreadId(ThreadKind.project, 'Web')]);
    final t = buildThreads([a, b], closed: {'project:web'});
    expect(t.map((t) => t.id.name), ['Ravi', 'Mira', 'Web']);
  });

  group('habits', () {
    final now = DateTime(2026, 12, 25, 10); // a Friday
    DateTime d(int day) => DateTime(2026, 12, day);

    test('the file reads and writes back the same', () {
      const text = '---\ntype: habit\ncadence: daily\nstart: 2026-12-19\nsankalpa: 40\nat: 06:00\nlength: 30\n---\n'
          '# Morning japa\n\nWhy I do this.\n\n## Log\n- 2026-12-19\n- 2026-12-21\n\n'
          '## Entries\n### 2026-12-21\nmood: 4\n\nSteady.\n\n![[Morning japa 2026-12-21 1.m4a]]\n';
      final h = parseHabit(text, stem: 'Morning japa')!;
      expect(h.entries[d(21)]!.text, 'Steady.');
      expect(h.entries[d(21)]!.media, ['Morning japa 2026-12-21 1.m4a']);
      expect(h.extra, ['at: 06:00', 'length: 30']);
      final again = parseHabit(renderHabit(h), stem: 'Morning japa')!;
      expect(renderHabit(again), renderHabit(h));
      expect(again.notes, 'Why I do this.');
      expect(again.vowLabel(now), 'Day 7 of 40 · 2 kept');
    });

    test('a streak survives an open today and skips days not asked for', () {
      final h = Habit('x', start: d(1), weekdays: {1, 3, 5}, log: {d(23), d(21), d(18)});
      expect(h.streak(now), 3);
      expect(h.stateOn(d(24), now), DayState.off);
      expect(h.stateOn(d(25), now), DayState.open);
      h.toggle(d(25));
      expect(h.streak(now), 4);
    });

    test('marking a past day mends the streak', () {
      final h = Habit('x', start: d(20), log: {d(20), d(21), d(23), d(24)});
      expect(h.streak(now), 2);
      expect(h.stateOn(d(22), now), DayState.missed);
      h.toggle(d(22));
      expect((h.streak(now), h.best(now)), (5, 5));
    });

    test('counted, avoided and weekly habits', () {
      final water = Habit('w', start: d(20), goal: 8)..setCount(d(25), 5);
      expect(water.stateOn(d(25), now), DayState.partial);
      water.setCount(d(25), 8);
      expect(water.done(d(25), now), isTrue);
      final no = Habit('n', start: d(20), avoid: true);
      expect(no.streak(now), 6);
      no.toggle(d(24));
      expect((no.streak(now), no.stateOn(d(24), now)), (1, DayState.missed));
      final gym = Habit('g', cadence: Cadence.weekly, target: 2, start: d(1), log: {d(15), d(17), d(22)});
      expect(gym.streak(now), 1);
    });

    test('reminders: not for done days, finished vows or archived notes', () {
      final h = Habit('x', start: d(20), stem: 'x', remind: 20 * 60, log: {d(25)});
      final r = pendingReminders([], [h], now);
      expect(r.first.at, DateTime(2026, 12, 26, 20));
      expect(r.length, 13);
      expect(pendingReminders([], [Habit('v', start: d(1), stem: 'v', remind: 1200, sankalpa: 5)], now), isEmpty);
      final n = Note(stem: 'n', dir: '/v', created: now, type: NoteType.text, reminder: DateTime(2026, 12, 25, 11));
      expect(pendingReminders([n], [], now), hasLength(1));
      expect(pendingReminders([n..archivedFrom = 'x'], [], now), isEmpty);
    });
  });
}
