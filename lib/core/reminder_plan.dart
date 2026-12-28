import 'dates.dart';
import 'habit.dart';
import 'note.dart';

class PendingReminder {
  const PendingReminder(this.id, this.title, this.body, this.at, this.payload);
  final int id;
  final String title;
  final String body;
  final DateTime at;
  final String payload; // "note:<stem>" or "habit:<stem>"
}

/// A stable positive id (FNV-1a), so a reminder keeps its id between runs.
int reminderId(String key) {
  var h = 0x811c9dc5;
  for (final c in key.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0x7fffffff;
  }
  return h;
}

/// Every notification that should be waiting now, soonest first. Phones cap
/// how many alarms an app may hold, so only the nearest [max] are kept; the
/// list is worked out again each time the app opens.
List<PendingReminder> pendingReminders(Iterable<Note> notes, Iterable<Habit> habits, DateTime now, {int max = 200}) {
  final today = dateOnly(now);
  final out = <PendingReminder>[
    for (final n in notes)
      if (!n.archived) ...[
        for (final t in n.tasks)
          if (!t.done && t.due != null && t.due!.isAfter(now))
            PendingReminder(reminderId('${n.path}#${t.id}'), t.text, n.title.isEmpty ? 'Task' : n.title, t.due!, 'note:${n.stem}'),
        if (n.reminder != null && n.reminder!.isAfter(now))
          PendingReminder(reminderId('${n.path}#note'), n.label, 'Reminder', n.reminder!, 'note:${n.stem}'),
      ],
    for (final h in habits)
      if (h.remind != null && !(h.sankalpa != null && today.isAfter(addDays(h.start, h.sankalpa! - 1))))
        for (var i = 0; i < 14; i++)
          if (addDays(today, i) case final d when h.asked(d) && !d.isBefore(h.start) && (h.avoid || !h.done(d, now)))
            if (DateTime(d.year, d.month, d.day, h.remind! ~/ 60, h.remind! % 60) case final at when at.isAfter(now))
              PendingReminder(reminderId('habit:${h.stem}:${isoDate(d)}'), h.name,
                  h.hasGoal ? 'Goal: ${h.goal} ${h.unit}'.trim() : (h.avoid ? 'Stay clear today' : 'Time for your habit'), at, 'habit:${h.stem}'),
  ]..sort((a, b) => a.at.compareTo(b.at));
  return out.take(max).toList();
}
