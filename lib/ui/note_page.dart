import 'dart:async';

import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/dates.dart';
import '../core/links.dart';
import '../core/note.dart';
import '../core/tasks.dart';
import '../core/threads.dart';
import '../data/store.dart';
import '../data/vault.dart';
import '../services/native.dart';
import 'clip_page.dart';
import 'file_sheet.dart';
import 'media.dart';
import 'mentions.dart';
import 'note_card.dart';
import 'paste.dart';
import 'scope.dart';
import 'stream_page.dart';
import 'template_sheet.dart';
import 'threads_page.dart';
import 'when_sheet.dart';

void openNote(BuildContext context, Note n) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => NotePage(stem: n.stem)));

Future<void> openUrl(BuildContext context, String url) async {
  final u = Uri.tryParse(url);
  // Only web addresses: a clipped page must not be able to start other apps.
  if (u == null || !(u.isScheme('http') || u.isScheme('https'))) return;
  await attempt(context, 'Opening the link', () => launchUrl(u, mode: LaunchMode.externalApplication));
}

/// One note in full. Everything is edited in place and saved as you go.
class NotePage extends StatefulWidget {
  const NotePage({super.key, required this.stem});
  final String stem;
  @override
  State<NotePage> createState() => _NotePageState();
}

class _NotePageState extends State<NotePage> with WidgetsBindingObserver {
  late final Store _store = context.readStore;
  late ScaffoldMessengerState _messenger;
  final _title = TextEditingController(), _body = LinkController(), _transcript = LinkController(), _newTask = TextEditingController();
  final _taskFocus = FocusNode();
  Timer? _soon;
  // As last saved: what differs from these was typed here.
  String _wasTitle = '', _wasBody = '', _wasTranscript = '';
  bool _editClip = false;

  Note? get _note => _store.byStem(widget.stem);

  /// The words of a note whose pictures all follow the text. One with pictures
  /// among the words is edited as written, so they stay in place.
  static bool _plain(Note n) => n.body.trim() == _join(n.bodyParts.text, n);
  static String _join(String text, Note n) =>
      [text.trim(), for (final f in [...n.bodyParts.images, ...n.bodyParts.files]) Vault.embed(f)].where((s) => s.isNotEmpty).join('\n\n');
  static String _shown(Note n) => _plain(n) ? n.bodyParts.text : n.body;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
    _store.addListener(_load);
    for (final c in [_title, _body, _transcript]) {
      c.addListener(_typed);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _messenger = ScaffoldMessenger.of(context); // still needed after the page is gone
  }

  /// Takes in changes made elsewhere (a transcript arriving, a sync) unless
  /// that field is being typed in.
  void _load() {
    final n = _note;
    if (n == null) return;
    void take(TextEditingController c, String was, String now, void Function(String) keep) {
      if (c.text == was && was != now) {
        keep(now);
        c.text = now;
      }
    }

    take(_title, _wasTitle, n.title, (v) => _wasTitle = v);
    take(_body, _wasBody, _shown(n), (v) => _wasBody = v);
    take(_transcript, _wasTranscript, n.transcript, (v) => _wasTranscript = v);
  }

  void _typed() {
    if (_title.text == _wasTitle && _body.text == _wasBody && _transcript.text == _wasTranscript) return;
    _soon?.cancel();
    _soon = Timer(const Duration(milliseconds: 900), _save);
  }

  Future<void> _save() async {
    _soon?.cancel();
    final n = _note, title = _title.text, body = _body.text, transcript = _transcript.text;
    if (n == null) return;
    final t = title != _wasTitle, b = body != _wasBody, s = transcript != _wasTranscript;
    if (!t && !b && !s) return;
    final before = (_wasTitle, _wasBody, _wasTranscript);
    _wasTitle = title;
    _wasBody = body;
    _wasTranscript = transcript;
    try {
      await _store.update(n, (x) {
        if (t) x.title = title.trim();
        if (b) x.body = _plain(x) ? _join(body, x) : body;
        if (s) x.transcript = transcript;
      });
    } catch (e) {
      _wasTitle = before.$1; // still unsaved
      _wasBody = before.$2;
      _wasTranscript = before.$3;
      sayOn(_messenger, 'Your changes are not saved yet: $e');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _save();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _store.removeListener(_load);
    _save();
    for (final c in [_title, _body, _transcript, _newTask]) {
      c.dispose();
    }
    _taskFocus.dispose();
    super.dispose();
  }

  Future<void> _addTasks() async {
    final list = splitTaskLines(_newTask.text);
    if (list.isEmpty) return;
    final ok = await attempt(context, 'Saving', () => _store.update(_note!, (x) => x.tasks = [...x.tasks, for (final t in list) Task(t)]));
    if (ok == null || !mounted) return;
    _newTask.clear();
    _taskFocus.requestFocus();
  }

  Future<void> _attach(List<String> files) async {
    await _save(); // so that the words typed so far stay above the picture
    if (mounted) await attempt(context, 'Attaching', () => _store.attach(_note!, files));
  }

  Future<void> _remind() async {
    final w = await askWhen(context, current: _note?.reminder);
    if (w == null || !mounted) return;
    await attempt(context, 'Saving', () => _store.update(_note!, (n) => n.reminder = w.at));
    if (w.at != null && !await _store.notifier.askPermission()) sayOn(_messenger, 'Allow notifications for Chitragupta to be reminded');
  }

  Future<void> _taskReminder(Note n, Task t) async {
    final w = await askWhen(context, current: t.due);
    if (w == null || !mounted) return;
    await attempt(
        context,
        'Saving',
        () => _store.updateTask(n, t, (x) {
              x.due = w.at;
              x.minutes = null;
            }));
    if (w.at != null) await _store.notifier.askPermission();
  }

  Future<void> _editTask(Note n, Task t) async {
    final c = TextEditingController(text: t.text);
    final text = await showDialog<String>(
        context: context,
        builder: (d) => AlertDialog(
              title: const Text('Edit task'),
              content: TextField(controller: c, autofocus: true, onSubmitted: (v) => Navigator.pop(d, v)),
              actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(d, c.text), child: const Text('Save'))],
            ));
    if (text == null || text.trim().isEmpty || !mounted) return;
    await attempt(context, 'Saving', () => _store.updateTask(n, t, (x) => x.text = text.trim()));
  }

  void _reply(Note n) {
    final to = threadsOf(n).firstOrNull;
    to != null ? openThread(context, to, refs: [n.stem]) : openInbox(context, refs: [n.stem]);
  }

  @override
  Widget build(BuildContext context) {
    final store = context.store, n = store.byStem(widget.stem), c = context.colors;
    if (n == null) {
      return Scaffold(appBar: AppBar(), body: const EmptyState(icon: Icons.find_in_page_outlined, title: 'This note is not here any more', hint: 'It was moved or deleted. Deleted notes are in the vault’s .trash folder.'));
    }
    final body = n.bodyParts, vault = store.vault!, work = store.work[n.stem];
    final images = [for (final i in body.images) ?vault.findFile(n, i)];
    final clip = n.type == NoteType.clip && !_editClip, plain = _plain(n);
    final replies = store.repliesTo(n), mentions = store.mentionsOfNote(n);
    InputDecoration bare(String hint) => InputDecoration(hintText: hint, border: InputBorder.none, isDense: true, contentPadding: const EdgeInsets.symmetric(vertical: 6));
    Widget heading(String s) => Padding(padding: const EdgeInsets.only(top: 22, bottom: 4), child: Text(s, style: context.text.titleSmall?.copyWith(color: c.primary)));
    return Scaffold(
      appBar: AppBar(
        actions: [
          IconButton(tooltip: 'Reply', icon: const Icon(Icons.reply_rounded), onPressed: () => _reply(n)),
          IconButton(
              tooltip: n.starred ? 'Remove star' : 'Star',
              icon: Icon(n.starred ? Icons.star_rounded : Icons.star_outline_rounded, color: n.starred ? c.tertiary : null),
              onPressed: () => attempt(context, 'Saving', () => store.update(n, (x) => x.starred = !n.starred))),
          IconButton(tooltip: 'Reminder', icon: Icon(n.reminder == null ? Icons.notification_add_outlined : Icons.notifications_active_outlined), onPressed: _remind),
          PopupMenuButton<String>(
            itemBuilder: (_) => [
              if (n.type == NoteType.clip) PopupMenuItem(value: 'edit', child: Text(_editClip ? 'Show as article' : 'Edit text')),
              if (n.type == NoteType.clip) const PopupMenuItem(value: 'reload', child: Text('Read the page again')),
              if (n.type == NoteType.clip && isPhone) const PopupMenuItem(value: 'open', child: Text('Open and clip')),
              const PopupMenuItem(value: 'attach', child: Text('Attach files')),
              const PopupMenuItem(value: 'share', child: Text('Share')),
              const PopupMenuItem(value: 'template', child: Text('Save as template')),
              if (n.hasMedia) CheckedPopupMenuItem(value: 'private', checked: n.excludeFromAi, child: const Text('Never transcribe')),
              PopupMenuItem(value: 'archive', child: Text(n.archived ? 'Restore from archive' : 'Archive')),
              const PopupMenuItem(value: 'delete', child: Text('Delete')),
            ],
            onSelected: (v) async {
              await _save();
              if (!context.mounted) return;
              final now = _note ?? n, nav = Navigator.of(context);
              switch (v) {
                case 'edit':
                  setState(() => _editClip = !_editClip);
                case 'reload':
                  store.work.remove(n.stem);
                  final undo = await store.clip(now);
                  if (undo != null) sayOn(_messenger, 'The page was read again', action: 'Undo', onAction: undo);
                case 'open':
                  await openAndClip(context, now);
                case 'attach':
                  final f = await attempt(context, 'Choosing files', pickPaths);
                  if (f != null && f.isNotEmpty && context.mounted) await attempt(context, 'Attaching', () => store.attach(now, f));
                case 'share':
                  await attempt(context, 'Sharing', () => shareNotes(store, [now]));
                case 'template':
                  await saveAsTemplate(context, now);
                case 'private':
                  await attempt(context, 'Saving', () => store.update(now, (x) => x.excludeFromAi = !n.excludeFromAi));
                case 'archive':
                  await archiveNotes(context, [now], on: !now.archived);
                case 'delete':
                  await deleteNotes(context, [now]);
                  nav.pop();
              }
            },
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Column(children: [
            Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 48), children: [
            for (final r in n.refs)
              Quote(stem: r),
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => fileNotes(context, [n]),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  if (n.isInbox) Text('Inbox', style: context.text.labelLarge?.copyWith(color: c.onSurfaceVariant)),
                  for (final t in threadsOf(n)) ThreadBadge(id: t),
                  for (final t in n.tags) Text('#$t', style: context.text.labelLarge?.copyWith(color: c.primary)),
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.drive_file_move_outlined, size: 18, color: c.primary),
                    const SizedBox(width: 4),
                    Text('File', style: context.text.labelLarge?.copyWith(color: c.primary)),
                  ]),
                ]),
              ),
            ),
            if (n.reminder != null)
              Text('Reminder: ${whenLabel(n.reminder!, DateTime.now())}', style: context.text.bodyMedium?.copyWith(color: n.reminder!.isBefore(DateTime.now()) ? c.error : c.tertiary)),
            TextField(controller: _title, maxLines: null, style: context.text.headlineSmall, textCapitalization: TextCapitalization.sentences, decoration: bare('Title')),
            Text(whenLabel(n.created, DateTime.now()), style: context.text.bodySmall?.copyWith(color: c.onSurfaceVariant)),
            if (n.source != null)
              Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                      style: TextButton.styleFrom(padding: EdgeInsets.zero),
                      onPressed: () => openUrl(context, n.source!),
                      icon: const Icon(Icons.open_in_new, size: 18),
                      label: Text([?n.author, n.site ?? n.source!].join(' · '), overflow: TextOverflow.ellipsis))),
            const SizedBox(height: 10),
            if (n.type == NoteType.video) VideoTile(path: n.mediaPath!, length: n.duration),
            if (n.hasMedia) VoiceBar(note: n),
            if (work != null) Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text(work.text, style: context.text.bodySmall?.copyWith(color: work.failed ? c.error : c.onSurfaceVariant))),
            if (clip) ...[
              if (n.body.trim().isNotEmpty && n.body.trim() != n.source) Article(note: n),
            ] else ...[
              if (images.isNotEmpty) PhotoGrid(paths: images),
              if (images.isNotEmpty) const SizedBox(height: 8),
              for (final f in body.files) FileTile(note: n, name: f),
              MediaPaste(
                onPaste: _attach,
                builder: (_, menu, keyboard) => TextField(
                  controller: _body,
                  contextMenuBuilder: menu,
                  contentInsertionConfiguration: keyboard,
                  maxLines: null,
                  minLines: 3,
                  style: context.text.bodyLarge,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: bare(images.isNotEmpty && plain ? 'Caption' : 'Write something')),
              ),
              LinkChips(text: body.text),
            ],
            if (n.tasks.isNotEmpty) heading('Tasks'),
            for (final t in n.tasks)
              TaskRow(
                note: n,
                task: t,
                trailing: PopupMenuButton<String>(
                  tooltip: 'Task options',
                  itemBuilder: (_) => const [PopupMenuItem(value: 'when', child: Text('Remind me')), PopupMenuItem(value: 'edit', child: Text('Edit')), PopupMenuItem(value: 'remove', child: Text('Remove'))],
                  onSelected: (v) => switch (v) {
                    'when' => _taskReminder(n, t),
                    'edit' => _editTask(n, t),
                    _ => attempt(context, 'Saving', () => store.update(n, (x) => x.tasks = [...x.tasks.where((y) => y.id != t.id)])),
                  },
                ),
              ),
            Row(children: [
              Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Icon(Icons.add, color: c.onSurfaceVariant)),
              Expanded(
                  child: TextField(
                      controller: _newTask,
                      focusNode: _taskFocus,
                      textCapitalization: TextCapitalization.sentences,
                      onSubmitted: (_) => _addTasks(),
                      decoration: bare('Add a task').copyWith(suffixIcon: IconButton(tooltip: 'Add task', icon: const Icon(Icons.check), onPressed: _addTasks)))),
            ]),
            if (n.transcript.isNotEmpty) ...[
              heading('Transcript'),
              TextField(controller: _transcript, maxLines: null, style: context.text.bodyLarge, decoration: bare('')),
              LinkChips(text: n.transcript),
            ],
            if (replies.isNotEmpty) ...[
              heading(replies.length == 1 ? '1 reply' : '${replies.length} replies'),
              for (final r in replies)
                Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => openNote(context, r), child: NoteCard(note: r))),
            ],
            if (mentions.isNotEmpty) ...[
              heading('Mentioned in ${mentions.length} ${mentions.length == 1 ? 'note' : 'notes'}'),
              for (final r in mentions)
                Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => openNote(context, r), child: NoteCard(note: r))),
            ],
          ]),
            ),
            for (final field in [_body, _transcript]) Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: MentionHints(controller: field, except: n.stem)),
          ]),
        ),
      ),
    );
  }
}

// Links to notes, passing over code.
final _words = RegExp(r'```[\s\S]*?```|`[^`\n]*`|\[\[[^\[\]\n]+\]\]');

/// A clipped page, laid out for reading, with its pictures from the vault.
class Article extends StatelessWidget {
  const Article({super.key, required this.note});
  final Note note;

  @override
  Widget build(BuildContext context) {
    final vault = context.readStore.vault!, c = context.colors;
    final data = note.body.replaceAllMapped(RegExp(r'!\[\[([^\]\n|]+)(?:\|[^\]\n]*)?\]\]'), (m) => '![](${Uri.encodeComponent(m[1]!)})')
        .replaceAllMapped(_words, (m) => m[0]!.startsWith('[[') ? switch (textLinks(m[0]!).firstOrNull) { final l? => '[${l.label}](wiki:${Uri.encodeComponent(l.target)})', null => m[0]! } : m[0]!);
    return SelectionArea(
      child: MarkdownBody(
        data: data,
        onTapLink: (_, href, _) => switch (href) {
          null => null,
          _ when href.startsWith('wiki:') => followLink(context, Uri.decodeComponent(href.substring(5))),
          _ => openUrl(context, href),
        },
        imageBuilder: (uri, _, alt) {
          // Pictures come from the vault only: reading a clip sends nothing out.
          final path = uri.hasScheme ? null : vault.findFile(note, Uri.decodeComponent('$uri'));
          return path == null
              ? Text(alt ?? '')
              : ClipRRect(borderRadius: BorderRadius.circular(12), child: ConstrainedBox(constraints: const BoxConstraints(maxHeight: 480), child: PhotoGrid.photo(context, path, fit: BoxFit.contain, width: 1200)));
        },
        styleSheet: MarkdownStyleSheet(
          p: context.text.bodyLarge,
          h1: context.text.titleLarge,
          h2: context.text.titleLarge,
          h5: context.text.titleSmall,
          h6: context.text.titleSmall,
          em: const TextStyle(fontStyle: FontStyle.italic),
          strong: const TextStyle(fontWeight: FontWeight.w700),
          del: const TextStyle(decoration: TextDecoration.lineThrough),
          blockquote: context.text.bodyLarge,
          img: context.text.bodyMedium,
          checkbox: context.text.bodyLarge,
          listBullet: context.text.bodyLarge,
          tableHead: context.text.titleSmall,
          tableBody: context.text.bodyMedium,
          tableBorder: TableBorder.all(color: c.outlineVariant),
          tableColumnWidth: const IntrinsicColumnWidth(),
          tableCellsPadding: const EdgeInsets.all(8),
          code: context.text.bodyMedium?.copyWith(fontFamily: 'monospace', backgroundColor: c.surfaceContainer),
          codeblockPadding: const EdgeInsets.all(12),
          horizontalRuleDecoration: BoxDecoration(border: Border(top: BorderSide(color: c.outlineVariant))),
          h3: context.text.titleLarge,
          h4: context.text.titleMedium,
          blockSpacing: 14,
          a: TextStyle(color: c.primary, decoration: TextDecoration.underline),
          blockquotePadding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
          blockquoteDecoration: BoxDecoration(color: c.surfaceContainerLow, border: Border(left: BorderSide(color: c.primary, width: 3))),
          codeblockDecoration: BoxDecoration(color: c.surfaceContainer, borderRadius: BorderRadius.circular(10)),
        ),
      ),
    );
  }
}
