import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../core/repeat.dart';
import 'scope.dart';

typedef When = ({DateTime? at, Repeat? repeat});

/// Asks when to be reminded, and how often. Null means the sheet was closed;
/// a record with a null time means the reminder should go.
Future<When?> askWhen(BuildContext context, {DateTime? current, Repeat? repeat}) async {
  final got = await showSheet<({Object pick, Repeat? repeat})>(context, (_) => _WhenSheet(current: current, repeat: repeat));
  if (got == null || !context.mounted) return null;
  var at = got.pick is DateTime ? got.pick as DateTime : null;
  if (got.pick == 'none') return (at: null, repeat: null);
  if (at == null) {
    final now = DateTime.now();
    at = await pickDateTime(context, current != null && current.isAfter(now) ? current : now.add(const Duration(hours: 1)));
    if (at == null) return null;
  }
  final rule = got.repeat?.startingAt(at);
  return (at: rule?.firstFrom(at) ?? at, repeat: rule);
}

/// The system's date and time pickers, one after the other.
Future<DateTime?> pickDateTime(BuildContext context, DateTime first) async {
  final now = DateTime.now(), today = dateOnly(now);
  final day = await showDatePicker(context: context, initialDate: first.isBefore(today) ? today : first, firstDate: today, lastDate: DateTime(now.year + 10));
  if (day == null || !context.mounted) return null;
  final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(first));
  return time == null ? null : DateTime(day.year, day.month, day.day, time.hour, time.minute);
}

class _WhenSheet extends StatefulWidget {
  const _WhenSheet({this.current, this.repeat});
  final DateTime? current;
  final Repeat? repeat;
  @override
  State<_WhenSheet> createState() => _WhenSheetState();
}

class _WhenSheetState extends State<_WhenSheet> {
  static final _choices = [
    ('Never', null),
    ('Daily', Repeat.parse('every day')),
    ('Weekdays', Repeat.parse('every weekday')),
    ('Weekly', Repeat.parse('every week')),
    ('Monthly', Repeat.parse('every month')),
    ('Yearly', Repeat.parse('every year')),
  ];
  late Repeat? _repeat = widget.repeat;
  late final _days = {...?widget.repeat?.weekdays};

  bool get _weekly => _repeat != null && (_repeat == _choices[3].$2 || _repeat!.weekdays.isNotEmpty && _repeat != _choices[2].$2);

  void _day(int d) => setState(() {
        if (!_days.remove(d)) _days.add(d);
        _repeat = _days.isEmpty ? _choices[3].$2 : Repeat.weekly(_days);
      });

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now(), today = dateOnly(now), current = widget.current;
    DateTime at(DateTime d, int h) => DateTime(d.year, d.month, d.day, h);
    // One of another shape, such as "every 2 weeks" written in Obsidian, has a chip of its own.
    final odd = _repeat != null && !_weekly && !_choices.any((c) => c.$2 == _repeat);
    void done(Object pick) => Navigator.pop(context, (pick: pick, repeat: _repeat));
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text('Repeat', style: context.text.titleSmall)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(spacing: 8, runSpacing: 4, children: [
              for (final (name, r) in _choices)
                ChoiceChip(
                    label: Text(name),
                    selected: name == 'Weekly' ? _weekly : _repeat == r,
                    showCheckmark: false,
                    onSelected: (_) => setState(() {
                          _repeat = r;
                          _days.clear();
                        })),
              if (odd) ChoiceChip(label: Text(_repeat!.label), selected: true, showCheckmark: false, onSelected: (_) {}),
            ]),
          ),
          if (_weekly)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Wrap(spacing: 6, runSpacing: 4, children: [
                for (final (i, d) in weekdayNames.indexed) FilterChip(label: Text(d), selected: _days.contains(i + 1), showCheckmark: false, visualDensity: VisualDensity.compact, onSelected: (_) => _day(i + 1)),
              ]),
            ),
          const Divider(height: 24),
          if (current != null && _repeat != widget.repeat)
            ListTile(leading: Icon(Icons.check, color: context.colors.primary), title: const Text('Keep this time'), trailing: Text(whenLabel(current, now)), onTap: () => done(current)),
          for (final (name, t) in [
            ('In an hour', now.add(const Duration(hours: 1))),
            if (now.hour < 18) ('This evening', at(today, 19)),
            ('Tomorrow morning', at(addDays(today, 1), 9)),
            ('Next Monday', at(addDays(weekStart(today), 7), 9)),
          ])
            ListTile(leading: const Icon(Icons.schedule), title: Text(name), trailing: Text(whenLabel(t, now)), onTap: () => done(t)),
          ListTile(leading: const Icon(Icons.edit_calendar_outlined), title: const Text('Pick a date and time'), onTap: () => done('pick')),
          if (current != null) ListTile(leading: const Icon(Icons.notifications_off_outlined), title: const Text('Remove reminder'), onTap: () => done('none')),
        ]),
      ),
    );
  }
}
