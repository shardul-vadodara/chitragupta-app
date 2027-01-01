import 'dates.dart';

enum _Unit { day, week, month, year }

const _days = ['monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday'];

/// How often something comes back, in the words the Obsidian Tasks plugin
/// uses: "every day", "every 2 weeks", "every week on Monday, Thursday".
class Repeat {
  Repeat._(this.rule, this._unit, this._n, this._on, this._date);
  final String rule; // as written, so a file reads back the same
  final _Unit _unit;
  final int _n;
  final Set<int> _on; // weekdays, 1 to 7
  final int? _date; // of the month

  /// The weekdays named, 1 to 7; empty when none are.
  Set<int> get weekdays => _on;

  /// Null for a rule this app does not know, which then stays as text.
  static Repeat? parse(String? s) {
    final m = RegExp(r'^every +(?:(\d{1,3}) +)?(day|week|weekday|month|year)s?(?: +on +(.+))?$', caseSensitive: false).firstMatch(s?.trim() ?? '');
    if (m == null) return null;
    final n = int.parse(m[1] ?? '1'), word = m[2]!.toLowerCase(), on = m[3]?.toLowerCase();
    if (n == 0) return null;
    if (word == 'weekday') return n == 1 && on == null ? Repeat._(s!.trim(), _Unit.week, 1, const {1, 2, 3, 4, 5}, null) : null;
    final unit = _Unit.values.byName(word);
    if (on == null) return Repeat._(s!.trim(), unit, n, const {}, null);
    if (n != 1) return null;
    if (unit == _Unit.month) {
      final d = int.tryParse(RegExp(r'^the (\d{1,2})(?:st|nd|rd|th)$').firstMatch(on)?[1] ?? '') ?? 0;
      return d < 1 || d > 31 ? null : Repeat._(s!.trim(), unit, 1, const {}, d);
    }
    if (unit != _Unit.week) return null;
    final days = <int>{};
    for (final w in on.split(RegExp(r'\s*(?:,|&|\band\b)\s*')).where((w) => w.isNotEmpty)) {
      final i = w.length < 3 ? -1 : _days.indexWhere((d) => d.startsWith(w));
      if (i < 0) return null;
      days.add(i + 1);
    }
    return days.isEmpty ? null : Repeat._(s!.trim(), unit, 1, days, null);
  }

  static Repeat weekly(Iterable<int> days) {
    String name(int d) => '${_days[d - 1][0].toUpperCase()}${_days[d - 1].substring(1)}';
    return parse('every week on ${(days.toList()..sort()).map(name).join(', ')}')!;
  }

  /// "every month" begun on the 31st means the last day of a shorter month,
  /// and the 31st again after it, so the day is written down.
  Repeat startingAt(DateTime d) {
    if (_unit != _Unit.month || _date != null || _n != 1 || d.day < 29) return this;
    return parse('every month on the ${d.day}${d.day == 31 ? 'st' : 'th'}')!;
  }

  /// [d], or the first day after it that this rule falls on.
  DateTime firstFrom(DateTime d) => _on.isEmpty || _on.contains(d.weekday) ? d : next(d, d);

  /// The first time after both [last] and [now].
  DateTime next(DateTime last, DateTime now) {
    final after = last.isAfter(now) ? last : now;
    for (var i = 1;; i++) {
      final d = _step(last, i);
      if (d != null && d.isAfter(after)) return d;
    }
  }

  DateTime? _step(DateTime a, int i) {
    DateTime at(int y, int m, int d) => DateTime(y, m, d, a.hour, a.minute);
    DateTime clamped(int y, int m, int d) {
      final last = DateTime(y, m + 1, 0).day;
      return at(y, m, d > last ? last : d);
    }

    switch (_unit) {
      case _Unit.day:
        return at(a.year, a.month, a.day + i * _n);
      case _Unit.week when _on.isEmpty:
        return at(a.year, a.month, a.day + i * _n * 7);
      case _Unit.week:
        final d = at(a.year, a.month, a.day + i);
        return _on.contains(d.weekday) ? d : null;
      case _Unit.month:
        // The rest of this month too: "on the 31st" may still be ahead.
        return clamped(a.year, a.month + (i - (_date == null ? 0 : 1)) * _n, _date ?? a.day);
      case _Unit.year:
        return clamped(a.year + i * _n, a.month, a.day);
    }
  }

  String get label {
    if (_on.length == 5 && !_on.contains(6) && !_on.contains(7)) return 'Every weekday';
    if (_on.isNotEmpty) return 'Every ${[for (final d in _on.toList()..sort()) weekdayNames[d - 1]].join(', ')}';
    return '${rule[0].toUpperCase()}${rule.substring(1)}';
  }

  @override
  bool operator ==(Object other) => other is Repeat && other.rule.toLowerCase() == rule.toLowerCase();
  @override
  int get hashCode => rule.toLowerCase().hashCode;
}
