import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../core/dates.dart';
import '../core/habit.dart';
import '../services/native.dart';
import 'habit_form.dart';
import 'habits_page.dart';
import 'media.dart';
import 'note_card.dart';
import 'scope.dart';
import 'theme.dart';

void openHabit(BuildContext context, Habit h) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => HabitPage(stem: h.stem!)));

void openHabitDay(BuildContext context, Habit h, DateTime day) => showSheet<void>(context, (_) => HabitDaySheet(habit: h, day: day));

/// One habit's history: numbers, a month to look back over, and its journal.
class HabitPage extends StatefulWidget {
  const HabitPage({super.key, required this.stem});
  final String stem;
  @override
  State<HabitPage> createState() => _HabitPageState();
}

class _HabitPageState extends State<HabitPage> {
  late DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);

  Future<void> _delete(Habit h) async {
    final store = context.readStore, m = ScaffoldMessenger.of(context), nav = Navigator.of(context);
    final undo = await attempt(context, 'Deleting', () => store.trashHabit(h));
    if (undo == null) return;
    nav.pop();
    sayOn(m, '${h.name} moved to the vault’s trash', action: 'Undo', onAction: undo);
  }

  @override
  Widget build(BuildContext context) {
    final h = context.store.habits.where((h) => h.stem == widget.stem).firstOrNull, c = context.colors, now = DateTime.now();
    if (h == null) return const Scaffold();
    final journal = h.entries.values.toList()..sort((a, b) => b.day.compareTo(a.day));
    final unit = h.cadence == Cadence.weekly ? 'weeks' : 'days';
    Widget stat(String value, String name) => Expanded(
          child: Column(children: [
            Text(value, style: context.text.headlineSmall),
            Text(name, textAlign: TextAlign.center, style: context.text.bodySmall?.copyWith(color: c.onSurfaceVariant)),
          ]),
        );
    return Scaffold(
      appBar: AppBar(title: Text(h.name), actions: [
        IconButton(tooltip: 'Edit habit', icon: const Icon(Icons.edit_outlined), onPressed: () => editHabit(context, h)),
        PopupMenuButton<String>(itemBuilder: (_) => const [PopupMenuItem(value: 'delete', child: Text('Delete habit'))], onSelected: (_) => _delete(h)),
      ]),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(padding: const EdgeInsets.fromLTRB(12, 4, 12, 32), children: [
            Padding(padding: const EdgeInsets.fromLTRB(4, 0, 4, 12), child: Text([h.schedule, ?h.vowLabel(now), if (h.remind != null) 'Reminder ${clockText(h.remind!)}'].join(' · '), style: context.text.bodyMedium?.copyWith(color: c.onSurfaceVariant))),
            Card(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  stat('${h.streak(now)}', 'streak, $unit'),
                  stat('${h.best(now)}', 'best, $unit'),
                  stat('${(h.rate(now) * 100).round()}%', 'last 30 days'),
                  stat('${h.total(now)}', 'days in all'),
                ]),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 14),
                child: Column(children: [
                  Row(children: [
                    IconButton(tooltip: 'Previous month', icon: const Icon(Icons.chevron_left), onPressed: () => setState(() => _month = DateTime(_month.year, _month.month - 1))),
                    Expanded(child: Text('${months[_month.month - 1]} ${_month.year}', textAlign: TextAlign.center, style: context.text.titleMedium)),
                    IconButton(
                        tooltip: 'Next month',
                        icon: const Icon(Icons.chevron_right),
                        onPressed: _month.year == now.year && _month.month == now.month ? null : () => setState(() => _month = DateTime(_month.year, _month.month + 1))),
                  ]),
                  HabitMonth(habit: h, month: _month, onDay: (d) => openHabitDay(context, h, d)),
                  const SizedBox(height: 8),
                  Text('Tap any day to mark it or write about it', style: context.text.bodySmall?.copyWith(color: c.onSurfaceVariant)),
                ]),
              ),
            ),
            Padding(padding: const EdgeInsets.fromLTRB(4, 20, 4, 8), child: Text('Journal', style: context.text.titleMedium)),
            if (journal.isEmpty)
              Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: Text('What you write about a day is kept here, newest first.', style: context.text.bodyMedium?.copyWith(color: c.onSurfaceVariant))),
            for (final e in journal)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Card(
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => openHabitDay(context, h, e.day),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Expanded(child: Text(dayLabel(e.day, now), style: context.text.titleSmall)),
                          if (e.mood != null) Text('${moodFaces[e.mood!]} ${moodWords[e.mood!]}', style: context.text.labelMedium),
                        ]),
                        if (e.text.trim().isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(e.text.trim(), style: context.text.bodyLarge)),
                        for (final m in e.media) HabitMedia(name: m),
                      ]),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

class HabitMonth extends StatelessWidget {
  const HabitMonth({super.key, required this.habit, required this.month, required this.onDay});
  final Habit habit;
  final DateTime month;
  final ValueChanged<DateTime> onDay;

  @override
  Widget build(BuildContext context) {
    final c = context.colors, now = DateTime.now(), first = weekStart(month);
    final weeks = ((month.weekday - 1 + DateTime(month.year, month.month + 1, 0).day) / 7).ceil();
    Widget cell(DateTime d) {
      if (d.month != month.month) return const SizedBox(height: 46);
      final s = habit.stateOn(d, now), noted = habit.entries.containsKey(d);
      final (bg, fg, icon) = dayLook(s, c);
      return Semantics(
        button: s != DayState.future,
        label: '${dayLabel(d, now)}, ${stateWord(habit, s)}${noted ? ', has a note' : ''}',
        onTap: s == DayState.future ? null : () => onDay(d),
        excludeSemantics: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: s == DayState.future ? null : () => onDay(d),
          child: Container(
            height: 46,
            margin: const EdgeInsets.all(2),
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12), border: d == dateOnly(now) ? Border.all(color: c.primary, width: 2) : null),
            child: Stack(alignment: Alignment.center, children: [
              Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Text('${d.day}', style: context.text.labelLarge?.copyWith(color: fg, height: 1.1)),
                if (habit.hasGoal && habit.countOn(d) > 0)
                  Text('${habit.countOn(d)}', style: TextStyle(color: fg, fontSize: 10, height: 1.1))
                else if (icon != null)
                  Icon(icon, size: 12, color: fg),
              ]),
              if (noted) Positioned(top: 5, right: 5, child: CircleAvatar(radius: 3.5, backgroundColor: s == DayState.done ? c.tertiaryContainer : c.tertiary)),
            ]),
          ),
        ),
      );
    }

    return Column(children: [
      Row(children: [for (final w in weekdayNames) Expanded(child: Text(w, textAlign: TextAlign.center, style: context.text.labelSmall?.copyWith(color: c.onSurfaceVariant)))]),
      const SizedBox(height: 4),
      for (var w = 0; w < weeks; w++) Row(children: [for (var i = 0; i < 7; i++) Expanded(child: cell(addDays(first, w * 7 + i)))]),
    ]);
  }
}

class HabitMedia extends StatelessWidget {
  const HabitMedia({super.key, required this.name, this.onRemove});
  final String name;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final path = p.join(context.readStore.vault!.habitMediaDir, name);
    final Widget view = !File(path).existsSync()
        ? Text('$name is not in the vault', style: context.text.bodySmall)
        : isImage(path)
            ? ConstrainedBox(constraints: const BoxConstraints(maxHeight: 220), child: PhotoGrid(paths: [path]))
            : isVideo(path)
                ? ConstrainedBox(constraints: const BoxConstraints(maxHeight: 220), child: VideoTile(path: path))
                : ['m4a', 'mp3', 'ogg', 'opus', 'wav', 'aac'].contains(name.split('.').last.toLowerCase())
                    ? VoiceBar(note: null, path: path)
                    : ListTile(leading: const Icon(Icons.description_outlined), title: Text(name), onTap: () => Native.openFile(path));
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(children: [Expanded(child: view), if (onRemove != null) IconButton(tooltip: 'Remove', icon: const Icon(Icons.close), onPressed: onRemove)]),
    );
  }
}

/// One day of one habit, today or long ago: done or not, how it felt, what
/// happened, and anything worth keeping with it.
class HabitDaySheet extends StatefulWidget {
  const HabitDaySheet({super.key, required this.habit, required this.day});
  final Habit habit;
  final DateTime day;
  @override
  State<HabitDaySheet> createState() => _HabitDaySheetState();
}

class _HabitDaySheetState extends State<HabitDaySheet> {
  late final _was = widget.habit.entries[widget.day];
  late final _text = TextEditingController(text: _was?.text ?? '');
  late int? _mood = _was?.mood;
  late final _media = [...?_was?.media];
  final _new = <String>[]; // files not yet copied into the vault
  bool _busy = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  bool get _dirty => _text.text != (_was?.text ?? '') || _mood != _was?.mood || _new.isNotEmpty || _media.length != (_was?.media.length ?? 0);

  bool _kept = false;

  /// Saves what was written. Safe to call as the sheet goes away.
  Future<bool> _keep() async {
    if (!_dirty || _kept) return true;
    _kept = true;
    final store = context.readStore, text = _text.text.trim();
    final ok = await attempt(context, 'Saving', () async {
      final names = [for (final f in _new) await store.vault!.addHabitMedia(widget.habit.stem!, widget.day, f)];
      await store.updateHabit(widget.habit, (h) => h.setEntry(HabitEntry(widget.day, mood: _mood, text: text, media: [..._media, ...names])));
      return true;
    });
    return _kept = ok == true;
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    if (context.recorder.active) await _record();
    if (!mounted) return;
    final nav = Navigator.of(context), ok = await _keep();
    if (!mounted) return;
    ok ? nav.pop() : setState(() => _busy = false);
  }

  Future<void> _record() async {
    final r = context.recorder;
    if (r.active) {
      final got = await r.stop();
      if (got != null && mounted) setState(() => _new.add(got.$1));
      return;
    }
    final why = await r.start();
    if (why != null && mounted) context.say(why);
  }

  Future<void> _photos() async {
    final f = await attempt(context, 'Choosing photos', () => pickPaths(type: FileType.image));
    if (f != null && mounted) setState(() => _new.addAll(f));
  }

  Future<void> _count(Habit h, int n) => attempt(context, 'Saving', () => context.readStore.updateHabit(h, (x) => x.setCount(widget.day, n)));

  @override
  Widget build(BuildContext context) {
    final h = context.store.habits.where((x) => x.stem == widget.habit.stem).firstOrNull ?? widget.habit;
    final now = DateTime.now(), c = context.colors, state = h.stateOn(widget.day, now), recorder = context.recorder;
    return PopScope(
      canPop: !_dirty && !recorder.active,
      onPopInvokedWithResult: (did, _) async {
        // Closing the sheet, by any means, keeps what was written.
        did ? await _keep() : await _save();
      },
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(h.name, style: context.text.titleLarge),
                  Text(h.hasGoal ? '${dayLabel(widget.day, now)} · ${h.countOn(widget.day)} of ${h.goal} ${h.unit}'.trim() : '${dayLabel(widget.day, now)} · ${stateWord(h, state)}',
                      style: context.text.bodyMedium?.copyWith(color: c.onSurfaceVariant)),
                ]),
              ),
              if (h.hasGoal) IconButton(tooltip: 'One less', icon: const Icon(Icons.remove_circle_outline), onPressed: h.countOn(widget.day) == 0 ? null : () => _count(h, h.countOn(widget.day) - 1)),
              HabitTick(habit: h, day: widget.day),
              if (h.hasGoal) IconButton(tooltip: 'One more', icon: const Icon(Icons.add_circle_outline), onPressed: () => _count(h, h.countOn(widget.day) + 1)),
            ]),
            const SizedBox(height: 18),
            Text('How was it?', style: context.text.titleSmall),
            const SizedBox(height: 6),
            Row(children: [
              for (var m = 1; m <= 5; m++)
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: _mood == m,
                    label: moodWords[m],
                    onTap: () => setState(() => _mood = _mood == m ? null : m),
                    excludeSemantics: true,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => setState(() => _mood = _mood == m ? null : m),
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        decoration: BoxDecoration(color: _mood == m ? c.primaryContainer : c.surfaceContainerLow, borderRadius: BorderRadius.circular(14)),
                        child: Column(children: [Text(moodFaces[m], style: const TextStyle(fontSize: 24)), Text(moodWords[m], style: context.text.labelSmall)]),
                      ),
                    ),
                  ),
                ),
            ]),
            const SizedBox(height: 14),
            TextField(
                controller: _text,
                minLines: 3,
                maxLines: 8,
                onChanged: (_) => setState(() {}),
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(hintText: 'What happened?', filled: true, fillColor: c.surfaceContainerLowest, border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)))),
            for (final m in _media) HabitMedia(name: m, onRemove: () => setState(() => _media.remove(m))),
            for (final f in _new)
              ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: isImage(f) ? SizedBox.square(dimension: 44, child: PhotoGrid.photo(context, f, width: 120)) : const Icon(Icons.mic_none),
                  title: Text(isImage(f) ? 'Photo' : 'Recording'),
                  trailing: IconButton(tooltip: 'Remove', icon: const Icon(Icons.close), onPressed: () => setState(() => _new.remove(f)))),
            const SizedBox(height: 10),
            Row(children: [
              IconButton(tooltip: 'Add photos', icon: const Icon(Icons.add_photo_alternate_outlined), onPressed: _photos),
              ListenableBuilder(
                listenable: recorder,
                builder: (_, _) => recorder.active
                    ? TextButton.icon(onPressed: _record, icon: Icon(Icons.stop_circle, color: c.error), label: Text('Stop · ${formatDuration(recorder.elapsed)}'))
                    : IconButton(tooltip: 'Record', icon: const Icon(Icons.mic_none), onPressed: _record),
              ),
              const Spacer(),
              FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(110, 48)), onPressed: _busy ? null : _save, child: const Text('Done')),
            ]),
          ]),
        ),
      ),
    );
  }
}
