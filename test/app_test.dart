import 'dart:async';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart';
import 'package:chitragupta/core/meeting.dart';
import 'package:chitragupta/core/repeat.dart';
import 'package:chitragupta/core/sticky.dart';
import 'package:chitragupta/services/speech.dart';
import 'package:chitragupta/core/dates.dart';
import 'package:chitragupta/core/habit.dart';
import 'package:chitragupta/core/note.dart';
import 'package:chitragupta/core/threads.dart';
import 'package:chitragupta/main.dart';
import 'package:chitragupta/services/audio.dart';
import 'package:chitragupta/ui/media.dart';
import 'package:chitragupta/ui/mentions.dart';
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

/// For what takes many file steps, one after another.
Future<void> until(WidgetTester t, bool Function() done) async {
  for (var i = 0; i < 20 && !done(); i++) {
    await settle(t);
  }
  await settle(t);
}

late Harness h;

Future<void> open(WidgetTester t, {Size size = const Size(400, 860), Future<void> Function()? seed, Speech Function(Directory)? speech}) async {
  t.view
    ..physicalSize = size * 2
    ..devicePixelRatio = 2;
  addTearDown(t.view.reset);
  await t.runAsync(() async {
    h = await Harness.start(speech: speech);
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

  test('a finished link behaves as one letter', () {
    const link = 'Ask [[Ravi]] now', end = 12;
    TextEditingValue v(String t, int at) => TextEditingValue(text: t, selection: TextSelection.collapsed(offset: at));
    TextEditingValue go(TextEditingValue a, TextEditingValue b) => LinkController.whole(a, b);
    expect(go(v(link, end), v('Ask [[Ravi] now', end - 1)), v('Ask  now', 4), reason: 'backspace after it');
    expect(go(v(link, 4), v('Ask [Ravi]] now', 4)), v('Ask  now', 4), reason: 'delete before it');
    expect(go(v(link, end), v(link, end - 1)).selection.baseOffset, 4, reason: 'left arrow');
    expect(go(v(link, 4), v(link, 5)).selection.baseOffset, end, reason: 'right arrow');
    expect(go(v(link, 0), v(link, 10)).selection.baseOffset, end, reason: 'a tap at the end of the name');
    expect(go(v(link, end), v('Ask [[Ravi]], now', end + 1)), v('Ask [[Ravi]], now', end + 1), reason: 'typing after it');
    expect(mentionAt(v('call @ra', 8)), (5, 'ra'));
    expect(mentionAt(v('mail a@b', 8)), isNull);
    expect(mentionAt(v('@Ravi Sh', 8)), (0, 'Ravi Sh'));
  });

  testWidgets('mention someone, and find it from their thread', (t) async {
    await open(t, seed: sample);
    await t.tap(find.text('Inbox').last);
    await settle(t);
    await t.enterText(find.byType(TextField).last, 'Ask @ra');
    await settle(t);
    await shot(t, 'mention');
    await t.tap(find.widgetWithText(ListTile, 'Ravi'));
    await t.pump();
    await t.enterText(find.byType(TextField).last, 'Ask [[Ravi]] about the paper');
    await settle(t);
    await shot(t, 'mentioned');
    await t.tap(find.byTooltip('Save'));
    await settle(t);
    final n = h.store.notes.first;
    expect((n.body, n.isInbox), ('Ask [[Ravi]] about the paper', true));
    expect(find.textContaining('[['), findsNothing);
    await shot(t, 'mention_card');
    await t.tap(find.text('Threads').last);
    await settle(t);
    await t.tap(find.widgetWithText(ListTile, 'Ravi'));
    await settle(t);
    await shot(t, 'mention_thread');
    await t.tap(find.text('Mentioned in 1 other note'));
    await settle(t);
    await t.tap(find.textContaining('about the paper', findRichText: true));
    await settle(t);
    await shot(t, 'mention_note');
    expect(find.widgetWithText(ActionChip, 'Ravi'), findsOneWidget);
  });

  testWidgets('a new name is created where it is mentioned', (t) async {
    await open(t);
    await t.tap(find.text('Inbox').last);
    await settle(t);
    await t.enterText(find.byType(TextField).last, 'Met @Meena');
    await settle(t);
    await t.tap(find.text('Person “Meena”'));
    await settle(t);
    await t.tap(find.byTooltip('Save'));
    await settle(t);
    expect(h.store.notes.single.body, 'Met [[Meena]]');
    expect(h.store.mentionsOf(ThreadId(ThreadKind.person, 'Meena')), hasLength(1));
  });

  testWidgets('narrow a search, keep it, change it, delete it', (t) async {
    await open(t, seed: sample);
    await t.tap(find.byTooltip('Search').first);
    await settle(t);
    await t.tap(find.text('Filed under'));
    await settle(t);
    await shot(t, 'pick_thread');
    await t.tap(find.widgetWithText(ListTile, 'Shala website').last);
    await settle(t);
    await t.dragUntilVisible(find.text('Date'), find.text('Filed under'), const Offset(-60, 0));
    await t.ensureVisible(find.text('Date'));
    await settle(t);
    await t.tap(find.text('Date'));
    await settle(t);
    await t.tap(find.text('Last 30 days'));
    await settle(t);
    expect(find.text('2 notes'), findsOneWidget);
    await shot(t, 'filtered');
    await t.tap(find.text('Save view'));
    await settle(t);
    await t.enterText(find.widgetWithText(TextField, 'Name'), 'Website this month');
    await t.pump();
    await t.tap(find.widgetWithText(FilledButton, 'Save'));
    await settle(t);
    await t.pageBack();
    await settle(t);
    await t.tap(find.text('Threads').last);
    await settle(t);
    await shot(t, 'views');
    await t.tap(find.text('Website this month'));
    await settle(t);
    await shot(t, 'view');
    await t.tap(find.byTooltip('Change filters'));
    await settle(t);
    await t.enterText(find.byType(TextField).first, 'quotes');
    await settle(t);
    expect(find.text('1 note'), findsOneWidget);
    await t.tap(find.text('Update view'));
    await settle(t);
    await t.tap(find.widgetWithText(FilledButton, 'Save'));
    await settle(t);
    expect(h.store.views.single.filter.words, 'quotes');
    expect(find.text('Website this month'), findsOneWidget);
    await t.tap(find.byTooltip('Delete view'));
    await settle(t);
    expect(h.store.views, isEmpty);
    await t.tap(find.text('Undo'));
    await settle(t);
    expect(h.store.views.single.name, 'Website this month');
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

  testWidgets('a category is made, used, changed and deleted', (t) async {
    await open(t, seed: () => h.store.addText('Trip plan'));
    addTearDown(() => categories = const []);
    await t.tap(find.text('Threads').last);
    await settle(t);
    await shot(t, 'category_row');
    await t.ensureVisible(find.byTooltip('New category'));
    await settle(t);
    await t.tap(find.byTooltip('New category'));
    await settle(t);
    await t.enterText(find.widgetWithText(TextField, 'Name'), 'people');
    await t.pump();
    await t.tap(find.text('Create category'));
    await t.pump();
    expect(find.textContaining('already there'), findsOneWidget);
    await t.enterText(find.widgetWithText(TextField, 'Name'), 'Place');
    await t.tap(find.byTooltip('Icon: place'));
    await settle(t);
    await shot(t, 'category_new');
    await t.tap(find.text('Create category'));
    await until(t, () => categories.isNotEmpty);
    await shot(t, 'category_empty');
    await t.tap(find.text('New thread'));
    await settle(t);
    await shot(t, 'category_thread');
    await t.enterText(find.widgetWithText(TextField, 'Name'), 'Somnath');
    await t.tap(find.text('Create Place'));
    await until(t, () => h.store.threads.isNotEmpty);
    await t.pageBack();
    await settle(t);

    await t.tap(find.text('Inbox').last);
    await settle(t);
    await t.tap(find.text('File'));
    await settle(t);
    await t.tap(find.widgetWithText(FilterChip, 'Somnath'));
    await t.pump();
    await t.enterText(find.byType(TextField).hitTestable().first, 'Dwarka');
    await settle(t);
    await shot(t, 'category_file');
    await t.tap(find.text('Place “Dwarka”'));
    await settle(t);
    await t.tap(find.text('Save'));
    await until(t, () => h.store.inbox.isEmpty);
    expect(threadsOf(h.store.notes.single).map((t) => t.name), ['Somnath', 'Dwarka']);

    await t.tap(find.text('Threads').last);
    await settle(t);
    await shot(t, 'category_threads');
    await t.ensureVisible(find.text('Projects'));
    await t.drag(find.text('Projects'), const Offset(300, 0));
    await settle(t);
    final at = t.getCenter(find.text('Projects')).dx;
    await t.drag(find.text('Projects'), const Offset(-60, 0), kind: PointerDeviceKind.mouse);
    await settle(t);
    expect(t.getCenter(find.text('Projects')).dx, lessThan(at), reason: 'a mouse moves the row');
    await t.ensureVisible(find.byTooltip('Edit category'));
    await settle(t);
    await t.tap(find.byTooltip('Edit category'));
    await settle(t);
    await t.tap(find.byTooltip('Delete category'));
    await until(t, () => categories.isEmpty);
    expect(find.text('Somnath'), findsNothing);
    await t.tap(find.text('Undo'));
    await until(t, () => categories.isNotEmpty);
    expect(find.text('Somnath'), findsOneWidget);
    await shot(t, 'category_back');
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
    await until(t, () => h.store.notes.single.bodyParts.text == 'New caption');
    final n = h.store.notes.single;
    expect((n.type, n.bodyParts.text, n.bodyParts.images.length), (NoteType.photo, 'New caption', 1));
  });

  group('pasting', () {
    late List<String> copied, sent;
    const native = MethodChannel('chitragupta/native'), folders = MethodChannel('plugins.flutter.io/path_provider');

    void clipboard(WidgetTester t) {
      copied = [];
      sent = [];
      final m = t.binding.defaultBinaryMessenger;
      m.setMockMethodCallHandler(folders, (_) async => h.dir.path);
      m.setMockMethodCallHandler(native, (c) async {
        if (c.method == 'copyPhoto') sent.add(c.arguments as String);
        return switch (c.method) { 'hasPasted' => copied.isNotEmpty, 'pasted' => copied, 'copyPhoto' => true, _ => null };
      });
      m.setMockMethodCallHandler(SystemChannels.platform, (c) async => switch (c.method) {
            'Clipboard.getData' => {'text': 'only words'},
            'Clipboard.hasStrings' => {'value': true},
            _ => null,
          });
      addTearDown(() {
        for (final c in [folders, native, SystemChannels.platform]) {
          m.setMockMethodCallHandler(c, null);
        }
      });
    }

    Future<void> ctrlV(WidgetTester t) async {
      await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await t.sendKeyEvent(LogicalKeyboardKey.keyV);
      await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settle(t);
    }

    testWidgets('a photo, with Ctrl+V, from the menu and from +', (t) async {
      await open(t);
      clipboard(t);
      await t.tap(find.text('Inbox').last);
      await settle(t);
      await t.tap(find.byType(TextField).last);
      await settle(t);
      await ctrlV(t);
      expect(find.text('only words'), findsOneWidget);
      await t.enterText(find.byType(TextField).last, 'Seen today');
      copied = [h.file('a.png', png).path];
      await ctrlV(t);
      expect(find.byType(MediaPreviewPage), findsOneWidget);
      // Another beside it, from the caption.
      await t.tap(find.byType(TextField).last);
      copied = [h.file('b.png', png).path];
      await ctrlV(t);
      await shot(t, 'paste_preview');
      await t.tap(find.widgetWithText(FilledButton, 'Inbox'));
      await settle(t);
      final n = h.store.notes.single;
      expect(n.bodyParts.images, hasLength(2));
      expect(n.bodyParts.text, 'Seen today');

      await t.longPress(find.byType(TextField).last);
      await settle(t);
      expect(find.text('Paste'), findsOneWidget);
      await shot(t, 'paste_menu');
      await t.tap(find.text('Paste'));
      await settle(t);
      expect(find.byType(MediaPreviewPage), findsOneWidget);
      await t.tap(find.byType(CloseButton));
      await settle(t);
      await t.tap(find.byTooltip('Attach or add'));
      await settle(t);
      await t.tap(find.text('Paste'));
      await settle(t);
      expect(find.byType(MediaPreviewPage), findsOneWidget);
      copied = [];
    });

    testWidgets('into a note, keeping the words typed so far', (t) async {
      await open(t, seed: () => h.store.addText('Plan'));
      clipboard(t);
      await t.tap(find.text('Inbox').last);
      await settle(t);
      await t.tap(find.text('Plan'));
      await settle(t);
      await t.enterText(find.widgetWithText(TextField, 'Plan').last, 'Plan for May');
      copied = [h.file('a.png', png).path];
      await ctrlV(t);
      await until(t, () => h.store.notes.single.bodyParts.images.isNotEmpty);
      await shot(t, 'paste_note');
      final n = h.store.notes.single;
      expect(n.bodyParts.text, 'Plan for May');
      expect(n.bodyParts.images, hasLength(1));
    });

    testWidgets('a photo is copied out', (t) async {
      await open(t, seed: () => h.store.addMedia([h.file('a.png', png).path]));
      clipboard(t);
      await t.tap(find.text('Inbox').last);
      await settle(t);
      await t.tap(find.byType(PhotoGrid));
      await settle(t);
      await t.tap(find.byTooltip('Copy photo'));
      await settle(t);
      expect(File(sent.single).existsSync(), isTrue);
      expect(find.text('Photo copied'), findsOneWidget);
    });
  });

  testWidgets('a template: saved from a note, used from +', (t) async {
    await open(t, seed: () => h.store.addText('Attended by\n\nDecided'));
    await t.tap(find.text('Inbox').last);
    await settle(t);
    await t.tap(find.textContaining('Attended by'));
    await settle(t);
    await t.tap(find.byType(PopupMenuButton<String>).last);
    await settle(t);
    await t.tap(find.text('Save as template'));
    await settle(t);
    await t.enterText(find.byType(TextField).last, 'Meeting');
    await settle(t);
    await t.tap(find.text('Save'));
    await settle(t);
    await t.pageBack();
    await settle(t);
    expect(h.store.notes, hasLength(1));
    await t.pump(const Duration(seconds: 5)); // the message has gone
    await settle(t);
    await t.tap(find.byTooltip('Attach or add'));
    await settle(t);
    await shot(t, 'more');
    await t.tap(find.text('Template'));
    await settle(t);
    await shot(t, 'templates');
    await t.tap(find.text('Meeting'));
    await settle(t);
    await shot(t, 'from_template');
    expect(h.store.notes, hasLength(2));
    expect(h.store.notes.every((n) => n.bodyParts.text == 'Attended by\n\nDecided'), isTrue);
  });

  testWidgets('on this device: set up from a recording, and heard again', (t) async {
    await open(t, speech: Harness.hears(ready: false), seed: () async {
      await h.store.addVoice(h.file('a.m4a').path, length: const Duration(seconds: 42));
    });
    await t.tap(find.text('Inbox').last);
    await settle(t);
    await t.tap(find.byTooltip('Transcribe'));
    await settle(t);
    expect(find.text('Turn recordings into text'), findsOneWidget);
    await t.tap(find.byType(DropdownButtonFormField<String>));
    await settle(t);
    await t.tap(find.text('ગુજરાતી · Gujarati').last);
    await settle(t);
    expect(find.text('Download Gujarati · 40 MB'), findsOneWidget);
    await shot(t, 'speech_setup');
    for (final f in [Speech.vad, Speech.languages['gu']!.file]) {
      h.store.speech!.place(f).createSync(recursive: true);
    }
    await t.tapAt(const Offset(200, 20));
    await settle(t);
    await t.tap(find.byTooltip('Transcribe'));
    await until(t, () => h.store.notes.single.transcript == 'સાંભળ્યું (gu)');
    await settle(t);
    await t.tap(find.byTooltip('Settings'));
    await settle(t);
    await t.ensureVisible(find.text('Gujarati is ready'));
    await settle(t);
    await shot(t, 'speech_settings');
    await t.ensureVisible(find.text('Sarvam'));
    await settle(t);
    await t.tap(find.text('Sarvam'));
    await settle(t);
    expect(h.store.settings.onDevice, isFalse);
    await shot(t, 'speech_sarvam');
    await t.pageBack();
    await settle(t);

    await t.tap(find.textContaining('સાંભળ્યું').first);
    await settle(t);
    await t.tap(find.byType(PopupMenuButton<String>).last);
    await settle(t);
    await t.tap(find.text('Transcribe again'));
    await settle(t);
    await shot(t, 'speech_again');
    await t.tap(find.text('ਪੰਜਾਬੀ · Punjabi'));
    await until(t, () => h.store.notes.single.transcript == 'સાંભળ્યું (pa)');
    await settle(t);
    await t.tap(find.text('Undo'));
    await until(t, () => h.store.notes.single.transcript == 'સાંભળ્યું (gu)');
  });

  testWidgets('ready-made templates: hidden, customised and used', (t) async {
    await open(t);
    await t.tap(find.text('Inbox').last);
    await settle(t);
    Future<void> sheet() async {
      await t.tap(find.byTooltip('Attach or add'));
      await settle(t);
      await t.ensureVisible(find.text('Template'));
      await t.tap(find.text('Template'));
      await settle(t);
    }

    Future<void> option(String name, String what) async {
      await t.ensureVisible(find.byTooltip('Options for $name'));
      await settle(t);
      await t.tap(find.byTooltip('Options for $name'));
      await settle(t);
      await t.tap(find.text(what));
      await settle(t);
    }

    await sheet();
    await shot(t, 'ready_made');
    await option('Decision', 'Hide');
    expect(find.text('Decision'), findsNothing);
    await t.ensureVisible(find.text('Show 1 hidden'));
    await t.tap(find.text('Show 1 hidden'));
    await settle(t);
    expect(find.text('Decision'), findsOneWidget);
    await option('Daily review', 'Customise');
    await shot(t, 'template_editor');
    await t.enterText(find.byType(TextField).last, 'Japa done:\n\n- [ ] Read one chapter');
    await t.pump();
    await t.tap(find.byType(CloseButton));
    await settle(t);
    await t.tap(find.text('Keep editing'));
    await settle(t);
    await t.tap(find.text('Save'));
    await settle(t);
    expect(find.text('Daily review'), findsOneWidget, reason: 'the copy stands in its place');
    await option('Daily review', 'Edit');
    await t.tap(find.byType(CloseButton));
    await settle(t);
    await t.tap(find.text('Daily review'));
    await until(t, () => h.store.notes.length == 1);
    await settle(t);
    final n = h.store.notes.single;
    expect([n.title.startsWith('Daily review '), n.body, n.tasks.single.text], [true, 'Japa done:', 'Read one chapter']);
    await shot(t, 'ready_note');
  });

  testWidgets('calendar: any day’s notes, dues and habits', (t) async {
    final now = DateTime.now(), later = DateTime(now.year, now.month + 1, 10, 11);
    await open(t, seed: () async {
      final n = await h.store.addText('Written today');
      await h.store.update(n, (n) => n.reminder = later);
      await h.store.addHabit(Habit('Walk', start: DateTime(now.year, now.month, now.day)));
    });
    await t.tap(find.text('Today').last);
    await settle(t);
    await t.tap(find.byTooltip('Open the calendar'));
    await settle(t);
    expect(find.text('Written today'), findsOneWidget);
    expect(find.text('Walk'), findsOneWidget);
    await shot(t, 'calendar');
    await t.tap(find.byTooltip('Next month'));
    await settle(t);
    await t.tap(find.text('10'));
    await settle(t);
    expect(find.text('Due'), findsOneWidget);
    expect(find.text(clock(later)), findsOneWidget);
    expect(find.text('Walk'), findsNothing);
    await shot(t, 'calendar_later');
    await t.tap(find.text('Today').last);
    await settle(t);
    expect(find.text('Walk'), findsOneWidget);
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

  testWidgets('plan a call from +, and see it on Today', (t) async {
    await open(t);
    await t.tap(find.text('Inbox').last);
    await settle(t);
    await t.tap(find.byTooltip('Attach or add'));
    await settle(t);
    await t.ensureVisible(find.text('Meeting or call'));
    await t.tap(find.text('Meeting or call'));
    await settle(t);
    await t.tap(find.text('Call'));
    await t.enterText(find.widgetWithText(TextField, 'Name'), 'Asha');
    await settle(t);
    await shot(t, 'meeting_sheet');
    await t.ensureVisible(find.widgetWithText(TextField, 'Paste an invitation, or type a number'));
    await t.enterText(find.widgetWithText(TextField, 'Paste an invitation, or type a number'), '+91 98250 00000');
    await t.tap(find.text('Plan call'));
    await until(t, () => h.store.notes.isNotEmpty);
    final n = h.store.notes.single;
    expect((n.title, n.people.single, n.meeting!.call, n.meeting!.button), ('Call with Asha', 'Asha', true, 'Call'));
    await t.runAsync(() => h.store.update(n, (x) => x.meeting = Meeting(dateOnly(DateTime.now()).add(const Duration(hours: 23, minutes: 58)), minutes: 45, call: true, join: x.meeting!.join)));
    await t.tap(find.text('Today').last);
    await settle(t);
    expect(find.text('Meetings'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Call'), findsOneWidget);
    await shot(t, 'today_meeting');
    await t.tap(find.text('Call with Asha'));
    await settle(t);
    expect(find.text('Record'), findsOneWidget);
    await shot(t, 'meeting_note');
  });

  testWidgets('sticky notes: made from +, on Today and the board, renewed and undone', (t) async {
    final today = dateOnly(DateTime.now());
    await open(t, seed: () async {
      final s = h.store;
      await s.addSticky(Sticky(renewal: true, due: addDays(today, 12), every: Repeat.parse('every year'), remind: const [30, 7, 1]), title: 'Car insurance', text: 'Policy 4471, ₹14,200\nCall the agent for a better price');
      await s.addSticky(Sticky(renewal: true, due: addDays(today, -2), every: Repeat.parse('every year'), colour: 'orange'), title: 'Domain name');
      await s.addSticky(Sticky(renewal: true, due: addDays(today, 900), every: Repeat.parse('every 10 years'), colour: 'blue'), title: 'Passport');
      final g = await s.addSticky(Sticky(due: addDays(today, 200), monthly: true), title: 'Finish the book', text: 'Twelve chapters, one a month', steps: ['Outline', 'First draft', 'Edit']);
      await s.tickTask(g, g.tasks.first, true);
      await s.addSticky(const Sticky(colour: 'purple'), title: 'ગીતાના અઢાર અધ્યાય કંઠસ્થ કરવા');
    });
    expect(find.text('See all 5'), findsOneWidget);
    await shot(t, 'sticky_today');
    await t.tap(find.text('Inbox').last);
    await settle(t);
    await t.tap(find.byTooltip('Attach or add'));
    await settle(t);
    await t.ensureVisible(find.text('Sticky note'));
    await t.tap(find.text('Sticky note'));
    await settle(t);
    await shot(t, 'sticky_goal');
    await t.tap(find.text('Renewal'));
    await settle(t);
    await t.enterText(find.widgetWithText(TextField, 'Title'), 'Gas cylinder');
    await t.tap(find.text('Put on the board'));
    await settle(t);
    expect(find.text('A renewal needs a date'), findsOneWidget);
    await shot(t, 'sticky_renewal');
    await t.ensureVisible(find.text('Choose a date'));
    await t.tap(find.text('Choose a date'));
    await settle(t);
    await t.tap(find.text('OK'));
    await settle(t);
    await t.ensureVisible(find.text('6 months'));
    await t.tap(find.text('6 months'));
    await settle(t);
    await t.tap(find.text('Put on the board'));
    await until(t, () => h.store.stickies.length == 6);
    final made = h.store.notes.firstWhere((n) => n.title == 'Gas cylinder').sticky!;
    expect([made.due, made.every!.rule, made.remind, made.colour], [addDays(today, 30), 'every 6 months', [30, 7, 1], 'yellow']);
    await t.tap(find.text('Open'));
    await settle(t);
    await shot(t, 'sticky_board');

    await t.tap(find.text('Mark renewed').first);
    await until(t, () => h.store.notes.firstWhere((n) => n.title == 'Domain name').sticky!.due!.isAfter(today));
    await t.tap(find.text('Undo'));
    await until(t, () => h.store.notes.firstWhere((n) => n.title == 'Domain name').sticky!.due!.isBefore(today));
    await t.ensureVisible(find.text('Finish the book'));
    await settle(t);
    await t.tap(find.text('Finish the book'));
    await settle(t);
    await shot(t, 'sticky_note');
    await t.tap(find.text('Mark reached'));
    await until(t, () => h.store.stickiesDone.isNotEmpty);
    expect(find.text('Put back on the board'), findsOneWidget);
    await t.pageBack();
    await settle(t);
    await t.scrollUntilVisible(find.text('1 finished'), 200, scrollable: find.byType(Scrollable).last);
    expect(find.text('1 finished'), findsOneWidget);
  });

  testWidgets('a note made sticky, and the board in the dark on a desktop', (t) async {
    await open(t, size: const Size(1280, 800), seed: () async {
      await h.store.addText('Learn to swim');
      for (final (i, c) in stickyColours.indexed) {
        await h.store.addSticky(Sticky(renewal: i.isEven, due: addDays(dateOnly(DateTime.now()), i * 20 - 5), colour: c), title: 'Card $c', text: 'Some words about it');
      }
      h.store.settings.themeMode = ThemeMode.dark;
    });
    await t.tap(find.text('Inbox').last);
    await settle(t);
    await t.tap(find.text('Learn to swim'));
    await settle(t);
    await t.tap(find.byType(PopupMenuButton<String>).first);
    await settle(t);
    await t.tap(find.text('Make sticky'));
    await settle(t);
    await t.tap(find.text('Put on the board'));
    await until(t, () => h.store.stickies.length == 7);
    expect(h.store.inbox, isEmpty);
    await t.pageBack();
    await settle(t);
    await t.tap(find.text('Threads').last);
    await settle(t);
    await t.tap(find.text('Sticky notes'));
    await settle(t);
    await shot(t, 'sticky_dark');
  });

  testWidgets('a task made to repeat, from its menu', (t) async {
    await open(t, seed: () async {
      final n = await h.store.addChecklist('Garden', ['Water plants']);
      expect(n.tasks, hasLength(1));
    });
    await t.tap(find.text('Inbox').last);
    await settle(t);
    await t.tap(find.text('Garden'));
    await settle(t);
    await t.tap(find.byTooltip('Task options'));
    await settle(t);
    await t.tap(find.text('Remind me'));
    await settle(t);
    await t.tap(find.text('Weekly'));
    await settle(t);
    await t.tap(find.text('Mon'));
    await t.tap(find.text('Thu'));
    await settle(t);
    await shot(t, 'repeat_sheet');
    await t.tap(find.text('Tomorrow morning'));
    await until(t, () => h.store.notes.single.tasks.single.repeat != null);
    final task = h.store.notes.single.tasks.single;
    expect(task.repeat!.rule, 'every week on Monday, Thursday');
    expect([1, 4], contains(task.due!.weekday));
    await t.tap(find.byType(Checkbox));
    await until(t, () => h.store.notes.single.tasks.length == 2);
    expect(find.textContaining('Every Mon, Thu'), findsNWidgets(2));
    await shot(t, 'repeat_note');
  });

  testWidgets('suggested tasks are added or dismissed one by one', (t) async {
    await open(t, seed: () async {
      final v = await h.store.addVoice(h.file('a.m4a').path, length: const Duration(seconds: 94));
      await h.store.update(v, (n) => n.transcript = 'આવતીકાલે સવારે રવિ સાથે વાત કરવી. કાગળ ખરીદવો.');
      h.store.settings.suggestions = {v.stem: [(text: 'રવિ સાથે વાત કરવી', due: addDays(DateTime.now(), 1)), (text: 'કાગળ ખરીદવો', due: null)]};
      await h.store.refresh();
    });
    await t.tap(find.text('Inbox').last);
    await settle(t);
    await t.tap(find.text('2 suggested tasks'));
    await settle(t);
    await shot(t, 'suggested');
    await t.tap(find.byTooltip('Add “રવિ સાથે વાત કરવી”'));
    await until(t, () => h.store.notes.single.tasks.isNotEmpty);
    await t.tap(find.byTooltip('Dismiss “કાગળ ખરીદવો”'));
    await settle(t);
    expect(find.text('Suggested tasks'), findsNothing);
    expect(h.store.notes.single.tasks.single.due, isNotNull);
  });

  testWidgets('Ctrl+Alt+N: a small window that saves to the Inbox and goes', (t) async {
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final told = <String>[];
    m.setMockMethodCallHandler(const MethodChannel('chitragupta/native'), (c) async {
      told.add(c.method);
      return c.method.startsWith('take') ? <Object?>[] : null;
    });
    Future<void> from(String what) async => t.runAsync(() async => m.handlePlatformMessage('chitragupta/native', const StandardMethodCodec().encodeMethodCall(MethodCall(what)), (_) {}));
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await open(t, seed: sample, size: const Size(1180, 780));
      final before = h.store.inbox.length;
      t.view.physicalSize = const Size(1240, 600);
      await from('quick');
      await settle(t);
      expect(told, contains('quickReady'));
      expect(find.text('Quick note to your Inbox'), findsOneWidget);
      await shot(t, 'quick');
      await t.enterText(find.byType(TextField).last, 'Half a thought');
      await t.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(t);
      expect(told.where((x) => x == 'quickDone'), hasLength(1));
      await from('quick');
      await settle(t);
      expect(find.text('Half a thought'), findsOneWidget, reason: 'closing it loses nothing');
      await t.tap(find.byTooltip('Save'));
      await until(t, () => h.store.inbox.length > before);
      expect(find.text('Quick note to your Inbox'), findsNothing);
      expect(told.where((x) => x == 'quickDone'), hasLength(2));
      await from('quick');
      await settle(t);
      await t.tap(find.byTooltip('Attach or add'));
      await settle(t);
      await from('closeQuick');
      await settle(t);
      expect(find.text('Quick note to your Inbox'), findsNothing);
      expect(told.where((x) => x == 'quickDone'), hasLength(3));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
