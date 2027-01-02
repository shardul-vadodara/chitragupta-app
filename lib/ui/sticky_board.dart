import 'package:material_ui/material_ui.dart';

import '../core/dates.dart';
import '../core/note.dart';
import '../core/sticky.dart';
import 'note_page.dart';
import 'scope.dart';
import 'sticky_sheet.dart';
import 'theme.dart';

void openBoard(BuildContext context) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const StickyBoard()));

/// Renewed or reached, with a way back.
Future<void> finishSticky(BuildContext context, Note n) async {
  final store = context.readStore, m = ScaffoldMessenger.of(context), was = n.sticky!, ticked = [for (final t in n.tasks) if (t.done) t.text];
  final now = await attempt(context, 'Saving', () => store.finishSticky(n));
  if (now == null) return;
  final s = now.sticky!;
  sayOn(m, s.done == null ? 'Renewed. Next on ${dayLabel(s.due!, DateTime.now())}' : s.renewal ? 'Done. It is off the board' : 'Well done. It is off the board',
      action: 'Undo',
      onAction: () => store.update(now, (x) {
            x.sticky = was;
            for (final t in x.tasks) {
              if (ticked.contains(t.text)) t.done = true;
            }
          }));
}

/// How long is left, in a colour and with a mark that says how urgent it is.
class StickyLeft extends StatelessWidget {
  const StickyLeft({super.key, required this.sticky});
  final Sticky sticky;
  @override
  Widget build(BuildContext context) {
    final now = DateTime.now(), c = context.colors, text = sticky.left(now), state = sticky.state(now);
    if (text == null) return const SizedBox.shrink();
    final (bg, fg, icon) = switch (state) {
      StickyState.late => (c.error, c.onError, Icons.error_outline),
      StickyState.near => (c.tertiary, c.onTertiary, Icons.schedule),
      StickyState.calm => (Colors.transparent, DefaultTextStyle.of(context).style.color ?? c.onSurface, sticky.done == null ? Icons.event_outlined : Icons.check),
    };
    return Container(
      padding: EdgeInsets.symmetric(horizontal: state == StickyState.calm ? 0 : 8, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(8)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 14, color: fg),
        const SizedBox(width: 4),
        Flexible(child: Text(text, style: context.text.labelMedium?.copyWith(color: fg), overflow: TextOverflow.ellipsis)),
      ]),
    );
  }
}

class StickyCard extends StatelessWidget {
  const StickyCard({super.key, required this.note, this.lines = 6});
  final Note note;
  final int lines;

  @override
  Widget build(BuildContext context) {
    final n = note, s = n.sticky!, now = DateTime.now();
    final (bg, fg) = stickyLook(s.colour, context.colors.brightness);
    final text = plainText(n), done = n.tasks.where((t) => t.done).length, steps = n.tasks.length;
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => openNote(context, n),
        child: DefaultTextStyle(
          style: context.text.bodyMedium!.copyWith(color: fg),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(n.label, maxLines: 3, overflow: TextOverflow.ellipsis, style: context.text.titleSmall?.copyWith(color: fg, fontWeight: FontWeight.w700, decoration: s.done == null ? null : TextDecoration.lineThrough)),
              if (text.isNotEmpty && text != n.label) Padding(padding: const EdgeInsets.only(top: 4), child: Text(text, maxLines: lines, overflow: TextOverflow.ellipsis)),
              if (steps > 0) ...[
                const SizedBox(height: 8),
                LinearProgressIndicator(value: done / steps, minHeight: 5, borderRadius: BorderRadius.circular(3), color: fg, backgroundColor: fg.withValues(alpha: 0.2), semanticsLabel: 'Steps done'),
                Padding(padding: const EdgeInsets.only(top: 4), child: Text('$done of $steps steps', style: context.text.labelMedium?.copyWith(color: fg))),
              ],
              if (s.due != null || s.done != null) ...[
                const SizedBox(height: 8),
                StickyLeft(sticky: s),
                if (s.done == null) Padding(padding: const EdgeInsets.only(top: 3), child: Text(stickyDay(s), style: context.text.labelSmall?.copyWith(color: fg))),
              ],
              if (s.renewal && s.done == null && s.state(now) != StickyState.calm)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                      style: TextButton.styleFrom(foregroundColor: fg, visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)), onPressed: () => finishSticky(context, n), child: const Text('Mark renewed', maxLines: 1)),
                ),
            ]),
          ),
        ),
      ),
    );
  }

  static String plainText(Note n) => n.bodyParts.text.replaceAllMapped(RegExp(r'\[\[(?:[^\]\n|]*\|)?([^\]\n]*)\]\]'), (m) => m[1]!).trim();
}

/// "4 Mar 2027 · Every year"
String stickyDay(Sticky s) => ['${s.due!.day} ${months[s.due!.month - 1]} ${s.due!.year}', if (s.renewal) ?s.every?.label].join(' · ');

/// Cards side by side, each as tall as it needs to be.
class StickyGrid extends StatelessWidget {
  const StickyGrid({super.key, required this.notes, this.lines = 6});
  final List<Note> notes;
  final int lines;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final columns = (box.maxWidth / 210).round().clamp(1, 5);
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (var col = 0; col < columns; col++) ...[
            if (col > 0) const SizedBox(width: 8),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (var i = col; i < notes.length; i += columns) Padding(padding: const EdgeInsets.only(bottom: 8), child: StickyCard(key: ValueKey(notes[i].stem), note: notes[i], lines: lines)),
              ]),
            ),
          ],
        ]);
      });
}

/// Every goal and renewal, and below them those that are finished.
class StickyBoard extends StatelessWidget {
  const StickyBoard({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.store, all = store.stickies, over = store.stickiesDone;
    Widget part(String title, List<Note> list) => list.isEmpty
        ? const SizedBox.shrink()
        : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(padding: const EdgeInsets.fromLTRB(4, 14, 4, 8), child: Text(title, style: context.text.titleSmall?.copyWith(color: context.colors.primary))),
            StickyGrid(notes: list),
          ]);
    return Scaffold(
      appBar: AppBar(title: const Text('Sticky notes')),
      floatingActionButton: FloatingActionButton.extended(onPressed: () => editSticky(context), icon: const Icon(Icons.add), label: const Text('Sticky note')),
      body: all.isEmpty && over.isEmpty
          ? const EmptyState(icon: stickyIcon, title: 'Nothing on the board', hint: 'Keep long-term goals here, and what must be renewed: insurance, passports, subscriptions.')
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1100),
                child: ListView(padding: const EdgeInsets.fromLTRB(12, 0, 12, 96), children: [
                  part('Renewals', [for (final n in all) if (n.sticky!.renewal) n]),
                  part('Goals', [for (final n in all) if (!n.sticky!.renewal) n]),
                  if (over.isNotEmpty)
                    ExpansionTile(
                        key: const PageStorageKey('done'),
                        tilePadding: const EdgeInsets.symmetric(horizontal: 4),
                        shape: const Border(),
                        title: Text('${over.length} finished', style: context.text.titleSmall),
                        children: [StickyGrid(notes: over)]),
                ]),
              ),
            ),
    );
  }
}
