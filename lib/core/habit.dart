import 'dates.dart';

/// A habit is one Markdown file in `Chitragupta/Habits`: settings in the
/// properties, days done under `## Log`, and a day's note under `## Entries`.
///
///     ---
///     type: habit
///     cadence: daily      # or weekly, with target: 3
///     start: 2026-12-19
///     sankalpa: 40        # optional: a vow for this many days
///     days: mon,wed,fri   # optional: only these weekdays
///     goal: 8             # optional: a count to reach, with unit: glasses
///     avoid: true         # optional: kept unless a slip is logged
///     remind: 07:30       # optional
///     ---
///     # Morning japa
///
///     ## Log
///     - 2026-12-19
///
///     ## Entries
///     ### 2026-12-19
///     mood: 4
///
///     Felt steady.
enum Cadence { daily, weekly }

enum DayState { done, partial, missed, open, off, future }

const moodWords = ['', 'Hard', 'Low', 'Even', 'Good', 'Great'];
const moodFaces = ['', '😣', '😕', '😐', '🙂', '😄'];

class HabitEntry {
  HabitEntry(DateTime day, {this.mood, this.text = '', List<String>? media})
      : day = dateOnly(day),
        media = media ?? [];
  final DateTime day;
  int? mood; // 1 to 5
  String text;
  final List<String> media; // names in Habits/media

  bool get isEmpty => mood == null && text.trim().isEmpty && media.isEmpty;
}

class Habit {
  Habit(this.name,
      {this.cadence = Cadence.daily,
      this.target = 1,
      DateTime? start,
      this.sankalpa,
      Set<int>? weekdays,
      this.goal,
      this.unit = '',
      this.avoid = false,
      this.remind,
      this.order,
      Set<DateTime>? log,
      Map<DateTime, int>? counts,
      Set<DateTime>? slips,
      Map<DateTime, HabitEntry>? entries,
      this.stem,
      this.extra = const [],
      this.notes = ''})
      : start = dateOnly(start ?? DateTime.now()),
        weekdays = weekdays ?? {},
        log = log ?? {},
        counts = counts ?? {},
        slips = slips ?? {},
        entries = entries ?? {};

  String name;
  Cadence cadence;
  int target; // times a week, for a weekly habit
  DateTime start;
  int? sankalpa; // days in the vow
  Set<int> weekdays; // 1 Mon to 7 Sun; empty is every day
  int? goal;
  String unit;
  bool avoid;
  int? remind; // minutes after midnight
  int? order;
  final Set<DateTime> log;
  final Map<DateTime, int> counts;
  final Set<DateTime> slips;
  final Map<DateTime, HabitEntry> entries;
  String? stem;
  final List<String> extra; // properties kept as they are
  final String notes; // other text in the file, kept as it is

  bool get hasGoal => goal != null && goal! > 0;

  bool asked(DateTime d) => cadence == Cadence.weekly || weekdays.isEmpty || weekdays.contains(d.weekday);

  bool done(DateTime d, DateTime now) {
    final day = dateOnly(d);
    if (!avoid) return log.contains(day);
    return !day.isBefore(start) && !day.isAfter(dateOnly(now)) && !slips.contains(day);
  }

  int countOn(DateTime d) => counts[dateOnly(d)] ?? (log.contains(dateOnly(d)) ? goal ?? 1 : 0);

  DayState stateOn(DateTime d, DateTime now) {
    final day = dateOnly(d), today = dateOnly(now);
    if (day.isAfter(today)) return DayState.future;
    if (done(day, now)) return DayState.done;
    if (avoid && slips.contains(day)) return DayState.missed;
    if (hasGoal && countOn(day) > 0) return DayState.partial;
    if (day.isBefore(start) || !asked(day)) return DayState.off;
    if (day == today || cadence == Cadence.weekly) return DayState.open;
    return DayState.missed;
  }

  void setCount(DateTime d, int n) {
    final day = dateOnly(d);
    if (n <= 0) {
      counts.remove(day);
      log.remove(day);
    } else {
      counts[day] = n;
      n >= (goal ?? 1) ? log.add(day) : log.remove(day);
    }
  }

  void toggle(DateTime d) {
    final day = dateOnly(d);
    if (avoid) {
      if (!slips.remove(day)) slips.add(day);
    } else if (hasGoal) {
      setCount(day, log.contains(day) ? 0 : goal!);
    } else if (!log.remove(day)) {
      log.add(day);
    }
  }

  void setEntry(HabitEntry e) => e.isEmpty ? entries.remove(e.day) : entries[e.day] = e;

  int weekCount(DateTime monday) => log.where((d) => !d.isBefore(monday) && d.isBefore(addDays(monday, 7))).length;

  DateTime get _first {
    var first = start;
    for (final d in log) {
      if (d.isBefore(first)) first = d;
    }
    return first;
  }

  /// Days in a row (weeks, for a weekly habit) up to [now]. Today, or this
  /// week, still being open does not break it; days not asked for are skipped.
  int streak(DateTime now) {
    var n = 0;
    if (cadence == Cadence.weekly) {
      var w = weekStart(dateOnly(now));
      if (weekCount(w) < target) w = addDays(w, -7);
      for (; weekCount(w) >= target; w = addDays(w, -7)) {
        n++;
      }
      return n;
    }
    final first = _first;
    var d = dateOnly(now);
    if (!done(d, now) && !(avoid && slips.contains(d))) d = addDays(d, -1);
    for (; !d.isBefore(first); d = addDays(d, -1)) {
      if (!asked(d)) continue;
      if (!done(d, now)) break;
      n++;
    }
    return n;
  }

  int best(DateTime now) {
    var best = 0, run = 0;
    if (cadence == Cadence.weekly) {
      for (var w = weekStart(_first); !w.isAfter(dateOnly(now)); w = addDays(w, 7)) {
        run = weekCount(w) >= target ? run + 1 : 0;
        if (run > best) best = run;
      }
      return best;
    }
    for (var d = _first; !d.isAfter(dateOnly(now)); d = addDays(d, 1)) {
      if (!asked(d)) continue;
      run = done(d, now) ? run + 1 : 0;
      if (run > best) best = run;
    }
    return best;
  }

  /// Share of what was asked in the last [days] days, 0 to 1. Today counts
  /// once it is done.
  double rate(DateTime now, {int days = 30}) {
    final today = dateOnly(now);
    var from = addDays(today, 1 - days);
    if (from.isBefore(_first)) from = _first;
    if (from.isAfter(today)) return 0;
    if (cadence == Cadence.weekly) {
      final n = log.where((d) => !d.isBefore(from) && !d.isAfter(today)).length;
      return (n / (target * (daysBetween(from, today) + 1) / 7)).clamp(0, 1).toDouble();
    }
    var askedFor = 0, kept = 0;
    for (var d = from; !d.isAfter(today); d = addDays(d, 1)) {
      if (!asked(d)) continue;
      final ok = done(d, now);
      if (d == today && !ok && !slips.contains(d)) continue;
      askedFor++;
      if (ok) kept++;
    }
    return askedFor == 0 ? 0 : kept / askedFor;
  }

  int total(DateTime now) =>
      avoid ? (daysBetween(start, dateOnly(now)) + 1 - slips.where((d) => !d.isBefore(start)).length).clamp(0, 1 << 30) : log.length;

  /// "Day 12 of 40 · 11 kept", for a vow.
  String? vowLabel(DateTime now) {
    final len = sankalpa;
    if (len == null) return null;
    final end = addDays(start, len - 1), today = dateOnly(now);
    if (today.isBefore(start)) return 'Starts ${dayLabel(start, now)}';
    var kept = 0;
    for (var d = start; !d.isAfter(end) && !d.isAfter(today); d = addDays(d, 1)) {
      if (done(d, now)) kept++;
    }
    return today.isAfter(end) ? 'Vow complete · $kept of $len kept' : 'Day ${daysBetween(start, today) + 1} of $len · $kept kept';
  }

  String get schedule {
    if (avoid) return 'Avoid, every day';
    if (cadence == Cadence.weekly) return '$target× a week';
    if (weekdays.isEmpty || weekdays.length == 7) return 'Every day';
    return (weekdays.toList()..sort()).map((d) => weekdayNames[d - 1]).join(', ');
  }
}

// --- File format ---

const _dayNames = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];
final _front = RegExp(r'^---[ \t]*\n([\s\S]*?)\n---[ \t]*(?:\n|$)');
final _logLine = RegExp(r'^[ \t]*[-*][ \t]+(\d{4}-\d{2}-\d{2})\b(.*)$', multiLine: true);
final _embed = RegExp(r'!\[\[([^\]\n|]+)(?:\|[^\]\n]*)?\]\]');

int? parseClock(String s) {
  final m = RegExp(r'^["\x27]?(\d{1,2}):(\d{2})["\x27]?$').firstMatch(s.trim());
  if (m == null) return null;
  final h = int.parse(m[1]!), min = int.parse(m[2]!);
  return h < 24 && min < 60 ? h * 60 + min : null;
}

String clockText(int minutes) => '${two(minutes ~/ 60)}:${two(minutes % 60)}';

/// Cuts the `## name` section out of [body]; returns its text and the rest.
(String, String) _cut(String body, String name) {
  final h = RegExp('^## $name[ \\t]*(?:\\n|\$)', multiLine: true).firstMatch(body);
  if (h == null) return ('', body);
  final end = RegExp(r'^## ', multiLine: true).allMatches(body, h.end).firstOrNull?.start ?? body.length;
  return (body.substring(h.end, end), body.replaceRange(h.start, end, ''));
}

Map<DateTime, HabitEntry> _entries(String section) {
  final out = <DateTime, HabitEntry>{};
  final heads = RegExp(r'^### (\d{4}-\d{2}-\d{2})[ \t]*$', multiLine: true).allMatches(section).toList();
  for (var i = 0; i < heads.length; i++) {
    final day = parseIsoDate(heads[i][1]!);
    if (day == null) continue;
    var chunk = section.substring(heads[i].end, i + 1 < heads.length ? heads[i + 1].start : section.length);
    final mood = RegExp(r'^mood:[ \t]*([1-5])[ \t]*$', multiLine: true).firstMatch(chunk);
    if (mood != null) chunk = chunk.replaceRange(mood.start, mood.end, '');
    final media = [for (final m in _embed.allMatches(chunk)) m[1]!.trim()];
    final text = chunk.replaceAll(_embed, '').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
    final e = HabitEntry(day, mood: mood == null ? null : int.parse(mood[1]!), text: _plain(text), media: media);
    if (!e.isEmpty) out[day] = e;
  }
  return out;
}

String _plain(String s) => s.replaceAllMapped(RegExp(r'^\\(#+ )', multiLine: true), (m) => m[1]!);
String _guard(String s) => s.replaceAllMapped(RegExp(r'^#+ ', multiLine: true), (m) => '\\${m[0]}');

/// The habit in [source], or null if the file is not `type: habit`.
Habit? parseHabit(String source, {required String stem}) {
  final text = source.replaceAll('\r\n', '\n');
  final fm = _front.firstMatch(text);
  if (fm == null || !RegExp(r'^type:[ \t]*habit[ \t]*$', multiLine: true).hasMatch(fm[1]!)) return null;
  final v = <String, String>{};
  final extra = <String>[];
  const own = {'type', 'cadence', 'target', 'start', 'sankalpa', 'days', 'goal', 'unit', 'avoid', 'remind', 'order'};
  for (final line in fm[1]!.split('\n')) {
    final m = RegExp(r'^([A-Za-z_][\w-]*):[ \t]*(.*?)[ \t]*(?:[ \t]#.*)?$').firstMatch(line.trimRight());
    if (m != null && own.contains(m[1])) {
      v[m[1]!] = m[2]!;
    } else if (line.trim().isNotEmpty) {
      extra.add(line.trimRight());
    }
  }
  var body = text.substring(fm.end);
  var name = stem;
  if (RegExp(r'^# (.+?)[ \t]*$', multiLine: true).firstMatch(body) case final h?) {
    name = h[1]!;
    body = body.replaceRange(h.start, h.end, '');
  }
  final (entries, rest) = _cut(body, 'Entries');
  body = rest;

  final weekly = v['cadence']?.toLowerCase() == 'weekly';
  final avoid = v['avoid'] == 'true' && !weekly;
  final g = int.tryParse(v['goal'] ?? '');
  final goal = g != null && g > 0 && !avoid ? g : null;
  final vow = int.tryParse(v['sankalpa'] ?? '');
  final log = <DateTime>{}, slips = <DateTime>{}, counts = <DateTime, int>{};
  for (final m in _logLine.allMatches(body)) {
    final d = parseIsoDate(m[1]!);
    if (d == null) continue;
    final n = int.tryParse(RegExp(r'^:\s*(\d+)').firstMatch(m[2]!.trim())?[1] ?? '');
    if (avoid) {
      if (m[2]!.contains('slip')) slips.add(d);
    } else if (goal != null && n != null) {
      counts[d] = n;
      if (n >= goal) log.add(d);
    } else {
      log.add(d);
    }
  }
  final notes = body
      .replaceAll(_logLine, '')
      .replaceAll(RegExp(r'^## Log[ \t]*$', multiLine: true), '')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
  return Habit(name,
      cadence: weekly ? Cadence.weekly : Cadence.daily,
      target: weekly ? (int.tryParse(v['target'] ?? '') ?? 1).clamp(1, 7) : 1,
      start: parseIsoDate(v['start'] ?? '') ?? (log.isEmpty ? null : log.reduce((a, b) => a.isBefore(b) ? a : b)),
      sankalpa: vow != null && vow > 0 ? vow : null,
      weekdays: {
        if (!weekly && !avoid)
          for (final d in (v['days'] ?? '').toLowerCase().split(RegExp(r'[,\s]+')))
            if (d.length >= 3 && _dayNames.contains(d.substring(0, 3))) _dayNames.indexOf(d.substring(0, 3)) + 1,
      },
      goal: goal,
      unit: (v['unit'] ?? '').replaceAll(RegExp(r'^["\x27]|["\x27]$'), ''),
      avoid: avoid,
      remind: parseClock(v['remind'] ?? ''),
      order: int.tryParse(v['order'] ?? ''),
      log: log,
      counts: counts,
      slips: slips,
      entries: _entries(entries),
      stem: stem,
      extra: extra,
      notes: notes);
}

String renderHabit(Habit h) {
  List<DateTime> sorted(Iterable<DateTime> d) => d.toList()..sort();
  final entries = [for (final d in sorted(h.entries.keys).reversed) h.entries[d]!];
  final lines = h.avoid
      ? [for (final d in sorted(h.slips)) '- ${isoDate(d)}: slip']
      : h.hasGoal
          ? [for (final d in sorted({...h.log, ...h.counts.keys})) '- ${isoDate(d)}: ${h.countOn(d)}']
          : [for (final d in sorted(h.log)) '- ${isoDate(d)}'];
  return [
    '---',
    'type: habit',
    'cadence: ${h.cadence.name}',
    if (h.cadence == Cadence.weekly) 'target: ${h.target}',
    'start: ${isoDate(h.start)}',
    if (h.sankalpa != null) 'sankalpa: ${h.sankalpa}',
    if (h.weekdays.isNotEmpty) 'days: ${(h.weekdays.toList()..sort()).map((d) => _dayNames[d - 1]).join(',')}',
    if (h.hasGoal) 'goal: ${h.goal}',
    if (h.hasGoal && h.unit.isNotEmpty) 'unit: ${h.unit}',
    if (h.avoid) 'avoid: true',
    if (h.remind != null) 'remind: ${clockText(h.remind!)}',
    if (h.order != null) 'order: ${h.order}',
    ...h.extra,
    '---',
    '# ${h.name}',
    '',
    if (h.notes.isNotEmpty) ...[h.notes, ''],
    '## Log',
    ...lines,
    if (entries.isNotEmpty) ...[
      '',
      '## Entries',
      for (final e in entries) ...[
        '### ${isoDate(e.day)}',
        [
          if (e.mood != null) 'mood: ${e.mood}',
          if (e.text.trim().isNotEmpty) _guard(e.text.trim()),
          for (final m in e.media) '![[$m]]',
        ].join('\n\n'),
        '',
      ],
    ],
    '',
  ].join('\n').replaceAll(RegExp(r'\n+$'), '\n');
}
