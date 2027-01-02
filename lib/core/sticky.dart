import 'dates.dart';
import 'repeat.dart';
import 'tasks.dart';

/// Colours a sticky note can have, by the name kept in the file.
const stickyColours = ['yellow', 'green', 'blue', 'pink', 'purple', 'orange'];

enum StickyState { calm, near, late }

/// What makes a note a sticky one: a goal, or something to renew by a date.
class Sticky {
  const Sticky({this.renewal = false, this.due, this.every, this.remind = const [], this.monthly = false, this.colour = 'green', this.done});
  final bool renewal;
  final DateTime? due; // a day; a goal may have none
  final Repeat? every; // null for a renewal that comes once
  final List<int> remind; // days before [due]
  final bool monthly; // a look at it on the first of each month
  final String colour;
  final DateTime? done; // when it was finished: off the board from then

  static const usualReminders = [30, 7, 1];

  Sticky copy({DateTime? due, DateTime? done, bool open = false}) =>
      Sticky(renewal: renewal, due: due ?? this.due, every: every, remind: remind, monthly: monthly, colour: colour, done: open ? null : done ?? this.done);

  /// Renewed, or reached. One that comes back moves to its next day.
  Sticky finish(DateTime now) => switch ((due, every)) {
        (final d?, final r?) when renewal => copy(due: dateOnly(r.next(d, now))),
        _ => copy(done: dateOnly(now)),
      };

  /// Near from the day of the first reminder, and always within a month.
  StickyState state(DateTime now) {
    if (due == null || done != null) return StickyState.calm;
    final left = daysBetween(now, due!), from = remind.fold(30, (a, b) => a > b ? a : b);
    return left < 0 ? StickyState.late : left <= from ? StickyState.near : StickyState.calm;
  }

  /// "12 days left", or how long ago it was due.
  String? left(DateTime now) {
    if (done != null) return renewal ? 'Done' : 'Reached';
    if (due == null) return null;
    final d = daysBetween(now, due!), n = d.abs();
    if (d == 0) return 'Due today';
    if (d == 1) return 'Due tomorrow';
    final much = n < 60 ? '$n ${n == 1 ? 'day' : 'days'}' : n < 730 ? '${(n / 30.44).round()} months' : '${n ~/ 365.25} years';
    return d < 0 ? '$much overdue' : '$much left';
  }

  /// What wants doing first: renewals due soon, then goals, then the rest.
  static int order(Sticky a, Sticky b, DateTime now) {
    int rank(Sticky s) => s.renewal ? (s.state(now) == StickyState.calm ? 2 : 0) : 1;
    final c = rank(a).compareTo(rank(b));
    if (c != 0) return c;
    if (a.due == null || b.due == null) return a.due == b.due ? 0 : (a.due == null ? 1 : -1);
    return a.due!.compareTo(b.due!);
  }

  /// When to remind, and in what words.
  Iterable<(String, DateTime, String)> reminders(DateTime now) sync* {
    if (done != null) return;
    if (due case final d?) {
      for (final n in {...remind}) {
        final at = DateTime(d.year, d.month, d.day - n, defaultReminderHour);
        if (at.isAfter(now)) yield ('${isoDate(d)}-$n', at, '${renewal ? 'Renew' : 'Due'} ${n == 0 ? 'today' : n == 1 ? 'tomorrow' : 'in $n days'}${n < 2 ? '' : ', by ${d.day} ${months[d.month - 1]} ${d.year}'}');
      }
    }
    if (monthly) {
      for (var i = 0; i < 4; i++) {
        final at = DateTime(now.year, now.month + i, 1, defaultReminderHour);
        if (at.isAfter(now)) yield (isoDate(at), at, 'How is this goal going?');
      }
    }
  }

  static Sticky? parse(Map v) {
    final kind = '${v['sticky'] ?? ''}'.trim().toLowerCase();
    if (kind != 'goal' && kind != 'renewal') return null;
    DateTime? day(String k) => switch (DateTime.tryParse('${v[k] ?? ''}'.trim())) { final d? => dateOnly(d), null => null };
    final colour = '${v['sticky_color'] ?? ''}'.trim().toLowerCase(), renewal = kind == 'renewal';
    final days = [for (final m in RegExp(r'\d{1,3}').allMatches('${v['sticky_remind'] ?? ''}')) int.parse(m[0]!)];
    return Sticky(
        renewal: renewal,
        due: day('sticky_due'),
        every: Repeat.parse('${v['sticky_repeat'] ?? ''}'),
        remind: days,
        monthly: v['sticky_monthly'] == true,
        colour: stickyColours.contains(colour) ? colour : (renewal ? 'yellow' : 'green'),
        done: day('sticky_done'));
  }

  /// Its properties, each with the line that writes it; null where there is none.
  static Map<String, String?> write(Sticky? s) => {
        'sticky': s == null ? null : (s.renewal ? 'renewal' : 'goal'),
        'sticky_due': s?.due == null ? null : isoDate(s!.due!),
        'sticky_repeat': s?.every == null ? null : '"${s!.every!.rule}"',
        'sticky_remind': s == null || s.remind.isEmpty ? null : '[${s.remind.join(', ')}]',
        'sticky_monthly': s?.monthly ?? false ? 'true' : null,
        'sticky_color': s?.colour,
        'sticky_done': s?.done == null ? null : isoDate(s!.done!),
      };
}
