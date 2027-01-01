import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../core/links.dart';
import '../core/note.dart';
import '../core/threads.dart';
import 'note_page.dart';
import 'scope.dart';
import 'theme.dart';
import 'threads_page.dart';

/// Opens what a link in running text leads to.
void followLink(BuildContext context, String target) {
  final to = context.readStore.follow(target);
  if (to.note case final n?) return openNote(context, n);
  if (to.thread case final t?) return openThread(context, t);
  context.say('“$target” is not a note or thread here');
}

/// Text with `[[links]]` shown as the names they stand for. Tap one to open it.
class LinkedText extends StatefulWidget {
  const LinkedText(this.text, {super.key, this.style, this.maxLines, this.overflow});
  final String text;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;
  @override
  State<LinkedText> createState() => _LinkedTextState();
}

class _LinkedTextState extends State<LinkedText> {
  final _taps = <TapGestureRecognizer>[];

  void _clear() {
    for (final t in _taps) {
      t.dispose();
    }
    _taps.clear();
  }

  @override
  void dispose() {
    _clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _clear();
    final links = textLinks(widget.text);
    if (links.isEmpty) return Text(widget.text, style: widget.style, maxLines: widget.maxLines, overflow: widget.overflow);
    final look = TextStyle(color: context.colors.primary, fontWeight: FontWeight.w600), parts = <InlineSpan>[];
    var at = 0;
    for (final l in links) {
      final tap = TapGestureRecognizer()..onTap = () => followLink(context, l.target);
      _taps.add(tap);
      parts
        ..add(TextSpan(text: widget.text.substring(at, l.start)))
        ..add(TextSpan(text: l.label, style: look, recognizer: tap));
      at = l.end;
    }
    parts.add(TextSpan(text: widget.text.substring(at)));
    return Text.rich(TextSpan(children: parts), style: widget.style, maxLines: widget.maxLines, overflow: widget.overflow);
  }
}

/// Text in which a finished `[[link]]` shows as its name and behaves as one
/// letter: the cursor steps over it, and deleting any of it deletes it all.
class LinkController extends TextEditingController {
  LinkController({super.text});

  @override
  set value(TextEditingValue v) => super.value = whole(value, v);

  static TextEditingValue whole(TextEditingValue old, TextEditingValue v) {
    // Text set by the app itself comes without a cursor, and is taken as it is.
    if (!v.selection.isValid || (!old.text.contains('[[') && !v.text.contains('[['))) return v;
    if (v.text != old.text && old.selection.isValid) {
      final a = old.text, b = v.text;
      var p = 0;
      while (p < min(a.length, b.length) && a[p] == b[p]) {
        p++;
      }
      var s = 0;
      while (s < min(a.length, b.length) - p && a[a.length - 1 - s] == b[b.length - 1 - s]) {
        s++;
      }
      var from = p, to = a.length - s;
      final put = b.substring(p, b.length - s);
      if (to > from) {
        for (final l in textLinks(a)) {
          if (l.start < to && l.end > from) {
            from = min(from, l.start);
            to = max(to, l.end);
          }
        }
        if (from != p || to != a.length - s) {
          return TextEditingValue(text: a.replaceRange(from, to, put), selection: TextSelection.collapsed(offset: from + put.length));
        }
      }
    }
    var sel = v.selection, composing = v.composing;
    for (final l in textLinks(v.text)) {
      if (sel.isCollapsed && sel.baseOffset > l.start && sel.baseOffset < l.end) {
        final was = old.text == v.text && old.selection.isCollapsed ? old.selection.baseOffset : -1;
        final before = was == l.end || (was != l.start && sel.baseOffset - l.start < l.end - sel.baseOffset);
        sel = TextSelection.collapsed(offset: before ? l.start : l.end);
      }
      if (composing.isValid && composing.start < l.end && composing.end > l.start) composing = TextRange.empty;
    }
    return v.copyWith(selection: sel, composing: composing);
  }

  /// Puts [link] in place of the text from [start] to the cursor.
  void insertLink(int start, String link) {
    final after = text.substring(selection.baseOffset), space = after.startsWith(RegExp(r'\s')) ? '' : ' ';
    value = TextEditingValue(text: '${text.substring(0, start)}$link$space$after', selection: TextSelection.collapsed(offset: start + link.length + 1));
  }

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final links = textLinks(text);
    if (links.isEmpty) return super.buildTextSpan(context: context, style: style, withComposing: withComposing);
    const hidden = TextStyle(fontSize: 0.01, color: Colors.transparent, letterSpacing: 0);
    final name = TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w600);
    final parts = <TextSpan>[];
    void plain(int from, int to) {
      final c = value.composing;
      if (withComposing && value.isComposingRangeValid && !c.isCollapsed && c.start >= from && c.end <= to) {
        parts
          ..add(TextSpan(text: text.substring(from, c.start)))
          ..add(TextSpan(text: c.textInside(text), style: const TextStyle(decoration: TextDecoration.underline)))
          ..add(TextSpan(text: text.substring(c.end, to)));
      } else {
        parts.add(TextSpan(text: text.substring(from, to)));
      }
    }

    var at = 0;
    for (final l in links) {
      plain(at, l.start);
      parts
        ..add(TextSpan(text: text.substring(l.start, l.labelStart), style: hidden))
        ..add(TextSpan(text: l.label, style: name))
        ..add(TextSpan(text: text.substring(l.labelStart + l.label.length, l.end), style: hidden));
      at = l.end;
    }
    plain(at, text.length);
    return TextSpan(style: style, children: parts);
  }
}

/// The `@name` being typed: where it starts, and the name so far.
(int, String)? mentionAt(TextEditingValue v) {
  if (!v.selection.isValid || !v.selection.isCollapsed) return null;
  final m = RegExp(r'(?:^|[\s(])@((?:[^\s@\[\]][^@\[\]\n]{0,40})?)$').firstMatch(v.text.substring(0, v.selection.baseOffset));
  return m == null ? null : (v.selection.baseOffset - m[1]!.length - 1, m[1]!);
}

/// People, projects, events and notes for the `@name` being typed.
class MentionHints extends StatelessWidget {
  const MentionHints({super.key, required this.controller, this.except});
  final LinkController controller;
  final String? except; // a note need not mention itself

  static List<(String, IconData, String, String?)> _found(BuildContext context, String q, String? except) {
    final store = context.readStore, low = q.trimRight().toLowerCase();
    final threads = [for (final t in store.threads) if (!t.closed || low.isNotEmpty) if (t.id.name.toLowerCase().contains(low)) t.id];
    final first = [for (final t in threads) if (t.name.toLowerCase().startsWith(low)) t];
    return [
      for (final t in {...first, ...threads}.take(5)) (t.name, threadIcon(t.kind), wikilink(t.name), threadWord(t.kind)),
      if (low.length > 1)
        for (final n in store.notes.where((n) => n.stem != except && n.type != NoteType.journal && n.label.toLowerCase().contains(low)).take(4)) (n.label, Icons.notes, noteLink(n.stem, n.label), null),
    ];
  }

  /// Takes the first suggestion, for Enter at a keyboard.
  static bool takeFirst(BuildContext context, LinkController c) {
    final at = mentionAt(c.value);
    if (at == null || at.$2.isEmpty) return false;
    final first = _found(context, at.$2, null).firstOrNull;
    if (first == null) return false;
    c.insertLink(at.$1, first.$3);
    return true;
  }

  Future<void> _create(BuildContext context, int start, ThreadId id) async {
    final ok = await attempt(context, 'Creating this', () async {
      await context.readStore.startThread(id);
      return true;
    });
    if (ok == true) controller.insertLink(start, wikilink(id.name));
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: controller,
        builder: (context, v, _) {
          final at = mentionAt(v);
          if (at == null) return const SizedBox.shrink();
          final (start, q) = at;
          final c = context.colors, name = cleanName(q);
          final found = _found(context, q, except);
          // Until the name is clear, those that exist are likelier than a new one.
          final fresh = (name.length > 2 || (name.isNotEmpty && !found.any((f) => f.$4 != null))) && name.split(' ').length <= 2 && !found.any((f) => f.$4 != null && f.$1.toLowerCase() == name.toLowerCase());
          if (found.isEmpty && !fresh) return const SizedBox.shrink();
          // Part of the field, so that choosing with a mouse keeps the cursor there.
          return TextFieldTapRegion(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Material(
              color: c.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(16),
              clipBehavior: Clip.antiAlias,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 232),
                child: ListView(shrinkWrap: true, padding: const EdgeInsets.symmetric(vertical: 4), children: [
                  for (final (label, icon, link, kind) in found)
                    ListTile(
                        dense: true,
                        visualDensity: VisualDensity.compact,
                        leading: Icon(icon, size: 20),
                        title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
                        trailing: kind == null ? null : Text(kind),
                        onTap: () => controller.insertLink(start, link)),
                  if (fresh)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                      child: Wrap(spacing: 8, runSpacing: 4, children: [
                        for (final k in [ThreadKind.person, ThreadKind.project, ThreadKind.event, for (final c in categories) c.kind])
                          ActionChip(avatar: Icon(Icons.add, size: 18, color: c.primary), label: Text('${threadWord(k)} “$name”'), onPressed: () => _create(context, start, ThreadId(k, name))),
                      ]),
                    ),
                ]),
              ),
            ),
            ),
          );
        },
      );
}

/// What a note links to, as buttons: links inside an editable field cannot be tapped.
class LinkChips extends StatelessWidget {
  const LinkChips({super.key, required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    final seen = <String>{};
    final links = [for (final l in textLinks(text)) if (seen.add(l.target.toLowerCase())) l];
    if (links.isEmpty) return const SizedBox.shrink();
    return Wrap(spacing: 8, runSpacing: 4, children: [
      for (final l in links)
        ActionChip(
            avatar: Icon(switch (context.store.follow(l.target).thread) { final t? => threadIcon(t.kind), null => Icons.notes }, size: 18),
            label: Text(l.label, overflow: TextOverflow.ellipsis),
            onPressed: () => followLink(context, l.target)),
    ]);
  }
}
