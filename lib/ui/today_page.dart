import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../core/note.dart';
import '../core/tasks.dart';
import 'calendar_page.dart';
import 'composer.dart';
import 'habits_page.dart';
import 'meeting_sheet.dart';
import 'note_page.dart';
import 'note_card.dart';
import 'scope.dart';
import 'sticky_board.dart';
import 'update_banner.dart';

/// The day at a glance: capture, today's tasks, what is due, and habits.
class TodayPage extends StatelessWidget {
  const TodayPage({super.key, required this.actions, required this.capture, required this.openInboxTab, required this.openHabitsTab});
  final List<Widget> actions;
  final ValueChanged<Capture> capture;
  final VoidCallback openInboxTab;
  final VoidCallback openHabitsTab;

  @override
  Widget build(BuildContext context) {
    final store = context.store, c = context.colors, now = DateTime.now(), today = dateOnly(now), tomorrow = addDays(today, 1);
    final bundle = store.bundle(today), left = store.leftOver(today), inbox = store.toFile, meetings = store.meetingsOn(today), stickies = store.stickies;
    // Dated tasks and reminders from anywhere, late ones included.
    final due = <(DateTime, Note, Task?)>[
      for (final n in store.notes) ...[
        if (n.stem != bundle?.stem)
          for (final t in n.tasks)
            if (!t.done && t.due != null && t.due!.isBefore(tomorrow)) (t.due!, n, t),
        if (n.reminder != null && n.reminder!.isBefore(tomorrow)) (n.reminder!, n, null),
      ],
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    final habits = store.habits.where((h) => h.asked(today) && !today.isBefore(h.start)).toList();
    // The next turn of a repeating task waits here for its day.
    final tasks = [for (final t in bundle?.tasks ?? const <Task>[]) if (t.done || t.due == null || t.due!.isBefore(tomorrow)) t], done = tasks.where((t) => t.done).length;

    Widget section(String title, {Widget? trailing, required Widget child}) => Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [Expanded(child: Text(title, style: context.text.titleMedium)), ?trailing]),
                const SizedBox(height: 6),
                child,
              ]),
            ),
          ),
        );

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 68,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Today', style: context.text.headlineSmall),
          Tooltip(
            message: 'Open the calendar',
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => openCalendar(context),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Flexible(child: Text('${weekdayNames[now.weekday - 1]}, ${now.day} ${months[now.month - 1]}', style: context.text.bodyMedium?.copyWith(color: c.primary), overflow: TextOverflow.ellipsis)),
                  const SizedBox(width: 6),
                  Icon(Icons.calendar_month_outlined, size: 18, color: c.primary),
                ]),
              ),
            ),
          ),
        ]),
        actions: actions,
      ),
      body: RefreshIndicator(
        onRefresh: store.refresh,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 24), children: [
              Row(children: [
                for (final (what, icon, name) in [(Capture.voice, Icons.mic, 'Speak'), (Capture.text, Icons.edit_outlined, 'Write'), (Capture.photo, Icons.photo_camera_outlined, 'Photo')]) ...[
                  if (what != Capture.voice) const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.tonal(
                      style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                          backgroundColor: what == Capture.voice ? c.primary : c.primaryContainer,
                          foregroundColor: what == Capture.voice ? c.onPrimary : c.onPrimaryContainer),
                      onPressed: () => capture(what),
                      child: Column(children: [Icon(icon), const SizedBox(height: 4), Text(name)]),
                    ),
                  ),
                ],
              ]),
              const SizedBox(height: 14),
              const UpdateBanner(),
              if (inbox > 0)
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Material(
                    color: c.tertiaryContainer,
                    borderRadius: BorderRadius.circular(16),
                    child: ListTile(
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                        leading: Icon(Icons.inbox_outlined, color: c.onTertiaryContainer),
                        title: Text(inbox == 1 ? '1 note to file' : '$inbox notes to file', style: TextStyle(color: c.onTertiaryContainer)),
                        trailing: Icon(Icons.chevron_right, color: c.onTertiaryContainer),
                        onTap: openInboxTab),
                  ),
                ),
              if (stickies.isNotEmpty)
                section('Sticky notes',
                    trailing: TextButton(onPressed: () => openBoard(context), child: Text(stickies.length > 4 ? 'See all ${stickies.length}' : 'Board')),
                    child: Padding(padding: const EdgeInsets.only(right: 4), child: StickyGrid(notes: stickies.take(4).toList(), lines: 2))),
              if (meetings.isNotEmpty) section('Meetings', child: Column(children: [for (final n in meetings) MeetingTile(note: n)])),
              section(
                'Tasks',
                trailing: bundle == null
                    ? null
                    : TextButton(onPressed: () => openNote(context, bundle), child: Text('$done of ${tasks.length} done')),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (tasks.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6, right: 4),
                      child: LinearProgressIndicator(value: done / tasks.length, minHeight: 6, borderRadius: BorderRadius.circular(3), semanticsLabel: 'Tasks done today'),
                    ),
                  if (bundle != null) TaskList(note: bundle, before: tomorrow),
                  if (left.isNotEmpty)
                    Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                            onPressed: () => attempt(context, 'Moving tasks', () => store.carryOver(today)),
                            icon: const Icon(Icons.redo, size: 18),
                            label: Text('Bring forward ${left.length} unfinished ${left.length == 1 ? 'task' : 'tasks'}'))),
                  const QuickTask(),
                ]),
              ),
              if (due.isNotEmpty)
                section(
                  'Due',
                  child: Column(children: [
                    for (final (at, n, t) in due)
                      t != null
                          ? TaskRow(note: n, task: t, trailing: IconButton(tooltip: 'Open note', icon: const Icon(Icons.chevron_right), onPressed: () => openNote(context, n)))
                          : ListTile(
                              contentPadding: const EdgeInsets.only(left: 12, right: 4),
                              leading: Icon(Icons.notifications_none, color: at.isBefore(now) ? c.error : c.tertiary),
                              title: Text(n.label, maxLines: 2, overflow: TextOverflow.ellipsis),
                              subtitle: Text([whenLabel(at, now), ?n.repeat?.label].join(' · '), style: TextStyle(color: at.isBefore(now) ? c.error : null)),
                              trailing: IconButton(
                                  tooltip: 'Done with this reminder', icon: const Icon(Icons.check), onPressed: () => attempt(context, 'Saving', () => store.doneReminder(n))),
                              onTap: () => openNote(context, n)),
                  ]),
                ),
              section(
                'Habits',
                trailing: TextButton(onPressed: openHabitsTab, child: Text(habits.isEmpty ? 'Set up' : '${habits.where((h) => h.done(today, now)).length} of ${habits.length} done')),
                child: habits.isEmpty
                    ? Text('Habits you keep will show here to tick off.', style: context.text.bodyMedium?.copyWith(color: c.onSurfaceVariant))
                    : Column(children: [
                        for (final h in habits)
                          Row(children: [
                            HabitTick(habit: h, day: today, size: 40),
                            const SizedBox(width: 12),
                            Expanded(child: Text(h.name, style: context.text.bodyLarge)),
                            if (h.streak(now) > 1) StreakLabel(habit: h),
                          ]),
                      ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Adds to today's bundle without leaving the page. A pasted list becomes
/// one task a line.
class QuickTask extends StatefulWidget {
  const QuickTask({super.key});
  @override
  State<QuickTask> createState() => _QuickTaskState();
}

class _QuickTaskState extends State<QuickTask> {
  final _text = TextEditingController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _add([String? _]) async {
    final list = splitTaskLines(_text.text);
    if (list.isEmpty) return;
    final store = context.readStore;
    final ok = await attempt(context, 'Adding this', () async {
      await store.addTasks(dateOnly(DateTime.now()), list);
      return true;
    });
    if (ok != true || !mounted) return;
    _text.clear();
    _focus.requestFocus();
  }

  Future<void> _many() async {
    final store = context.readStore;
    final made = await showSheet<(String, List<String>)>(context, (_) => ChecklistSheet(titled: false, text: _text.text));
    if (made == null || !mounted) return;
    _text.clear();
    await attempt(context, 'Adding these', () => store.addTasks(dateOnly(DateTime.now()), made.$2));
  }

  @override
  Widget build(BuildContext context) => TextField(
        controller: _text,
        focusNode: _focus,
        onSubmitted: _add,
        textInputAction: TextInputAction.done,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(
          hintText: 'Add a task',
          prefixIcon: const Icon(Icons.add),
          border: InputBorder.none,
          suffixIcon: IconButton(tooltip: 'Add several at once', icon: const Icon(Icons.playlist_add), onPressed: _many),
        ),
      );
}
