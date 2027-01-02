import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../core/habit.dart';
import '../core/note.dart';
import '../core/tasks.dart';
import 'habit_page.dart';
import 'habits_page.dart';
import 'meeting_sheet.dart';
import 'note_card.dart';
import 'note_page.dart';
import 'scope.dart';
import 'sticky_board.dart';
import 'theme.dart';

/// Seven columns of days, for the habits and the calendar alike.
class MonthGrid extends StatelessWidget {
  const MonthGrid({super.key, required this.month, required this.cell});
  final DateTime month;
  final Widget Function(DateTime) cell;

  @override
  Widget build(BuildContext context) {
    final first = weekStart(month), weeks = ((month.weekday - 1 + DateTime(month.year, month.month + 1, 0).day) / 7).ceil();
    Widget day(DateTime d) => d.month == month.month ? cell(d) : const SizedBox(height: 46);
    return Column(children: [
      Row(children: [for (final w in weekdayNames) Expanded(child: Text(w, textAlign: TextAlign.center, style: context.text.labelSmall?.copyWith(color: context.colors.onSurfaceVariant)))]),
      const SizedBox(height: 4),
      for (var w = 0; w < weeks; w++) Row(children: [for (var i = 0; i < 7; i++) Expanded(child: day(addDays(first, w * 7 + i)))]),
    ]);
  }
}

void openCalendar(BuildContext context) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const CalendarPage()));

/// Looks back over any day, and ahead to what is due.
class CalendarPage extends StatefulWidget {
  const CalendarPage({super.key});
  @override
  State<CalendarPage> createState() => _CalendarPageState();
}

class _CalendarPageState extends State<CalendarPage> {
  late DateTime _day = dateOnly(DateTime.now());
  late DateTime _month = DateTime(_day.year, _day.month);

  void _go(DateTime d) => setState(() {
        _day = dateOnly(d);
        _month = DateTime(d.year, d.month);
      });

  void _turn(int by) => setState(() => _month = DateTime(_month.year, _month.month + by));

  Future<void> _choose() async {
    final d = await showDatePicker(context: context, initialDate: _day, firstDate: DateTime(2000), lastDate: DateTime(DateTime.now().year + 10));
    if (d != null && mounted) _go(d);
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store, c = context.colors, now = DateTime.now(), today = dateOnly(now);
    final written = <DateTime, List<Note>>{}, due = <DateTime, List<(DateTime, Note, Task?)>>{}, meetings = <DateTime, List<Note>>{}, stickies = <DateTime, List<Note>>{};
    void add(DateTime at, Note n, [Task? t]) => (due[dateOnly(at)] ??= []).add((at, n, t));
    for (final n in store.notes) {
      (written[dateOnly(n.created)] ??= []).add(n);
      if (n.reminder case final r?) add(r, n);
      if (n.meeting case final m?) (meetings[dateOnly(m.at)] ??= []).add(n);
      if (n.sticky case final s? when s.due != null && s.done == null) (stickies[s.due!] ??= []).add(n);
      for (final t in n.tasks) {
        if (t.due case final d?) add(d, n, t);
      }
    }
    final planned = (meetings[_day] ?? [])..sort((a, b) => a.meeting!.at.compareTo(b.meeting!.at));
    final notes = written[_day] ?? const <Note>[], waiting = (due[_day] ?? [])..sort((a, b) => a.$1.compareTo(b.$1));
    final habits = _day.isAfter(today) ? const <Habit>[] : [for (final h in store.habits) if (!_day.isBefore(h.start) && (h.asked(_day) || h.done(_day, now) || h.entries.containsKey(_day))) h];

    Widget dot(bool on, Color colour) => Container(width: 6, height: 6, margin: const EdgeInsets.symmetric(horizontal: 1.5), decoration: BoxDecoration(shape: BoxShape.circle, color: on ? colour : Colors.transparent));
    Widget cell(DateTime d) {
      final on = d == _day, some = written[d]?.length ?? 0, later = (due[d]?.length ?? 0) + (meetings[d]?.length ?? 0) + (stickies[d]?.length ?? 0);
      return Semantics(
        button: true,
        selected: on,
        label: [dayLabel(d, now), if (some > 0) some == 1 ? '1 note' : '$some notes', if (later > 0) '$later due'].join(', '),
        onTap: () => _go(d),
        excludeSemantics: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _go(d),
          child: Container(
            height: 46,
            margin: const EdgeInsets.all(2),
            decoration: BoxDecoration(color: on ? c.primary : null, borderRadius: BorderRadius.circular(12), border: d == today ? Border.all(color: c.primary, width: 2) : null),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text('${d.day}', style: context.text.labelLarge?.copyWith(color: on ? c.onPrimary : d.isAfter(today) ? c.onSurfaceVariant : c.onSurface, height: 1.2)),
              const SizedBox(height: 3),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                if (some > 0 || later == 0) dot(some > 0, on ? c.onPrimary : c.primary),
                if (later > 0) dot(true, on ? c.tertiaryContainer : c.tertiary),
              ]),
            ]),
          ),
        ),
      );
    }

    Widget heading(String s) => Padding(padding: const EdgeInsets.fromLTRB(4, 18, 4, 6), child: Text(s, style: context.text.titleSmall?.copyWith(color: c.primary)));
    Widget key(Color colour, String s) => Row(mainAxisSize: MainAxisSize.min, children: [dot(true, colour), const SizedBox(width: 4), Text(s, style: context.text.bodySmall?.copyWith(color: c.onSurfaceVariant))]);
    return Scaffold(
      appBar: AppBar(title: const Text('Calendar'), actions: [
        if (_day != today || _month.month != today.month || _month.year != today.year) TextButton(onPressed: () => _go(today), child: const Text('Today')),
        const SizedBox(width: 4),
      ]),
      floatingActionButton: _day.isBefore(today) ? null : FloatingActionButton.extended(onPressed: () => planMeeting(context, day: _day), icon: const Icon(Icons.event_outlined), label: const Text('Meeting or call')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 96), children: [
            Card(
              child: GestureDetector(
                onHorizontalDragEnd: (d) => (d.primaryVelocity ?? 0).abs() < 200 ? null : _turn(d.primaryVelocity! < 0 ? 1 : -1),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                  child: Column(children: [
                    Row(children: [
                      IconButton(tooltip: 'Previous month', icon: const Icon(Icons.chevron_left), onPressed: () => _turn(-1)),
                      Expanded(child: TextButton(onPressed: _choose, child: Text('${months[_month.month - 1]} ${_month.year}', style: context.text.titleMedium))),
                      IconButton(tooltip: 'Next month', icon: const Icon(Icons.chevron_right), onPressed: () => _turn(1)),
                    ]),
                    MonthGrid(month: _month, cell: cell),
                    const SizedBox(height: 8),
                    Wrap(spacing: 16, children: [key(c.primary, 'Notes'), key(c.tertiary, 'Due and meetings')]),
                  ]),
                ),
              ),
            ),
            Padding(padding: const EdgeInsets.fromLTRB(4, 20, 4, 0), child: Text(dayLabel(_day, now), style: context.text.titleLarge)),
            if (notes.isEmpty && waiting.isEmpty && planned.isEmpty && habits.isEmpty && !stickies.containsKey(_day))
              Padding(padding: const EdgeInsets.fromLTRB(4, 8, 4, 0), child: Text(_day.isAfter(today) ? 'Nothing due' : 'Nothing written', style: context.text.bodyMedium?.copyWith(color: c.onSurfaceVariant))),
            if (planned.isNotEmpty) heading(planned.length == 1 ? '1 meeting' : '${planned.length} meetings'),
            for (final n in planned) MeetingTile(note: n),
            if (stickies[_day] case final list?) ...[
              heading(list.length == 1 ? 'Sticky note' : 'Sticky notes'),
              for (final n in list)
                ListTile(
                    contentPadding: const EdgeInsets.only(left: 12, right: 12),
                    leading: Icon(stickyIcon, color: c.tertiary),
                    title: Text(n.label, maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: Text(n.sticky!.renewal ? 'To renew' : 'Goal'),
                    trailing: StickyLeft(sticky: n.sticky!),
                    onTap: () => openNote(context, n)),
            ],
            if (waiting.isNotEmpty) heading('Due'),
            for (final (at, n, t) in waiting)
              t != null
                  ? TaskRow(note: n, task: t, trailing: IconButton(tooltip: 'Open note', icon: const Icon(Icons.chevron_right), onPressed: () => openNote(context, n)))
                  : ListTile(
                      contentPadding: const EdgeInsets.only(left: 12, right: 12),
                      leading: Icon(Icons.notifications_none, color: at.isBefore(now) ? c.error : c.tertiary),
                      title: Text(n.label, maxLines: 2, overflow: TextOverflow.ellipsis),
                      subtitle: Text(clock(at)),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => openNote(context, n)),
            if (habits.isNotEmpty) heading('Habits'),
            for (final h in habits)
              InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => openHabitDay(context, h, _day),
                child: Row(children: [
                  HabitTick(habit: h, day: _day, size: 40),
                  const SizedBox(width: 12),
                  Expanded(child: Text(h.name, style: context.text.bodyLarge)),
                  if (h.entries.containsKey(_day)) Padding(padding: const EdgeInsets.all(12), child: Icon(Icons.notes, size: 18, color: c.onSurfaceVariant, semanticLabel: 'Has a note')),
                ]),
              ),
            if (notes.isNotEmpty) heading(notes.length == 1 ? '1 note' : '${notes.length} notes'),
            for (final n in notes)
              Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => openNote(context, n), child: NoteCard(note: n))),
          ]),
        ),
      ),
    );
  }
}
