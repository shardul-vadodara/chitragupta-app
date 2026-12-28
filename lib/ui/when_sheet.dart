import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import 'scope.dart';

/// Asks when to be reminded. Null means the sheet was closed; a record with a
/// null time means the reminder should go.
Future<({DateTime? at})?> askWhen(BuildContext context, {DateTime? current}) async {
  final now = DateTime.now(), today = dateOnly(now);
  DateTime at(DateTime d, int h) => DateTime(d.year, d.month, d.day, h);
  final choices = [
    ('In an hour', now.add(const Duration(hours: 1))),
    if (now.hour < 18) ('This evening', at(today, 19)),
    ('Tomorrow morning', at(addDays(today, 1), 9)),
    ('Next Monday', at(addDays(weekStart(today), 7), 9)),
  ];
  final picked = await showSheet<Object>(
    context,
    (c) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final (name, t) in choices)
            ListTile(leading: const Icon(Icons.schedule), title: Text(name), trailing: Text(whenLabel(t, now)), onTap: () => Navigator.pop(c, t)),
          ListTile(leading: const Icon(Icons.edit_calendar_outlined), title: const Text('Pick a date and time'), onTap: () => Navigator.pop(c, 'pick')),
          if (current != null) ListTile(leading: const Icon(Icons.notifications_off_outlined), title: const Text('Remove reminder'), onTap: () => Navigator.pop(c, 'none')),
        ]),
      ),
    ),
  );
  if (picked is DateTime) return (at: picked);
  if (picked == 'none') return (at: null);
  if (picked != 'pick' || !context.mounted) return null;
  final first = current != null && current.isAfter(now) ? current : now.add(const Duration(hours: 1));
  final day = await showDatePicker(context: context, initialDate: first, firstDate: today, lastDate: DateTime(now.year + 10));
  if (day == null || !context.mounted) return null;
  final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(first));
  if (time == null) return null;
  return (at: DateTime(day.year, day.month, day.day, time.hour, time.minute));
}
