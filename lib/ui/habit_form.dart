import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../core/habit.dart';
import 'scope.dart';

Future<void> editHabit(BuildContext context, [Habit? h]) => showSheet<void>(context, (_) => HabitForm(habit: h));

enum _Way {
  doIt('Do it', 'Tick each day it is done'),
  count('Count', 'Reach a number each day, such as 8 glasses'),
  avoid('Avoid', 'Kept every day unless you log a slip');

  const _Way(this.label, this.hint);
  final String label, hint;
}

class HabitForm extends StatefulWidget {
  const HabitForm({super.key, this.habit});
  final Habit? habit;
  @override
  State<HabitForm> createState() => _HabitFormState();
}

class _HabitFormState extends State<HabitForm> {
  late final Habit? h = widget.habit;
  late final _name = TextEditingController(text: h?.name);
  late final _goal = TextEditingController(text: '${h?.goal ?? 8}');
  late final _unit = TextEditingController(text: h?.unit);
  late final _vow = TextEditingController(text: '${h?.sankalpa ?? 40}');
  late var _way = h == null ? _Way.doIt : (h!.avoid ? _Way.avoid : (h!.hasGoal ? _Way.count : _Way.doIt));
  late var _weekly = h?.cadence == Cadence.weekly;
  late var _times = h?.target ?? 3;
  late final _days = {...?h?.weekdays};
  late var _hasVow = h?.sankalpa != null;
  late int? _remind = h?.remind;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_name, _goal, _unit, _vow]) {
      c.dispose();
    }
    super.dispose();
  }

  void _apply(Habit x) {
    final weekly = _weekly && _way != _Way.avoid;
    x
      ..name = _name.text.trim().replaceAll('\n', ' ')
      ..cadence = weekly ? Cadence.weekly : Cadence.daily
      ..target = weekly ? _times : 1
      ..weekdays = weekly || _way == _Way.avoid || _days.length == 7 ? {} : {..._days}
      ..avoid = _way == _Way.avoid
      ..goal = _way == _Way.count ? (int.tryParse(_goal.text) ?? 1).clamp(1, 100000) : null
      ..unit = _unit.text.trim()
      ..sankalpa = _hasVow ? (int.tryParse(_vow.text) ?? 40).clamp(1, 3650) : null
      ..remind = _remind;
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) return context.say('Give the habit a name');
    setState(() => _busy = true);
    final store = context.readStore, nav = Navigator.of(context);
    final ok = await attempt(context, 'Saving', () async {
      if (h == null) {
        final x = Habit('');
        _apply(x);
        await store.addHabit(x);
      } else {
        await store.updateHabit(h!, _apply);
      }
      return true;
    });
    if (_remind != null) await store.notifier.askPermission();
    if (!mounted) return;
    ok == true ? nav.pop() : setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    Widget number(TextEditingController c, String label) => TextField(
        controller: c, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly], decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), isDense: true));
    const gap = SizedBox(height: 14);
    // Changing the way a habit is counted would make its past log unreadable.
    final fixed = h != null && (h!.log.isNotEmpty || h!.slips.isNotEmpty || h!.counts.isNotEmpty);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(h == null ? 'New habit' : 'Edit habit', style: context.text.titleLarge),
          gap,
          TextField(controller: _name, autofocus: h == null, textCapitalization: TextCapitalization.sentences, decoration: const InputDecoration(labelText: 'Name', border: OutlineInputBorder())),
          if (!fixed) ...[
            gap,
            SegmentedButton<_Way>(
                showSelectedIcon: false, segments: [for (final w in _Way.values) ButtonSegment(value: w, label: Text(w.label))], selected: {_way}, onSelectionChanged: (s) => setState(() => _way = s.first)),
            Padding(padding: const EdgeInsets.only(top: 6), child: Text(_way.hint, style: context.text.bodySmall)),
          ],
          if (_way == _Way.count) ...[
            gap,
            Row(children: [
              SizedBox(width: 110, child: number(_goal, 'Goal')),
              const SizedBox(width: 10),
              Expanded(child: TextField(controller: _unit, decoration: const InputDecoration(labelText: 'Of what (optional)', hintText: 'glasses', border: OutlineInputBorder(), isDense: true))),
            ]),
          ],
          if (_way != _Way.avoid) ...[
            gap,
            Text('How often', style: context.text.titleSmall),
            const SizedBox(height: 6),
            SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: const [ButtonSegment(value: false, label: Text('On set days')), ButtonSegment(value: true, label: Text('Times a week'))],
                selected: {_weekly},
                onSelectionChanged: (s) => setState(() => _weekly = s.first)),
            const SizedBox(height: 10),
            if (_weekly)
              Row(children: [
                IconButton(tooltip: 'Fewer', icon: const Icon(Icons.remove_circle_outline), onPressed: _times > 1 ? () => setState(() => _times--) : null),
                Text('$_times× a week', style: context.text.titleMedium),
                IconButton(tooltip: 'More', icon: const Icon(Icons.add_circle_outline), onPressed: _times < 7 ? () => setState(() => _times++) : null),
              ])
            else
              Wrap(spacing: 6, children: [
                for (var d = 1; d <= 7; d++)
                  FilterChip(
                      label: Text(weekdayNames[d - 1]),
                      showCheckmark: false,
                      selected: _days.isEmpty || _days.contains(d),
                      onSelected: (on) => setState(() {
                            if (_days.isEmpty) _days.addAll([1, 2, 3, 4, 5, 6, 7]);
                            on ? _days.add(d) : _days.remove(d);
                          })),
              ]),
          ],
          SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Saṅkalpa'), subtitle: const Text('A vow for a set number of days'), value: _hasVow, onChanged: (v) => setState(() => _hasVow = v)),
          if (_hasVow) Align(alignment: Alignment.centerLeft, child: SizedBox(width: 140, child: number(_vow, 'Days'))),
          SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Reminder'),
              subtitle: _remind == null ? null : Text(clockText(_remind!)),
              value: _remind != null,
              onChanged: (on) async {
                if (!on) return setState(() => _remind = null);
                final t = await showTimePicker(context: context, initialTime: const TimeOfDay(hour: 7, minute: 0));
                if (t != null && mounted) setState(() => _remind = t.hour * 60 + t.minute);
              }),
          gap,
          FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(0, 50)), onPressed: _busy ? null : _save, child: Text(h == null ? 'Add habit' : 'Save')),
        ]),
      ),
    );
  }
}
