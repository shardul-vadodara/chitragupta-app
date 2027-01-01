import 'dates.dart';
import 'repeat.dart';

/// One checkbox in a note's `## Tasks`: `- [ ] Call Ravi ⏰ 2026-12-20 09:00`.
/// One that comes back has its rule before the time: `🔁 every week ⏰ …`.
/// The time may be a stretch of the day, `14:00-15:30`; its end is kept.
class Task {
  Task(this.text, {this.done = false, this.due, this.minutes, this.repeat, this.line, this.indent = ''});
  String text;
  bool done;
  DateTime? due;
  int? minutes;
  Repeat? repeat;
  final int? line; // where it stood in the section; null for a new one
  final String indent;

  String get id => '${line ?? '+'}|$text';
}

const defaultReminderHour = 9;
final _box = RegExp(r'^([ \t]*)[-*+][ \t]+\[([ xX])\][ \t]*(.*?)[ \t]*$');
final _due = RegExp(
    r'[ \t]*⏰[ \t]*(\d{4})-(\d{2})-(\d{2})(?:[ T](\d{1,2}):(\d{2})(?:[ \t]*[-–][ \t]*(\d{1,2}):(\d{2}))?)?[ \t]*$');

final _again = RegExp(r'[ \t]*🔁[ \t]*([^🔁⏰]+)$', unicode: true);

List<Task> parseTasks(String section) {
  final out = <Task>[];
  final lines = section.split('\n');
  for (var i = 0; i < lines.length; i++) {
    final m = _box.firstMatch(lines[i]);
    if (m == null) continue;
    var text = m[3]!;
    DateTime? due;
    int? minutes;
    final d = _due.firstMatch(text);
    if (d != null) {
      final h = int.parse(d[4] ?? '$defaultReminderHour'), min = int.parse(d[5] ?? '0');
      due = DateTime(int.parse(d[1]!), int.parse(d[2]!), int.parse(d[3]!), h, min);
      if (d[6] != null) {
        final len = int.parse(d[6]!) * 60 + int.parse(d[7]!) - (h * 60 + min);
        if (len > 0) minutes = len;
      }
      text = text.substring(0, d.start);
    }
    Repeat? repeat;
    if (_again.firstMatch(text) case final r?) {
      repeat = Repeat.parse(r[1]);
      if (repeat != null) text = text.substring(0, r.start);
    }
    if (text.trim().isEmpty) continue;
    out.add(Task(text.trim(), done: m[2] != ' ', due: due, minutes: minutes, repeat: repeat, line: i, indent: m[1]!));
  }
  return out;
}

String _render(Task t) {
  var when = t.repeat == null ? '' : ' 🔁 ${t.repeat!.rule}';
  if (t.due case final d?) {
    when += ' ⏰ ${isoMinute(d)}';
    if (t.minutes case final len?) {
      final end = d.add(Duration(minutes: len));
      if (end.day == d.day) when += '-${two(end.hour)}:${two(end.minute)}';
    }
  }
  return '${t.indent}- [${t.done ? 'x' : ' '}] ${t.text.replaceAll('\n', ' ').trim()}$when';
}

/// [section] with its checkboxes brought in line with [tasks]. Lines that are
/// not checkboxes stay where they were.
String mergeTasks(String section, List<Task> tasks) {
  final before = {for (final t in parseTasks(section)) t.line!: t};
  final kept = {
    for (final t in tasks)
      if (t.line != null && before.containsKey(t.line)) t.line!: t,
  };
  final lines = section.trimRight().isEmpty ? <String>[] : section.trimRight().split('\n');
  return [
    for (var i = 0; i < lines.length; i++)
      if (!before.containsKey(i)) lines[i] else if (kept[i] case final t?) _render(t) == _render(before[i]!) ? lines[i] : _render(t),
    for (final t in tasks)
      if (!kept.containsValue(t) && t.text.trim().isNotEmpty) _render(t),
  ].join('\n');
}

/// Ticks or unticks [t], one of [tasks]. A repeating task ticked leaves its
/// next turn in the list; unticked, it takes that turn back.
List<Task> tick(List<Task> tasks, Task t, bool done, DateTime now) {
  t.done = done;
  final rule = t.repeat;
  if (rule == null) return tasks;
  bool next(Task x) => !identical(x, t) && !x.done && x.text == t.text && x.repeat == rule;
  if (!done) return [...tasks.where((x) => !next(x))];
  if (tasks.any(next)) return tasks;
  final from = t.due ?? DateTime(now.year, now.month, now.day, defaultReminderHour);
  return [...tasks, Task(t.text, due: rule.next(from, now), minutes: t.minutes, repeat: rule)];
}

/// "Buy milk\n- [ ] Call Ravi\n2. Pay rent" as three task texts.
List<String> splitTaskLines(String input) => [
      for (final line in input.split('\n'))
        if (line.replaceFirst(RegExp(r'^\s*(?:[-*+•]\s*(?:\[[ xX]?\]\s*)?|\d+[.)]\s+)'), '').trim() case final t when t.isNotEmpty) t,
    ];
