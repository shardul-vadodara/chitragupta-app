import 'dates.dart';
import 'habit.dart';
import 'note.dart';
import 'repeat.dart';

class PendingReminder {
  const PendingReminder(this.id, this.title, this.body, this.at, this.payload, {this.button});
  final int id;
  final String title;
  final String body;
  final DateTime at;
  final String payload; // "note:<stem>" or "habit:<stem>"
  final String? button; // "Join" or "Call", which answers "join:<stem>"
}

/// A stable positive id (FNV-1a), so a reminder keeps its id between runs.
int reminderId(String key) {
  var h = 0x811c9dc5;
  for (final c in key.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0x7fffffff;
  }
  return h;
}

/// [at] if still ahead, and for one that repeats its next few turns: it must
/// ring again even if the last was never ticked.
Iterable<DateTime> _times(DateTime at, Repeat? rule, DateTime now) sync* {
  if (at.isAfter(now)) yield at;
  if (rule == null) return;
  var t = at;
  for (var i = 0; i < 7; i++) {
    yield t = rule.next(t, now.isAfter(t) ? now : t);
  }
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
          if (!t.done && t.due != null)
            for (final at in _times(t.due!, t.repeat, now))
              PendingReminder(reminderId('${n.path}#${t.id}${at == t.due ? '' : '@${isoMinute(at)}'}'), t.text, n.title.isEmpty ? 'Task' : n.title, at, 'note:${n.stem}'),
        if (n.reminder != null)
          for (final at in _times(n.reminder!, n.repeat, now))
            PendingReminder(reminderId('${n.path}#note${at == n.reminder ? '' : '@${isoMinute(at)}'}'), n.label, 'Reminder', at, 'note:${n.stem}'),
        if (n.sticky case final s?)
          for (final (key, at, words) in s.reminders(now)) PendingReminder(reminderId('${n.path}#sticky:$key'), n.label, words, at, 'note:${n.stem}'),
        if (n.meeting case final m? when m.remind != null)
          if (m.at.subtract(Duration(minutes: m.remind!)) case final at when at.isAfter(now))
            PendingReminder(reminderId('${n.path}#meeting'), n.label, [m.remind == 0 ? '${m.word} now' : '${m.word} at ${clock(m.at)}', ...n.people].join(' · '), at, 'note:${n.stem}', button: m.button),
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
