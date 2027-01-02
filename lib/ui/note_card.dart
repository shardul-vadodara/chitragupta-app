import 'package:material_ui/material_ui.dart';

import '../core/sticky.dart';
import '../core/dates.dart';
import '../core/links.dart';
import '../core/note.dart';
import '../core/tasks.dart';
import '../core/threads.dart';
import '../services/audio.dart';
import '../services/native.dart';
import 'clip_page.dart';
import 'media.dart';
import 'mentions.dart';
import 'note_page.dart';
import 'scope.dart';
import 'theme.dart';

/// One note in a stream.
class NoteCard extends StatelessWidget {
  const NoteCard({super.key, required this.note, this.selected = false, this.hideThread, this.onFile});
  final Note note;
  final bool selected;
  final ThreadId? hideThread; // the thread being shown need not be named on every card
  final VoidCallback? onFile; // shows a File button, in the Inbox

  @override
  Widget build(BuildContext context) {
    final c = context.colors, store = context.store, n = note;
    final work = store.work[n.stem];
    final filed = [for (final t in threadsOf(n)) if (t != hideThread) t];
    final replies = store.repliesTo(n);
    final small = context.text.bodySmall!.copyWith(color: c.onSurfaceVariant);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      decoration: BoxDecoration(
        color: selected ? c.primaryContainer : c.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: selected ? c.primary : c.outlineVariant.withValues(alpha: 0.6)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final r in n.refs) Quote(stem: r),
        ..._content(context),
        if (work != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(children: [
              if (work.failed) Icon(Icons.info_outline, size: 16, color: c.error) else const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: 8),
              Expanded(child: Text(work.text, style: small)),
              if (work.failed)
                TextButton(
                    style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                    onPressed: () => n.type == NoteType.clip ? store.clip(n) : store.transcribe(n),
                    child: const Text('Try again')),
              if (work.failed && n.type == NoteType.clip && isPhone) TextButton(style: TextButton.styleFrom(visualDensity: VisualDensity.compact), onPressed: () => openAndClip(context, n), child: const Text('Open and clip')),
            ]),
          )
        else if (isPhone && store.thin.containsKey(n.stem))
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Row(children: [
              Expanded(child: Text('Only a summary could be read', style: small)),
              TextButton(style: TextButton.styleFrom(visualDensity: VisualDensity.compact), onPressed: () => openAndClip(context, n), child: const Text('Open and clip')),
            ]),
          ),
        if (n.tags.isNotEmpty || filed.isNotEmpty || n.reminder != null || n.meeting != null || n.sticky != null || store.suggestionsFor(n).isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Wrap(spacing: 6, runSpacing: 6, children: [
              for (final t in filed) ThreadBadge(id: t),
              if (n.meeting case final m?) _Pill(icon: m.call ? Icons.call_outlined : Icons.groups_outlined, text: whenLabel(m.at, DateTime.now())),
              if (n.sticky case final s?) _Pill(icon: stickyIcon, text: [s.renewal ? 'Renewal' : 'Goal', ?s.left(DateTime.now())].join(' · '), late: s.state(DateTime.now()) == StickyState.late),
              if (store.suggestionsFor(n).length case final k when k > 0) _Pill(icon: Icons.auto_awesome_outlined, text: k == 1 ? '1 suggested task' : '$k suggested tasks'),
              if (n.reminder != null) _Pill(icon: Icons.notifications_none, text: [whenLabel(n.reminder!, DateTime.now()), ?n.repeat?.label].join(' · '), late: n.reminder!.isBefore(DateTime.now())),
              for (final t in n.tags) Text('#$t', style: small.copyWith(color: c.primary)),
            ]),
          ),
        const SizedBox(height: 6),
        Row(children: [
          Expanded(
            child: Row(children: [
            Flexible(child: Text(clock(n.created), style: small, maxLines: 1, overflow: TextOverflow.ellipsis)),
            if (n.starred) Padding(padding: const EdgeInsets.only(left: 6), child: Icon(Icons.star_rounded, size: 16, color: c.tertiary, semanticLabel: 'Starred')),
            if (replies.isNotEmpty) ...[
              const SizedBox(width: 10),
              Icon(Icons.reply_rounded, size: 16, color: c.onSurfaceVariant),
              Text(' ${replies.length}', style: small, semanticsLabel: '${replies.length} replies'),
            ],
            ]),
          ),
          if (onFile != null)
            TextButton.icon(
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
                onPressed: onFile,
                icon: const Icon(Icons.drive_file_move_outlined, size: 18),
                label: const Text('File')),
        ]),
      ]),
    );
  }

  List<Widget> _content(BuildContext context) {
    final n = note, vault = context.readStore.vault!, body = n.bodyParts;
    final images = [for (final i in body.images) ?vault.findFile(n, i)];
    final title = n.title.isEmpty ? null : Text(n.title, style: context.text.titleMedium, maxLines: 3, overflow: TextOverflow.ellipsis);
    Widget text(String s, {int lines = 12}) => Padding(
        padding: const EdgeInsets.only(top: 4), child: LinkedText(s, style: context.text.bodyLarge, maxLines: lines, overflow: TextOverflow.ellipsis));
    return [
      if (n.type == NoteType.clip)
        _ClipView(note: n, images: images)
      else ...[
        if (n.type == NoteType.video) Padding(padding: const EdgeInsets.only(bottom: 6), child: VideoTile(path: n.mediaPath!, length: n.duration)),
        if (images.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 6), child: PhotoGrid(paths: images)),
        ?title,
        if (n.hasMedia && n.type != NoteType.video) VoiceBar(note: n),
        for (final f in body.files) FileTile(note: n, name: f),
        if (body.text.isNotEmpty) text(body.text),
      ],
      if (n.transcript.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: LinkedText(n.transcript, maxLines: 6, overflow: TextOverflow.ellipsis, style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant)),
        ),
      if (n.tasks.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: TaskList(note: n, max: 8)),
    ];
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.text, this.late = false});
  final IconData icon;
  final String text;
  final bool late;
  @override
  Widget build(BuildContext context) {
    final c = context.colors, fg = late ? c.error : c.onTertiaryContainer;
    return DecoratedBox(
      decoration: BoxDecoration(color: late ? c.error.withValues(alpha: 0.12) : c.tertiaryContainer, borderRadius: BorderRadius.circular(8)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 14, color: fg),
          const SizedBox(width: 4),
          Flexible(child: Text(text, style: context.text.labelMedium?.copyWith(color: fg), overflow: TextOverflow.ellipsis)),
        ]),
      ),
    );
  }
}

class ThreadBadge extends StatelessWidget {
  const ThreadBadge({super.key, required this.id});
  final ThreadId id;
  @override
  Widget build(BuildContext context) {
    final (bg, fg) = threadColors(id.kind, context.colors);
    return DecoratedBox(
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(threadIcon(id.kind), size: 14, color: fg, semanticLabel: threadWord(id.kind)),
          const SizedBox(width: 4),
          Flexible(child: Text(id.name, style: context.text.labelMedium?.copyWith(color: fg), overflow: TextOverflow.ellipsis)),
        ]),
      ),
    );
  }
}

/// The note being answered, above the answer. Tap to open it.
class Quote extends StatelessWidget {
  const Quote({super.key, required this.stem, this.onRemove});
  final String stem;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final c = context.colors, n = context.store.byStem(stem);
    final where = n == null ? null : threadsOf(n).firstOrNull?.name ?? (n.isInbox ? inboxName : null);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: c.surfaceContainer,
        borderRadius: BorderRadius.circular(8),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: n == null || onRemove != null ? null : () => openNote(context, n),
          child: IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Container(width: 4, color: c.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                    Text(n == null ? 'Note not found' : [?where, dayLabel(n.created, DateTime.now())].join(' · '),
                        style: context.text.labelMedium?.copyWith(color: c.primary), maxLines: 1, overflow: TextOverflow.ellipsis),
                    Text(n?.label ?? stem, maxLines: 2, overflow: TextOverflow.ellipsis, style: context.text.bodySmall),
                  ]),
                ),
              ),
              if (onRemove != null) IconButton(tooltip: 'Remove reference', icon: const Icon(Icons.close, size: 18), onPressed: onRemove) else const SizedBox(width: 10),
            ]),
          ),
        ),
      ),
    );
  }
}

class _ClipView extends StatelessWidget {
  const _ClipView({required this.note, required this.images});
  final Note note;
  final List<String> images;

  @override
  Widget build(BuildContext context) {
    final n = note, c = context.colors, url = Uri.tryParse(n.source ?? '');
    final youtube = url != null && (url.host.contains('youtube') || url.host == 'youtu.be');
    // Plain words for the preview: the article itself opens on its own page.
    final words = plainLinks(n.bodyParts.text)
        .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]+\)'), (m) => m[1]!)
        .replaceAll(RegExp(r'^[#>\-|* ]+', multiLine: true), '')
        .replaceAll(RegExp(r'[*`]{1,2}'), '')
        .replaceAll(RegExp(r'\s*\n\s*'), ' ')
        .trim();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (images.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: Stack(fit: StackFit.expand, children: [
                PhotoGrid.photo(context, images.first),
                if (youtube)
                  Center(
                    child: IconButton.filled(
                      tooltip: 'Watch on YouTube',
                      iconSize: 32,
                      style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
                      onPressed: () => openUrl(context, n.source!),
                      icon: const Icon(Icons.play_arrow_rounded),
                    ),
                  ),
              ]),
            ),
          ),
        ),
      Text(n.title.isNotEmpty ? n.title : (n.source ?? ''), style: context.text.titleMedium, maxLines: 3, overflow: TextOverflow.ellipsis),
      const SizedBox(height: 2),
      InkWell(
        onTap: n.source == null ? null : () => openUrl(context, n.source!),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.link, size: 16, color: c.primary),
          const SizedBox(width: 4),
          Flexible(child: Text([?n.author, n.site ?? url?.host ?? 'Link'].join(' · '), style: context.text.labelLarge?.copyWith(color: c.primary), maxLines: 1, overflow: TextOverflow.ellipsis)),
        ]),
      ),
      if (words.isNotEmpty && words != n.source)
        Padding(padding: const EdgeInsets.only(top: 4), child: Text(words, maxLines: 4, overflow: TextOverflow.ellipsis, style: context.text.bodyMedium)),
    ]);
  }
}

class FileTile extends StatelessWidget {
  const FileTile({super.key, required this.note, required this.name});
  final Note note;
  final String name;
  @override
  Widget build(BuildContext context) {
    final path = context.readStore.vault!.findFile(note, name);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: context.colors.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
        child: ListTile(
          dense: true,
          leading: const Icon(Icons.description_outlined),
          title: Text(name.split('/').last, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: path == null ? const Text('File not found') : null,
          onTap: path == null
              ? null
              : () async {
                  final ok = await attempt(context, 'Opening the file', () => Native.openFile(path));
                  if (ok == false && context.mounted) context.say('No app on this device opens this file');
                },
        ),
      ),
    );
  }
}

/// Play, scrub and speed, plus a way to transcribe.
class VoiceBar extends StatelessWidget {
  const VoiceBar({super.key, required this.note, this.path});
  final Note? note;
  final String? path; // when it is not a note's own recording

  @override
  Widget build(BuildContext context) {
    final PlayerModel player = context.player;
    final c = context.colors, file = path ?? note!.mediaPath!;
    return ListenableBuilder(
      listenable: player,
      builder: (context, _) {
        final mine = player.path == file;
        final total = mine && player.total > Duration.zero ? player.total : note?.duration ?? Duration.zero;
        final at = mine ? player.position : Duration.zero;
        final ms = total.inMilliseconds;
        return Row(children: [
          IconButton.filled(
            tooltip: mine && player.playing ? 'Pause' : 'Play',
            onPressed: () => attempt(context, 'Playing this', () => player.toggle(file)),
            icon: Icon(mine && player.playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
          ),
          Expanded(
            child: Slider(
              value: ms == 0 ? 0 : (at.inMilliseconds / ms).clamp(0, 1),
              semanticFormatterCallback: (v) => formatDuration(total * v),
              onChanged: !mine || ms == 0 ? null : (v) => player.seek(total * v),
            ),
          ),
          Text(formatDuration(at > Duration.zero ? at : total), style: context.text.labelMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
          if (mine)
            TextButton(
                style: TextButton.styleFrom(minimumSize: const Size(44, 40), padding: EdgeInsets.zero),
                onPressed: player.cycleSpeed,
                child: Text('${player.speed == player.speed.roundToDouble() ? player.speed.toInt() : player.speed}×'))
          else if (note != null && note!.transcript.isEmpty && !note!.excludeFromAi && context.readStore.work[note!.stem] == null)
            IconButton(
                tooltip: 'Transcribe',
                color: c.primary,
                icon: const Icon(Icons.subtitles_outlined),
                onPressed: () => context.readStore.settings.sarvamKey.isEmpty
                    ? context.say('Add your Sarvam API key in Settings to transcribe')
                    : context.readStore.transcribe(note!))
          else
            const SizedBox(width: 8),
        ]);
      },
    );
  }
}

/// Checkboxes that write straight to the note.
class TaskList extends StatelessWidget {
  const TaskList({super.key, required this.note, this.max, this.before});
  final Note note;
  final DateTime? before; // leaves out what falls due then or later
  final int? max;

  @override
  Widget build(BuildContext context) {
    final all = [for (final t in note.tasks) if (before == null || t.done || t.due == null || t.due!.isBefore(before!)) t];
    final shown = max == null ? all : all.take(max!).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final t in shown) TaskRow(note: note, task: t),
      if (shown.length < all.length)
        Padding(padding: const EdgeInsets.only(left: 12, top: 4), child: Text('and ${all.length - shown.length} more', style: context.text.bodySmall)),
    ]);
  }
}

class TaskRow extends StatelessWidget {
  const TaskRow({super.key, required this.note, required this.task, this.trailing});
  final Note note;
  final Task task;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    void toggle() => attempt(context, 'Saving', () => context.readStore.tickTask(note, task, !task.done));
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: toggle,
      child: Row(children: [
        Checkbox(value: task.done, onChanged: (_) => toggle(), semanticLabel: task.text),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            LinkedText(task.text,
                style: context.text.bodyLarge?.copyWith(decoration: task.done ? TextDecoration.lineThrough : null, color: task.done ? c.onSurfaceVariant : null)),
            if (task.due == null && task.repeat != null) Text(task.repeat!.label, style: context.text.bodySmall?.copyWith(color: c.onSurfaceVariant)),
            if (task.due != null)
              Text([whenLabel(task.due!, DateTime.now()), ?task.repeat?.label].join(' · '),
                  style: context.text.bodySmall?.copyWith(color: !task.done && task.due!.isBefore(DateTime.now()) ? c.error : c.onSurfaceVariant)),
          ]),
        ),
        ?trailing,
      ]),
    );
  }
}
