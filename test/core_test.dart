import 'dart:convert';

import 'package:chitragupta/core/suggest.dart';
import 'package:chitragupta/core/repeat.dart';
import 'package:chitragupta/core/dates.dart';
import 'package:chitragupta/core/sticky.dart';
import 'package:chitragupta/core/meeting.dart';
import 'package:chitragupta/core/filter.dart';
import 'package:chitragupta/core/habit.dart';
import 'package:chitragupta/core/links.dart';
import 'package:chitragupta/core/note.dart';
import 'package:chitragupta/core/reminder_plan.dart';
import 'package:chitragupta/core/tasks.dart';
import 'package:chitragupta/core/template.dart';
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

  test('template placeholders', () {
    final at = DateTime(2027, 3, 4, 15, 5);
    String f(String s) => Template.fillIn(s, at, 'Plan');
    expect(f('{{title}} {{date}} {{ time }}'), 'Plan 2027-03-04 15:05');
    expect(f('{{date:dddd, D MMMM YY}} {{time:h:mm a}} {{date:[Day] DD}}'), 'Thursday, 4 March 27 3:05 pm Day 04');
    expect(f('{{other}} {date}'), '{{other}} {date}');
  });

  test('links', () {
    expect(linkNames(['[[A|x]]', '[[B#h]]']), ['A', 'B']);
    expect(firstUrl('see https://youtu.be/dQw4w9WgXcQ?si=1).')!.host, 'youtu.be');
    expect(firstUrl('nothing'), isNull);
  });

  test('links in running text', () {
    const t = 'Ask [[Ravi]] and [[TN 1|the quote]], see [[Book/Notes#Part]], ![[p.png]] [[deck.pdf]]';
    expect(textLinks(t).map((l) => (l.target, l.label, t.substring(l.labelStart, l.labelStart + l.label.length))),
        [('Ravi', 'Ravi', 'Ravi'), ('TN 1', 'the quote', 'the quote'), ('Notes', 'Book/Notes', 'Book/Notes')]);
    expect(plainLinks('Ask [[Ravi]] about [[TN 1|it]].'), 'Ask Ravi about it.');
    expect(noteLink('TN 1', 'a [b] | c'), '[[TN 1|a b c]]');
    final n = parseNote('---\ntype: text\n---\n## Note\nAsk [[રવિ]] today\n', dir: 'd', stem: 's', fallback: DateTime(2026))!;
    expect((n.mentions.single, n.label), ('રવિ', 'Ask રવિ today'));
  });

  group('filters', () {
    final now = DateTime(2026, 12, 31, 9);
    Note at(DateTime d, {NoteType type = NoteType.text, List<String> people = const [], String? project, String body = '', List<String> tags = const []}) =>
        Note(stem: 's', dir: 'd', created: d, type: type, people: people, project: project, body: body, tags: tags);
    final ravi = ThreadId(ThreadKind.person, 'Ravi'), book = ThreadId(ThreadKind.project, 'Book');

    test('every condition narrows', () {
      final f = NoteFilter(threads: {ravi, book}, tags: {'Work'}, days: 30, types: {NoteType.voice});
      Note n({List<String> people = const ['ravi'], String body = '#work', int day = 2, NoteType type = NoteType.voice}) => at(DateTime(2026, 12, day), type: type, people: people, project: 'Book', body: body);
      expect(f.matches(n(), now), isTrue);
      expect(f.matches(n(people: []), now), isFalse);
      expect(f.matches(n(body: ''), now), isFalse);
      expect(f.matches(n(day: 1), now), isFalse, reason: 'thirty days, today included, begin on the 2nd');
      expect(f.matches(n(type: NoteType.text), now), isFalse);
    });

    test('both ends of a range count', () {
      final f = NoteFilter(from: DateTime(2026, 3, 4), to: DateTime(2026, 3, 5));
      expect([3, 4, 5, 6].map((d) => f.matches(at(DateTime(2026, 3, d, 23, 59)), now)), [false, true, true, false]);
    });

    test('come back from the file as they were', () {
      final f = NoteFilter(words: 'quote', threads: {ravi}, tags: {'છાપકામ'}, from: DateTime(2026, 1, 2), starred: true, types: {NoteType.photo, NoteType.video});
      final back = NoteFilter.parse(jsonDecode(jsonEncode(f.toJson())) as Map);
      expect(back.toJson(), f.toJson());
      expect(back.describe(), 'Ravi · #છાપકામ · Photos and videos · Starred · Since 2 Jan 2026 · “quote”');
      expect(const NoteFilter().isEmpty && !f.isEmpty, isTrue);
    });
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

  group('repeats', () {
    final now = DateTime(2026, 12, 20, 12); // a Sunday
    DateTime? next(String rule, DateTime from, [DateTime? at]) => Repeat.parse(rule)?.next(from, at ?? now);

    test('fall on the right day', () {
      expect(next('every day', DateTime(2026, 12, 20, 9)), DateTime(2026, 12, 21, 9));
      expect(next('every day', DateTime(2026, 12, 1, 18)), DateTime(2026, 12, 20, 18), reason: 'later today, however late it was ticked');
      expect(next('every weekday', DateTime(2026, 12, 18, 9)), DateTime(2026, 12, 21, 9));
      expect(next('every week on Monday, Thursday', DateTime(2026, 12, 21, 9)), DateTime(2026, 12, 24, 9));
      expect(next('every 2 weeks', DateTime(2026, 12, 18, 9)), DateTime(2027, 1, 1, 9));
      expect(next('every year', DateTime(2024, 2, 29, 9), DateTime(2026, 1, 1)), DateTime(2026, 2, 28, 9));
    });

    test('the last day of a month comes back to the 31st', () {
      final rule = Repeat.parse('every month')!.startingAt(DateTime(2027, 1, 31, 9));
      expect(rule.rule, 'every month on the 31st');
      final feb = rule.next(DateTime(2027, 1, 31, 9), DateTime(2027, 1, 31, 10));
      expect(feb, DateTime(2027, 2, 28, 9));
      expect(rule.next(feb, feb), DateTime(2027, 3, 31, 9));
    });

    test('a rule this app does not know stays as words', () {
      const line = '- [ ] Pay rent 🔁 every blue moon ⏰ 2026-12-20 09:00';
      final t = parseTasks(line).single;
      expect((t.repeat, t.text), (null, 'Pay rent 🔁 every blue moon'));
      expect(mergeTasks(line, [t]), line);
      for (final r in ['every 0 days', 'every week on Funday', 'every month on the 40th', 'every day when done']) {
        expect(Repeat.parse(r), isNull, reason: r);
      }
    });

    test('ticking leaves the next turn; unticking takes it back', () {
      final tasks = parseTasks('- [ ] Water plants 🔁 every day ⏰ 2026-12-20 09:00-09:15');
      final after = tick(tasks, tasks.single, true, now);
      expect(mergeTasks('- [ ] Water plants 🔁 every day ⏰ 2026-12-20 09:00-09:15', after),
          '- [x] Water plants 🔁 every day ⏰ 2026-12-20 09:00-09:15\n- [ ] Water plants 🔁 every day ⏰ 2026-12-21 09:00-09:15');
      expect(tick(after, after.first, false, now), hasLength(1));
    });

    test('ring again even if never ticked', () {
      final n = Note(stem: 'a', dir: '/v', created: now, type: NoteType.todo, tasks: [Task('Water', due: DateTime(2026, 12, 18, 9), repeat: Repeat.parse('every day'))]);
      final r = pendingReminders([n], [], now);
      expect(r.first.at, DateTime(2026, 12, 21, 9));
      expect({for (final x in r) x.id}, hasLength(r.length));
    });
  });

  group('meetings', () {
    test('are kept in properties of their own', () {
      final n = Note(stem: 'TN 1', dir: '/v', created: DateTime(2026, 12, 20, 9), type: NoteType.text, title: 'Call with Asha', people: ['Asha'])
        ..meeting = Meeting(DateTime(2026, 12, 21, 15), minutes: 45, call: true, join: '+91 98250 00000')
        ..reminder = DateTime(2026, 12, 21, 9)
        ..repeat = Repeat.parse('every week');
      final text = renderNote(n), back = parseNote(text, dir: '/v', stem: 'TN 1', fallback: DateTime(2020))!;
      expect((back.meeting!.at, back.meeting!.minutes, back.meeting!.call, back.meeting!.remind, back.meeting!.join), (DateTime(2026, 12, 21, 15), 45, true, 10, '+91 98250 00000'));
      expect(back.repeat!.rule, 'every week');
      expect(renderNote(back), text);
      back.meeting = null;
      expect(renderNote(back), isNot(contains('meeting')));
    });

    test('the button opens only the web or the dialler', () {
      Uri? uri(String s) => Meeting(DateTime(2026), join: Meeting.joinFrom(s)).uri;
      expect('${uri('Join here: https://meet.example/abc, at 3')}', 'https://meet.example/abc');
      expect('${uri('+91 98250-00000')}', 'tel:+919825000000');
      expect(uri('javascript:alert(1)'), isNull);
      expect(uri('file:///etc/passwd'), isNull);
      expect(uri('Room 4'), isNull);
    });

    test('remind before the start, with the button', () {
      final now = DateTime(2026, 12, 21, 9);
      Note at(int? remind) => Note(stem: 'a', dir: '/v', created: now, type: NoteType.text, title: 'Budget', people: ['Asha'], meeting: Meeting(DateTime(2026, 12, 21, 15), remind: remind, join: 'https://meet.example/a'));
      final r = pendingReminders([at(10)], [], now).single;
      expect((r.at, r.title, r.body, r.button), (DateTime(2026, 12, 21, 14, 50), 'Budget', 'Meeting at 3:00 PM · Asha', 'Join'));
      expect(pendingReminders([at(null)], [], now), isEmpty);
    });
  });

  group('sticky notes', () {
    final now = DateTime(2027, 1, 2, 12);
    Note note(Sticky? s) => Note(stem: 'TN 1', dir: '/v', created: now, type: NoteType.text, title: 'Car insurance')..sticky = s;

    test('are kept in properties of their own', () {
      final s = Sticky(renewal: true, due: DateTime(2027, 3, 4), every: Repeat.parse('every year'), remind: const [30, 7, 1], colour: 'pink');
      final text = renderNote(note(s)), back = parseNote(text, dir: '/v', stem: 'TN 1', fallback: now)!;
      expect(text, contains('sticky: renewal\nsticky_due: 2027-03-04\nsticky_repeat: "every year"\nsticky_remind: [30, 7, 1]\nsticky_color: pink\n'));
      expect((back.sticky!.renewal, back.sticky!.due, back.sticky!.every!.rule, back.sticky!.colour), (true, DateTime(2027, 3, 4), 'every year', 'pink'));
      expect(renderNote(back), text);
      back.sticky = null;
      expect(renderNote(back), isNot(contains('sticky')));
      final goal = parseNote('---\ntype: text\nsticky: Goal\nsticky_color: mauve\nsticky_due: soon\n---\n', dir: '/v', stem: 'g', fallback: now)!.sticky!;
      expect((goal.renewal, goal.colour, goal.due), (false, 'green', null));
      expect(parseNote('---\ntype: text\nsticky: true\n---\n', dir: '/v', stem: 'g', fallback: now)!.sticky, isNull, reason: 'not ours');
    });

    test('renewing early, late and once', () {
      DateTime? next(DateTime due, String? rule, DateTime on) => Sticky(renewal: true, due: due, every: Repeat.parse(rule)).finish(on).due;
      expect(next(DateTime(2027, 3, 4), 'every year', DateTime(2027, 2, 10, 18)), DateTime(2028, 3, 4), reason: 'paid early');
      expect(next(DateTime(2027, 3, 4), 'every year', DateTime(2027, 3, 4, 18)), DateTime(2028, 3, 4), reason: 'on the day');
      expect(next(DateTime(2026, 12, 20), 'every 3 months', now), DateTime(2027, 3, 20), reason: 'late');
      expect(next(DateTime(2027, 1, 31), 'every month on the 31st', now), DateTime(2027, 2, 28));
      final once = Sticky(renewal: true, due: DateTime(2027, 3, 4)).finish(now);
      expect((once.done, once.due), (DateTime(2027, 1, 2), DateTime(2027, 3, 4)));
      expect(const Sticky(monthly: true).finish(now).done, DateTime(2027, 1, 2));
    });

    test('say how long is left, and the pressing come first', () {
      Sticky due(int days, {bool renewal = true, List<int> remind = const [30]}) => Sticky(renewal: renewal, due: addDays(dateOnly(now), days), remind: remind);
      expect([for (final d in [-1, 0, 1, 12, 100, 1500]) due(d).left(now)], ['1 day overdue', 'Due today', 'Due tomorrow', '12 days left', '3 months left', '4 years left']);
      expect([due(-1), due(30), due(31), due(80, remind: [90])].map((s) => s.state(now)), [StickyState.late, StickyState.near, StickyState.calm, StickyState.near]);
      final far = due(200), near = due(5), goal = due(300, renewal: false), open = const Sticky();
      expect([far, open, goal, near]..sort((a, b) => Sticky.order(a, b, now)), [near, goal, open, far]);
    });

    test('remind ahead at nine, and a goal on the first', () {
      List<PendingReminder> of(Sticky s) => pendingReminders([note(s)], [], now);
      final r = of(Sticky(renewal: true, due: DateTime(2027, 1, 12), remind: const [30, 7, 1, 0]));
      expect(r.map((r) => (r.at, r.body)), [
        (DateTime(2027, 1, 5, 9), 'Renew in 7 days, by 12 Jan 2027'),
        (DateTime(2027, 1, 11, 9), 'Renew tomorrow'),
        (DateTime(2027, 1, 12, 9), 'Renew today'),
      ]);
      expect({for (final x in r) x.id}, hasLength(3));
      expect(of(const Sticky(monthly: true)).first.at, DateTime(2027, 2, 1, 9));
      expect(of(Sticky(monthly: true, done: now)), isEmpty);
    });
  });

  test('suggested tasks: read from the answer, wrong dates dropped', () {
    final now = DateTime(2026, 12, 20, 12);
    final list = parseSuggestions('<think>{hm}</think>```json\n{"tasks":[{"text":"રવિને ફોન કરવો","due":"2026-12-21T09:00"},{"text":"Send bill","due":"2020-01-01T09:00"},{"text":"send bill","due":null},{"text":"  "},7]}\n```', now);
    expect(list, [(text: 'રવિને ફોન કરવો', due: DateTime(2026, 12, 21, 9)), (text: 'Send bill', due: null)]);
    expect(parseSuggestions('{"tasks":[]}', now), isEmpty);
    expect(() => parseSuggestions('Sorry', now), throwsFormatException);
  });
}
