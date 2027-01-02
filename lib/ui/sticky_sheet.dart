import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../core/note.dart';
import '../core/repeat.dart';
import '../core/sticky.dart';
import '../core/tasks.dart';
import '../core/threads.dart';
import 'scope.dart';
import 'theme.dart';

/// Makes a sticky note, makes [note] one, or changes what it is. The note when
/// it was saved.
Future<Note?> editSticky(BuildContext context, {Note? note, List<ThreadId> to = const []}) => showSheet<Note>(context, (_) => _StickySheet(note: note, to: to));

class _StickySheet extends StatefulWidget {
  const _StickySheet({this.note, required this.to});
  final Note? note;
  final List<ThreadId> to;
  @override
  State<_StickySheet> createState() => _StickySheetState();
}

class _StickySheetState extends State<_StickySheet> {
  static final _periods = <(String, Repeat?)>[
    for (final (name, rule) in const [('Yearly', 'every year'), ('Monthly', 'every month'), ('3 months', 'every 3 months'), ('6 months', 'every 6 months'), ('2 years', 'every 2 years'), ('3 years', 'every 3 years'), ('5 years', 'every 5 years'), ('10 years', 'every 10 years')])
      (name, Repeat.parse(rule)),
    ('Once', null),
  ];
  late final Sticky? _was = widget.note?.sticky;
  late final _title = TextEditingController(text: widget.note?.title);
  final _body = TextEditingController(), _steps = TextEditingController();
  late bool _renewal = _was?.renewal ?? false;
  late DateTime? _due = _was?.due;
  // "On the 31st" follows from the date, which may change here.
  late Repeat? _every = _was == null || !_was.renewal
      ? _periods.first.$2
      : _was.every?.rule.toLowerCase().startsWith('every month on the') ?? false
          ? _periods[1].$2
          : _was.every;
  late final _remind = {...(_was == null || !_was.renewal ? Sticky.usualReminders : _was.remind)};
  late bool _monthly = _was?.monthly ?? false;
  late String? _colour = _was?.colour; // null: the usual one for its kind
  bool _busy = false, _asked = false;

  @override
  void dispose() {
    for (final c in [_title, _body, _steps]) {
      c.dispose();
    }
    super.dispose();
  }

  String get _shownColour => _colour ?? (_renewal ? 'yellow' : 'green');
  bool get _named => widget.note != null || _title.text.trim().isNotEmpty;

  Future<void> _pick() async {
    final now = DateTime.now();
    final d = await showDatePicker(context: context, initialDate: _due ?? addDays(now, _renewal ? 30 : 90), firstDate: DateTime(2000), lastDate: DateTime(now.year + 30));
    if (d != null && mounted) setState(() => _due = dateOnly(d));
  }

  Future<void> _save() async {
    if (!_named || (_renewal && _due == null)) return setState(() => _asked = true);
    setState(() => _busy = true);
    final store = context.readStore, nav = Navigator.of(context), messenger = ScaffoldMessenger.of(context), was = widget.note;
    final s = Sticky(
        renewal: _renewal,
        due: _due,
        every: _renewal ? _every?.startingAt(_due!) : null,
        remind: _renewal ? (_remind.toList()..sort((a, b) => b.compareTo(a))) : const [],
        monthly: !_renewal && _monthly,
        colour: _shownColour,
        done: _was?.done);
    final n = await attempt(
        context,
        'Saving',
        () => was == null
            ? store.addSticky(s, title: _title.text, text: _body.text, steps: _renewal ? const [] : splitTaskLines(_steps.text), to: widget.to)
            : store.update(was, (n) {
                if (_title.text.trim() != was.title) n.title = _title.text.trim();
                n.sticky = s;
              }));
    if (n != null && (s.monthly || s.remind.isNotEmpty) && !await store.notifier.askPermission()) sayOn(messenger, 'Allow notifications for Chitragupta to be reminded');
    if (!mounted) return;
    n != null ? nav.pop(n) : setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget heading(String s) => Padding(padding: const EdgeInsets.fromLTRB(4, 18, 4, 8), child: Text(s, style: context.text.titleSmall));
    String before(int d) => d == 0 ? 'On the day' : d == 1 ? '1 day' : '$d days';
    final odd = !_periods.any((p) => p.$2 == _every); // written by hand
    return SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: false, icon: Icon(Icons.flag_outlined), label: Text('Goal')),
                    ButtonSegment(value: true, icon: Icon(Icons.autorenew), label: Text('Renewal')),
                  ],
                  selected: {_renewal},
                  onSelectionChanged: (v) => setState(() => _renewal = v.first)),
              const SizedBox(height: 16),
              TextField(
                  controller: _title,
                  onChanged: (_) => setState(() {}),
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                      labelText: 'Title', hintText: _renewal ? 'Car insurance' : 'Finish the book', border: const OutlineInputBorder(), errorText: _asked && !_named ? 'Give it a title' : null)),
              if (widget.note == null) ...[
                const SizedBox(height: 12),
                TextField(
                    controller: _body,
                    minLines: 2,
                    maxLines: 6,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(labelText: 'Details', hintText: _renewal ? 'Company, policy number, amount' : 'Why it matters', alignLabelWithHint: true, border: const OutlineInputBorder())),
                if (!_renewal) ...[
                  const SizedBox(height: 12),
                  TextField(
                      controller: _steps,
                      minLines: 2,
                      maxLines: 8,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(labelText: 'Steps', hintText: 'One on each line', alignLabelWithHint: true, border: OutlineInputBorder())),
                ],
              ],
              heading(_renewal ? 'Renew by' : 'Reach it by'),
              ListTile(
                tileColor: c.surfaceContainerLowest,
                leading: const Icon(Icons.event_outlined),
                title: Text(_due == null ? (_renewal ? 'Choose a date' : 'No date') : '${_due!.day} ${months[_due!.month - 1]} ${_due!.year}'),
                subtitle: _asked && _renewal && _due == null ? Text('A renewal needs a date', style: TextStyle(color: c.error)) : null,
                trailing: _due != null && !_renewal ? IconButton(tooltip: 'Remove date', icon: const Icon(Icons.close), onPressed: () => setState(() => _due = null)) : const Icon(Icons.chevron_right),
                onTap: _pick,
              ),
              if (_renewal) ...[
                heading('Comes back'),
                Wrap(spacing: 8, runSpacing: 4, children: [
                  for (final (name, r) in _periods) ChoiceChip(label: Text(name), selected: r == _every, showCheckmark: false, onSelected: (_) => setState(() => _every = r)),
                  if (odd) ChoiceChip(label: Text(_every!.label), selected: true, showCheckmark: false, onSelected: (_) {}),
                ]),
                heading('Remind me before'),
                Wrap(spacing: 8, runSpacing: 4, children: [
                  for (final d in {90, 60, 30, 15, 7, 1, 0, ..._remind}.toList()..sort((a, b) => b.compareTo(a)))
                    FilterChip(label: Text(before(d)), selected: _remind.contains(d), onSelected: (on) => setState(() => on ? _remind.add(d) : _remind.remove(d))),
                ]),
              ] else
                SwitchListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                    title: const Text('Remind me every month'),
                    subtitle: const Text('On the 1st, to look at how it is going'),
                    value: _monthly,
                    onChanged: (v) => setState(() => _monthly = v)),
              heading('Colour'),
              Wrap(spacing: 4, children: [
                for (final name in stickyColours)
                  if (stickyLook(name, c.brightness) case (final bg, final fg))
                    IconButton(
                        tooltip: name,
                        isSelected: _shownColour == name,
                        style: IconButton.styleFrom(backgroundColor: bg, foregroundColor: fg, side: BorderSide(color: _shownColour == name ? c.primary : c.outlineVariant, width: _shownColour == name ? 2 : 1)),
                        icon: Icon(Icons.check, color: _shownColour == name ? fg : Colors.transparent),
                        onPressed: () => setState(() => _colour = name)),
              ]),
              const SizedBox(height: 16),
            ]),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(0, 50)), onPressed: _busy ? null : _save, child: Text(_was == null ? 'Put on the board' : 'Save')),
          ),
        ),
      ]),
    );
  }
}
