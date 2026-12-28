import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../core/habit.dart';
import 'habit_form.dart';
import 'habit_page.dart';
import 'scope.dart';
import 'theme.dart';

/// One tap marks a day. A counted habit goes up by one each tap and starts
/// again after the goal, holding clears it; an avoided one logs a slip.
class HabitTick extends StatelessWidget {
  const HabitTick({super.key, required this.habit, required this.day, this.size = 48});
  final Habit habit;
  final DateTime day;
  final double size;

  @override
  Widget build(BuildContext context) {
    final h = habit, now = DateTime.now(), state = h.stateOn(day, now), c = context.colors;
    final (bg, fg, icon) = dayLook(state, c);
    final store = context.readStore;
    void change(void Function(Habit) f) {
      HapticFeedback.lightImpact();
      attempt(context, 'Saving', () => store.updateHabit(h, f));
    }

    final count = h.countOn(day);
    final label = '${h.name}, ${dayLabel(day, now)}: ${h.hasGoal ? '$count of ${h.goal}' : stateWord(h, state)}';
    final tap = state == DayState.future ? null : () => change((x) => h.hasGoal ? x.setCount(day, count >= h.goal! ? 0 : count + 1) : x.toggle(day));
    return Semantics(
      button: true,
      label: label,
      onTap: tap, // the child's own is left out with the rest of it
      excludeSemantics: true,
      child: InkResponse(
        radius: size * 0.7,
        onTap: tap,
        onLongPress: h.hasGoal && count > 0 ? () => change((x) => x.setCount(day, 0)) : null,
        child: SizedBox.square(
          dimension: size + 8,
          child: Center(
            child: Stack(alignment: Alignment.center, children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                width: size,
                height: size,
                decoration: BoxDecoration(shape: BoxShape.circle, color: h.hasGoal && state != DayState.done ? c.surfaceContainerHigh : bg),
              ),
              if (h.hasGoal && count > 0 && state != DayState.done)
                SizedBox.square(dimension: size - 3, child: CircularProgressIndicator(value: (count / h.goal!).clamp(0, 1), strokeWidth: 4, color: c.tertiary)),
              if (h.hasGoal && state != DayState.done)
                Text('$count', style: context.text.titleSmall)
              else if (icon != null)
                Icon(icon, color: fg, size: size * 0.5),
            ]),
          ),
        ),
      ),
    );
  }
}

String stateWord(Habit h, DayState s) => switch (s) {
      DayState.done => h.avoid ? 'kept clear' : 'done',
      DayState.partial => 'part done',
      DayState.missed => h.avoid ? 'slipped' : 'missed',
      DayState.open => 'not yet done',
      DayState.off => 'not asked for',
      DayState.future => 'still to come',
    };

class StreakLabel extends StatelessWidget {
  const StreakLabel({super.key, required this.habit});
  final Habit habit;
  @override
  Widget build(BuildContext context) {
    final n = habit.streak(DateTime.now()), unit = habit.cadence == Cadence.weekly ? 'week' : 'day';
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.local_fire_department_rounded, size: 18, color: n > 0 ? context.colors.tertiary : context.colors.outline),
      const SizedBox(width: 2),
      Text('$n', semanticsLabel: '$n $unit streak', style: context.text.labelLarge),
    ]);
  }
}

/// All habits for one day. The strip picks the day, so filling in yesterday
/// works exactly as today does.
class HabitsPage extends StatefulWidget {
  const HabitsPage({super.key, required this.actions});
  final List<Widget> actions;
  @override
  State<HabitsPage> createState() => _HabitsPageState();
}

class _HabitsPageState extends State<HabitsPage> {
  DateTime? _picked; // null follows today, past midnight too
  bool _sorting = false;

  Future<void> _reorder(int from, int to) async {
    final store = context.readStore, list = [...store.habits];
    list.insert(to, list.removeAt(from));
    await attempt(context, 'Saving the order', () async {
      for (var i = 0; i < list.length; i++) {
        if (list[i].order != i) await store.updateHabit(list[i], (h) => h.order = i);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store, c = context.colors, now = DateTime.now(), today = dateOnly(now), day = _picked ?? today;
    final habits = store.habits;
    final asked = habits.where((h) => h.asked(day) && !day.isBefore(h.start)).toList();
    final rest = habits.where((h) => !asked.contains(h)).toList();
    final done = asked.where((h) => h.done(day, now)).length;
    return Scaffold(
      appBar: AppBar(
        title: Text(_sorting ? 'Drag to arrange' : 'Habits'),
        actions: [
          if (habits.length > 1) IconButton(tooltip: _sorting ? 'Done arranging' : 'Arrange', icon: Icon(_sorting ? Icons.check : Icons.swap_vert), onPressed: () => setState(() => _sorting = !_sorting)),
          if (!_sorting) ...widget.actions,
        ],
      ),
      floatingActionButton: _sorting ? null : FloatingActionButton.extended(heroTag: 'habit', onPressed: () => editHabit(context), icon: const Icon(Icons.add), label: const Text('New habit')),
      body: habits.isEmpty
          ? const EmptyState(icon: Icons.spa_outlined, title: 'Keep something daily', hint: 'Add a habit to do, a count to reach, or something to avoid. You can note how each day went.')
          : _sorting
              ? ReorderableListView(
                  padding: const EdgeInsets.all(12),
                  onReorderItem: _reorder,
                  children: [for (final h in habits) ListTile(key: ValueKey(h.stem), title: Text(h.name), leading: const Icon(Icons.drag_handle))],
                )
              : Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 680),
                    child: Column(children: [
                      SizedBox(
                        height: 52 + MediaQuery.textScalerOf(context).scale(26), // grows with the text size
                        child: ListView.builder(
                          scrollDirection: Axis.horizontal,
                          reverse: true,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          itemCount: 60,
                          itemBuilder: (_, i) => _DayChip(day: addDays(today, -i), habits: habits, selected: addDays(today, -i) == day, onTap: () => setState(() => _picked = i == 0 ? null : addDays(today, -i))),
                        ),
                      ),
                      Expanded(
                        child: ListView(padding: const EdgeInsets.fromLTRB(12, 8, 12, 96), children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(4, 4, 4, 10),
                            child: Row(children: [
                              Expanded(child: Text(dayLabel(day, now), style: context.text.titleLarge)),
                              Text('$done of ${asked.length} done', style: context.text.labelLarge?.copyWith(color: c.onSurfaceVariant)),
                            ]),
                          ),
                          for (final h in asked) _HabitCard(habit: h, day: day),
                          if (rest.isNotEmpty) ...[
                            Padding(padding: const EdgeInsets.fromLTRB(4, 14, 4, 8), child: Text('Not asked for on this day', style: context.text.labelLarge?.copyWith(color: c.onSurfaceVariant))),
                            for (final h in rest) _HabitCard(habit: h, day: day),
                          ],
                        ]),
                      ),
                    ]),
                  ),
                ),
    );
  }
}

class _DayChip extends StatelessWidget {
  const _DayChip({required this.day, required this.habits, required this.selected, required this.onTap});
  final DateTime day;
  final List<Habit> habits;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors, now = DateTime.now();
    final asked = habits.where((h) => h.asked(day) && !day.isBefore(h.start));
    final done = asked.where((h) => h.done(day, now)).length;
    final part = asked.isEmpty ? 0.0 : done / asked.length;
    return Semantics(
      button: true,
      selected: selected,
      label: '${dayLabel(day, now)}, $done of ${asked.length} done',
      onTap: onTap,
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          width: 38 + MediaQuery.textScalerOf(context).scale(14),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), color: selected ? c.primaryContainer : null),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Text(weekdayNames[day.weekday - 1], maxLines: 1, softWrap: false, style: context.text.labelSmall?.copyWith(color: c.onSurfaceVariant)),
            const SizedBox(height: 4),
            SizedBox.square(
              dimension: 38,
              child: Stack(alignment: Alignment.center, children: [
                SizedBox.square(dimension: 36, child: CircularProgressIndicator(value: part, strokeWidth: 3, backgroundColor: c.outlineVariant.withValues(alpha: 0.6))),
                Text('${day.day}', textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3), style: context.text.labelLarge?.copyWith(fontWeight: selected ? FontWeight.w800 : null)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class _HabitCard extends StatelessWidget {
  const _HabitCard({required this.habit, required this.day});
  final Habit habit;
  final DateTime day;

  @override
  Widget build(BuildContext context) {
    final h = habit, c = context.colors, now = DateTime.now(), entry = h.entries[day];
    final under = h.vowLabel(now) ?? (h.cadence == Cadence.weekly ? '${h.weekCount(weekStart(day))} of ${h.target} this week' : h.hasGoal ? '${h.countOn(day)} of ${h.goal} ${h.unit}'.trim() : h.schedule);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => openHabit(context, h),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 10, 4, 10),
            child: Row(children: [
              HabitTick(habit: h, day: day),
              const SizedBox(width: 10),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(h.name, style: context.text.titleMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
                  Text(under, style: context.text.bodySmall?.copyWith(color: c.onSurfaceVariant)),
                  const SizedBox(height: 7),
                  Row(children: [
                    ExcludeSemantics(
                      child: Row(children: [
                        for (var i = 6; i >= 0; i--) _dot(context, h.stateOn(addDays(day, -i), now)),
                      ]),
                    ),
                    const SizedBox(width: 8),
                    StreakLabel(habit: h),
                  ]),
                  if (entry != null && entry.text.trim().isNotEmpty)
                    Padding(padding: const EdgeInsets.only(top: 6), child: Text(entry.text.trim(), maxLines: 2, overflow: TextOverflow.ellipsis, style: context.text.bodyMedium)),
                ]),
              ),
              if (!day.isAfter(dateOnly(now)))
                IconButton(
                  tooltip: entry == null ? 'Write about ${dayLabel(day, now).toLowerCase()}' : 'Read or edit the note',
                  color: entry == null ? c.onSurfaceVariant : c.tertiary,
                  icon: entry?.mood != null ? Text(moodFaces[entry!.mood!], style: const TextStyle(fontSize: 22)) : Icon(entry == null ? Icons.edit_note : Icons.sticky_note_2),
                  onPressed: () => openHabitDay(context, h, day),
                ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _dot(BuildContext context, DayState s) {
    final (bg, fg, _) = dayLook(s, context.colors);
    return Container(
      width: 14,
      height: 14,
      margin: const EdgeInsets.only(right: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(5), border: s == DayState.done ? null : Border.all(color: fg.withValues(alpha: 0.35))),
      child: s == DayState.missed ? Icon(Icons.close, size: 9, color: fg) : null,
    );
  }
}
