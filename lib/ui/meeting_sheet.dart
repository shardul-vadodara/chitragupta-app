import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/dates.dart';
import '../core/meeting.dart';
import '../core/note.dart';
import '../core/threads.dart';
import '../data/store.dart';
import 'note_page.dart';
import 'scope.dart';
import 'when_sheet.dart';

/// Opens the meeting's link, or the dialler with its number.
Future<void> joinMeeting(BuildContext context, Note n) async {
  final u = n.meeting?.uri;
  if (u == null) return;
  final ok = await attempt(context, 'Opening this', () => launchUrl(u, mode: LaunchMode.externalApplication));
  if (ok == false && context.mounted) context.say('No app on this device opens this');
}

String meetingTime(Meeting m) => '${clock(m.at)} to ${clock(m.end)}';

/// A meeting in a list, with its Join or Call button.
class MeetingTile extends StatelessWidget {
  const MeetingTile({super.key, required this.note});
  final Note note;

  @override
  Widget build(BuildContext context) {
    final m = note.meeting!, c = context.colors, over = m.over(DateTime.now());
    return ListTile(
      contentPadding: const EdgeInsets.only(left: 12, right: 4),
      leading: Icon(m.call ? Icons.call_outlined : Icons.groups_outlined, color: over ? c.onSurfaceVariant : c.primary, semanticLabel: m.word),
      title: Text(note.label, maxLines: 2, overflow: TextOverflow.ellipsis, style: over ? TextStyle(color: c.onSurfaceVariant) : null),
      subtitle: Text(meetingTime(m)),
      trailing: m.button == null || over
          ? const Icon(Icons.chevron_right)
          : FilledButton.tonal(onPressed: () => joinMeeting(context, note), child: Text(m.button!)),
      onTap: () => openNote(context, note),
    );
  }
}

/// Plans a meeting or call, or changes [note]'s. The note when it was saved.
Future<Note?> planMeeting(BuildContext context, {Note? note, List<ThreadId> to = const [], DateTime? day}) => showSheet<Note>(context, (_) => _MeetingSheet(note: note, to: to, day: day));

class _MeetingSheet extends StatefulWidget {
  const _MeetingSheet({this.note, required this.to, this.day});
  final Note? note;
  final List<ThreadId> to;
  final DateTime? day;
  @override
  State<_MeetingSheet> createState() => _MeetingSheetState();
}

class _MeetingSheetState extends State<_MeetingSheet> {
  late final Meeting? _was = widget.note?.meeting;
  late final _people = [...?widget.note?.people, if (widget.note == null) for (final t in widget.to) if (t.kind == ThreadKind.person) t.name];
  late final _title = TextEditingController(text: widget.note == null || widget.note!.title == (_was == null ? '' : Store.meetingTitle(_was, _people)) ? '' : widget.note!.title);
  late final _join = TextEditingController(text: _was?.join);
  final _who = TextEditingController();
  late bool _call = _was?.call ?? false;
  late int _minutes = _was?.minutes ?? 30;
  late int? _remind = _was == null ? 10 : _was.remind;
  late DateTime _at = _was?.at ?? _soon();
  bool _busy = false;

  /// The next whole hour, today or on the day chosen.
  DateTime _soon() {
    final now = DateTime.now(), d = widget.day;
    return d != null && dateOnly(d).isAfter(now) ? DateTime(d.year, d.month, d.day, 10) : DateTime(now.year, now.month, now.day, now.hour + 1);
  }

  @override
  void dispose() {
    for (final c in [_title, _join, _who]) {
      c.dispose();
    }
    super.dispose();
  }

  void _addWho([String? name]) {
    for (final part in (name ?? _who.text).split(',')) {
      final n = ThreadId(ThreadKind.person, part).name;
      if (n.isNotEmpty && !_people.any((p) => p.toLowerCase() == n.toLowerCase())) _people.add(n);
    }
    setState(_who.clear);
  }

  Future<void> _save() async {
    _addWho(); // a name typed but not confirmed is meant too
    setState(() => _busy = true);
    final store = context.readStore, nav = Navigator.of(context), messenger = ScaffoldMessenger.of(context), was = widget.note;
    final m = Meeting(_at, minutes: _minutes, call: _call, remind: _remind, join: Meeting.joinFrom(_join.text));
    final title = _title.text.trim();
    final n = await attempt(
        context,
        'Saving',
        () => was == null
            ? store.addMeeting(m, title: title, people: _people, to: widget.to)
            : store.update(was, (n) {
                fileNote(n, [...threadsOf(n).where((t) => t.kind != ThreadKind.person), for (final p in _people) ThreadId(ThreadKind.person, p)]);
                n.title = title.isEmpty ? Store.meetingTitle(m, _people) : title;
                n.meeting = m;
              }));
    if (n != null && _remind != null && !await store.notifier.askPermission()) sayOn(messenger, 'Allow notifications for Chitragupta to be reminded');
    if (!mounted) return;
    n != null ? nav.pop(n) : setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors, q = _who.text.trim().toLowerCase();
    final known = [
      for (final t in context.store.threads)
        if (t.id.kind == ThreadKind.person && !_people.contains(t.id.name) && (q.isEmpty || t.id.name.toLowerCase().contains(q))) t.id.name,
    ].take(6);
    Widget heading(String s) => Padding(padding: const EdgeInsets.fromLTRB(4, 18, 4, 8), child: Text(s, style: context.text.titleSmall));
    Widget chips<T>(List<(String, T)> of, T now, void Function(T) pick) => Wrap(spacing: 8, runSpacing: 4, children: [
          for (final (name, v) in of) ChoiceChip(label: Text(name), selected: now == v, showCheckmark: false, onSelected: (_) => setState(() => pick(v))),
        ]);
    String length(int m) => m < 60 ? '$m min' : m % 60 == 0 ? '${m ~/ 60} h' : '${m ~/ 60} h ${m % 60} min';
    String before(int m) => m == 0 ? 'At the start' : m == 1440 ? '1 day' : length(m);
    final lengths = {15, 30, 45, 60, 90, 120, _minutes}.toList()..sort(), reminders = {0, 5, 10, 30, 60, 1440, ?_remind}.toList()..sort();
    return SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: false, icon: Icon(Icons.groups_outlined), label: Text('Meeting')),
                    ButtonSegment(value: true, icon: Icon(Icons.call_outlined), label: Text('Call')),
                  ],
                  selected: {_call},
                  onSelectionChanged: (v) => setState(() => _call = v.first)),
              heading('Who'),
              TextField(
                controller: _who,
                onChanged: (v) => v.endsWith(',') ? _addWho() : setState(() {}),
                onSubmitted: (_) => _addWho(),
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(
                    hintText: 'Name', prefixIcon: const Icon(Icons.person_outline), border: const OutlineInputBorder(), suffixIcon: IconButton(tooltip: 'Add person', icon: const Icon(Icons.add), onPressed: _addWho)),
              ),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 4, children: [
                for (final p in _people) InputChip(label: Text(p), selected: true, showCheckmark: false, onDeleted: () => setState(() => _people.remove(p))),
                for (final p in known) ActionChip(label: Text(p), onPressed: () => _addWho(p)),
              ]),
              heading('When'),
              ListTile(
                tileColor: c.surfaceContainerLowest,
                leading: const Icon(Icons.event_outlined),
                title: Text(whenLabel(_at, DateTime.now())),
                trailing: const Icon(Icons.chevron_right),
                onTap: () async {
                  final at = await pickDateTime(context, _at);
                  if (at != null && mounted) setState(() => _at = at);
                },
              ),
              heading('How long'),
              chips([for (final m in lengths) (length(m), m)], _minutes, (v) => _minutes = v),
              heading('Remind me before'),
              chips<int?>([('No reminder', null), for (final m in reminders) (before(m), m)], _remind, (v) => _remind = v),
              heading('Link or phone number'),
              TextField(
                  controller: _join,
                  autocorrect: false,
                  keyboardType: TextInputType.url,
                  decoration: const InputDecoration(hintText: 'Paste an invitation, or type a number', prefixIcon: Icon(Icons.link), border: OutlineInputBorder())),
              heading('Title'),
              TextField(
                  controller: _title,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(hintText: Store.meetingTitle(Meeting(_at, call: _call), _people), border: const OutlineInputBorder())),
              const SizedBox(height: 16),
            ]),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(0, 50)), onPressed: _busy ? null : _save, child: Text(_was == null ? 'Plan ${_call ? 'call' : 'meeting'}' : 'Save')),
          ),
        ),
      ]),
    );
  }
}
