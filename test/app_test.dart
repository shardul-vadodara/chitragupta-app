import 'dart:async';
import 'dart:io';

import 'package:chitragupta/core/dates.dart';
import 'package:chitragupta/core/habit.dart';
import 'package:chitragupta/core/note.dart';
import 'package:chitragupta/core/threads.dart';
import 'package:chitragupta/main.dart';
import 'package:chitragupta/services/audio.dart';
import 'package:chitragupta/ui/note_card.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/harness.dart';

/// Files are real, so time must really pass between frames.
Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 40; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 4)));
    await t.pump(const Duration(milliseconds: 40));
  }
}

late Harness h;

Future<void> open(WidgetTester t, {Size size = const Size(400, 860), Future<void> Function()? seed}) async {
  t.view
    ..physicalSize = size * 2
    ..devicePixelRatio = 2;
  addTearDown(t.view.reset);
  await t.runAsync(() async {
    h = await Harness.start();
    await seed?.call();
  });
  addTearDown(() => h.dir.deleteSync(recursive: true));
  await t.pumpWidget(ChitraguptaApp(store: h.store, player: PlayerModel(), recorder: RecorderModel(h.notifier)));
  await settle(t);
}

/// Writes a picture when asked to with --update-goldens; otherwise only checks
/// that the screen laid out without errors.
Future<void> shot(WidgetTester t, String name) async {
  final dir = Platform.environment['SHOTS'];
  if (dir != null) await expectLater(find.byType(ChitraguptaApp), matchesGoldenFile('$dir/$name.png'));
  expect(t.takeException(), isNull);
}

Future<void> loadFonts() async {
  final dir = Platform.environment['SHOT_FONTS'];
  if (dir == null) return;
  for (final (family, files) in [
    ('Roboto', ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf']),
    ('MaterialIcons', ['MaterialIcons-Regular.otf']),
    ('Noto Sans Gujarati', ['NotoSansGujarati-Regular.ttf']),
  ]) {
    final l = FontLoader(family);
    for (final f in files) {
      l.addFont(Future.value(ByteData.sublistView(File('$dir/$f').readAsBytesSync())));
    }
    await l.load();
  }
}

Future<void> sample() async {
  final s = h.store, today = dateOnly(DateTime.now());
  final web = ThreadId(ThreadKind.project, 'Shala website'), ravi = ThreadId(ThreadKind.person, 'Ravi');
  final a = await s.addText('Ask for three quotes before the printing starts', to: [web]);
  await s.addText('Second quote is in. Paper is the main cost.', to: [web], refs: [a.stem]);
  final v = await s.addVoice(h.file('a.m4a').path, length: const Duration(seconds: 94));
  await s.update(v, (n) => n.transcript = 'આવતીકાલે સવારે નવ વાગ્યે રવિ સાથે વાત કરવી અને છાપકામ નક્કી કરવું.');
  await s.addMedia([h.file('p.png', png).path, h.file('q.png', png).path], caption: 'Whiteboard from the meeting #planning');
  final c = await s.addText('Interesting read');
  await s.update(c, (n) => n
    ..tags = ['reading']
    ..reminder = DateTime.now().add(const Duration(days: 1)));
  await s.addText('Birthday on 4 March', to: [ravi]);
  await s.addTasks(addDays(today, -1), ['Send invoice']);
  await s.addTasks(today, ['Call the printer', 'Review chapter two', 'Buy milk']);
  await s.updateTask(s.bundle(today)!, s.bundle(today)!.tasks.first, (t) => t.done = true);
  await s.addHabit(Habit('Morning japa', start: addDays(today, -20), sankalpa: 40, log: {for (var i = 1; i < 20; i++) if (i != 6) addDays(today, -i)}, entries: {
    addDays(today, -1): HabitEntry(addDays(today, -1), mood: 4, text: 'Felt steady. Woke before the alarm.'),
    addDays(today, -6): HabitEntry(addDays(today, -6), mood: 2, text: 'Travelling, missed it.'),
  }));
  await s.addHabit(Habit('Water', start: addDays(today, -10), goal: 8, unit: 'glasses', counts: {today: 3, addDays(today, -1): 8}, log: {addDays(today, -1)}));
  await s.addHabit(Habit('Yoga', cadence: Cadence.weekly, target: 3, start: addDays(today, -30), log: {addDays(today, -2), addDays(today, -9)}));
  await s.addHabit(Habit('No sugar', avoid: true, start: addDays(today, -12), slips: {addDays(today, -3)}));
}

void main() {
  setUpAll(loadFonts);
  // No phone underneath: nothing shared, no thumbnails, no players.
  setUp(() {
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('chitragupta/native'), (c) async => c.method.startsWith('take') ? <Object?>[] : null);
    for (final n in ['xyz.luan/audioplayers', 'xyz.luan/audioplayers.global', 'com.llfbandit.record/messages']) {
      m.setMockMethodCallHandler(MethodChannel(n), (_) async => null);
    }
  });

  testWidgets('every tab lays out, on a phone and on the desktop', (t) async {
    await open(t, seed: sample);
    await shot(t, 'today');
    for (final tab in ['Inbox', 'Threads', 'Habits']) {
      await t.tap(find.text(tab).last);
      await settle(t);
      await shot(t, tab.toLowerCase());
    }
    t.view.physicalSize = const Size(2560, 1640);
    await settle(t);
    await shot(t, 'desktop_habits');
    await t.tap(find.text('Threads').first);
    await settle(t);
    await t.tap(find.text('Shala website'));
    await settle(t);
    await shot(t, 'desktop_threads');
  });

  testWidgets('largest text and a small, dark phone', (t) async {
    t.platformDispatcher
      ..textScaleFactorTestValue = 1.6
      ..platformBrightnessTestValue = Brightness.dark;
    addTearDown(t.platformDispatcher.clearAllTestValues);
    await open(t, size: const Size(340, 640), seed: sample);
    await shot(t, 'dark_today');
    for (final tab in ['Inbox', 'Threads', 'Habits']) {
      await t.tap(find.text(tab).last);
      await settle(t);
      await shot(t, 'dark_${tab.toLowerCase()}');
    }
  });

  testWidgets('write a note, choose two, answer both, file the answer', (t) async {
    await open(t);
    await t.tap(find.text('Inbox').last);
    await settle(t);
    for (final s in ['First thought', 'Second thought']) {
      await t.enterText(find.byType(TextField).last, s);
      await t.pump();
      await t.tap(find.byTooltip('Save'));
      await settle(t);
    }
    await t.longPress(find.text('First thought'));
    await t.pump(const Duration(milliseconds: 300));
    await t.tap(find.text('Second thought'));
    await t.pump(const Duration(milliseconds: 300));
    await shot(t, 'selected');
    await t.tap(find.byTooltip('Reply').first);
    await settle(t);
    await shot(t, 'replying');
    await t.enterText(find.byType(TextField).last, 'They fit together');
    await t.pump();
    await t.tap(find.byTooltip('Save'));
    await settle(t);
    final r = h.store.notes.firstWhere((n) => n.body == 'They fit together');
    expect(r.refs.map((s) => h.store.byStem(s)!.body), ['First thought', 'Second thought']);

    await t.tap(find.descendant(of: find.ancestor(of: find.text('They fit together'), matching: find.byType(NoteCard)), matching: find.text('File')));
    await settle(t);
    await t.enterText(find.widgetWithText(TextField, 'Find or create a project, person or event'), 'Book');
    await t.pump();
    await t.tap(find.text('Project “Book”'));
    await t.pump();
    await t.enterText(find.widgetWithText(TextField, 'Add a tag'), 'idea');
    await t.pump();
    await shot(t, 'filing');
    await t.tap(find.text('Save'));
    await settle(t);
    final filed = h.store.byStem(r.stem)!;
    expect((filed.project, filed.tags.single, filed.isInbox), ('Book', 'idea', false));
    expect(find.text('They fit together'), findsNothing);
  });

  testWidgets('swiping a note answers it', (t) async {
    await open(t, seed: () => h.store.addText('Swipe me'));
    await t.tap(find.text('Inbox').last);
    await settle(t);
    await t.drag(find.text('Swipe me'), const Offset(200, 0));
    await settle(t);
    expect(find.byTooltip('Remove reference'), findsOneWidget);
    expect(find.text('Swipe me'), findsNWidgets(2));
  });

  testWidgets('the widget’s Write opens the Inbox ready to type', (t) async {
    var sent = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('chitragupta/native'), (c) async {
      if (c.method == 'takeRecordings') return <Object?>[];
      if (c.method != 'takeShares' || sent) return c.method == 'takeShares' ? <Object?>[] : null;
      sent = true;
      return [
        {'action': 'write'}
      ];
    });
    await open(t);
    expect(find.text('Note or link'), findsOneWidget);
    expect(t.testTextInput.isVisible, isTrue);

    // Again, with the keyboard put away but the field still focused.
    t.testTextInput.hide();
    sent = false;
    await t.binding.defaultBinaryMessenger.handlePlatformMessage(
        'chitragupta/native', const StandardMethodCodec().encodeMethodCall(const MethodCall('shared')), (_) {});
    await settle(t);
    expect(t.testTextInput.isVisible, isTrue);
  });

  testWidgets('an unanswered microphone question does not hold up what comes next', (t) async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const recorder = MethodChannel('com.llfbandit.record/messages');
    var asked = false;
    messenger.setMockMethodCallHandler(recorder, (c) async {
      if (c.method != 'hasPermission') return null;
      asked = true;
      return Completer<bool>().future;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(recorder, null));
    final waiting = ['microphone'];
    messenger.setMockMethodCallHandler(const MethodChannel('chitragupta/native'), (c) async {
      if (!c.method.startsWith('take')) return null;
      if (c.method != 'takeShares' || waiting.isEmpty) return <Object?>[];
      return [
        {'action': waiting.removeAt(0)}
      ];
    });
    await open(t);
    expect(asked, isTrue);
    expect(find.text('Note or link'), findsNothing);

    waiting.add('write');
    await messenger.handlePlatformMessage('chitragupta/native', const StandardMethodCodec().encodeMethodCall(const MethodCall('shared')), (_) {});
    await settle(t);
    expect(find.text('Note or link'), findsOneWidget);
  });

  testWidgets('today: add tasks and tick one', (t) async {
    await open(t);
    await t.enterText(find.widgetWithText(TextField, 'Add a task'), 'Pay rent');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await settle(t);
    await t.tap(find.text('Pay rent'));
    await settle(t);
    expect(h.store.bundle(DateTime.now())!.tasks.single.done, isTrue);
    expect(find.text('1 of 1 done'), findsOneWidget);
  });

  testWidgets('habits: mark and write about a past day', (t) async {
    final today = dateOnly(DateTime.now());
    await open(t, seed: () => h.store.addHabit(Habit('Japa', start: addDays(today, -40))));
    await t.tap(find.text('Habits').last);
    await settle(t);
    await t.tap(find.bySemanticsLabel(RegExp('^Yesterday')));
    await settle(t);
    await t.tap(find.bySemanticsLabel(RegExp(r'^Japa, Yesterday')));
    await settle(t);
    expect(h.store.habits.single.log, {addDays(today, -1)});
    await t.tap(find.byTooltip('Write about yesterday'));
    await settle(t);
    await t.enterText(find.widgetWithText(TextField, 'What happened?'), 'Quiet morning');
    await t.tap(find.bySemanticsLabel('Good'));
    await t.pump();
    await shot(t, 'habit_day');
    // Dragged or tapped away, not saved by the button: it must still be kept.
    await t.tapAt(const Offset(200, 20));
    await settle(t);
    final e = h.store.habits.single.entries[addDays(today, -1)]!;
    expect((e.text, e.mood), ('Quiet morning', 4));
    await t.tap(find.text('Japa'));
    await settle(t);
    await shot(t, 'habit');
    expect(find.text('Quiet morning'), findsWidgets);
  });

  testWidgets('a note is edited in place and saved on leaving', (t) async {
    await open(t, seed: () => h.store.addMedia([h.file('p.png', png).path], caption: 'Old'));
    await t.tap(find.text('Inbox').last);
    await settle(t);
    await t.tap(find.text('Old'));
    await settle(t);
    await t.enterText(find.widgetWithText(TextField, 'Caption'), 'New caption');
    await shot(t, 'note');
    await t.pageBack();
    await settle(t);
    final n = h.store.notes.single;
    expect((n.type, n.bodyParts.text, n.bodyParts.images.length), (NoteType.photo, 'New caption', 1));
  });

  testWidgets('a clipped article reads well', (t) async {
    await open(t, seed: () async {
      final n = await h.store.addText('A good one');
      File(n.path).writeAsStringSync('---\ntitle: "On keeping records"\ncreated: 2026-12-20T10:00:00\ntype: clip\nsource: "https://example.com/a"\nsite: "Example"\nproject: "[[Inbox]]"\n---\n\n'
          '## Note\n### Why write\nBecause *memory* fades, as [this](https://example.com) says.\n\n> A quote\n\n- one\n- two\n\n| a | b |\n| --- | --- |\n| 1 | 2 |\n');
      await h.store.refresh();
    });
    await t.tap(find.text('Inbox').last);
    await settle(t);
    await t.tap(find.text('On keeping records'));
    await settle(t);
    await shot(t, 'article');
  });
}
