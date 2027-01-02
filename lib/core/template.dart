import 'dart:convert';

import 'dates.dart';
import 'frontmatter.dart';
import 'links.dart';
import 'note.dart';
import 'tasks.dart';
import 'threads.dart';

const _longMonths = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
const _longDays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

/// A note to start others from: any Markdown file in a `Templates` folder.
/// `{{date}}`, `{{time}}` and `{{title}}` are filled in as Obsidian does,
/// a format such as `{{date:D MMM YYYY}}` included.
class Template {
  const Template(this.name, this.path, this.text);
  final String name, path, text;

  /// Puts this into [n], a new note. Tasks go to its checklist.
  void fill(Note n) {
    final fm = Frontmatter.parse(text), v = fm.values;
    final stated = '${v['title'] ?? ''}'.trim();
    n.title = fillIn(stated.isEmpty ? name : stated, n.created, name);
    final tasks = <Task>[], lines = <String>[];
    for (final line in fillIn(fm.body, n.created, n.title).split('\n')) {
      final t = RegExp(r'^\s*[-*+] \[.\] ').hasMatch(line) ? parseTasks('$line\n').firstOrNull : null;
      if (t != null) {
        tasks.add(Task(t.text, due: t.due, minutes: t.minutes, repeat: t.repeat));
      } else {
        // "## " begins the note's own sections.
        lines.add(line.startsWith('## ') ? '#$line' : line);
      }
    }
    n.body = lines.join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
    n.tasks = tasks;
    n.tags = {...tagList(v['tags']), ...inlineTags(n.body)}.toList();
  }

  /// What a person edits: the title its notes get, and the text with its tasks.
  (String, String) get words {
    final fm = Frontmatter.parse(text);
    return ('${fm.values['title'] ?? ''}'.trim(), fm.body.trim());
  }

  /// The file with other [words]; its other properties stay as they are.
  String withWords(String title, String body) {
    final fm = Frontmatter.parse(text), was = words;
    if (title.trim() != was.$1) fm.set('title', title.trim().isEmpty ? null : ['title: ${jsonEncode(title.trim())}']);
    fm.body = '\n${body.trim()}\n';
    return fm.render();
  }

  /// Where its notes belong when they are not begun inside a thread.
  List<ThreadId> get threads {
    final v = Frontmatter.parse(text).values, own = {for (final e in v.entries) '${e.key}'.toLowerCase(): e.value};
    return [
      for (final (k, key) in const [(ThreadKind.project, 'project'), (ThreadKind.event, 'event')])
        if (linkNames(v[key]).firstOrNull case final name? when name.toLowerCase() != inboxName.toLowerCase()) ThreadId(k, name),
      for (final name in linkNames(v['people'])) ThreadId(ThreadKind.person, name),
      for (final c in categories)
        for (final name in linkNames(own[c.key])) ThreadId(c.kind, name),
    ];
  }

  static String fillIn(String s, DateTime at, String title) => s.replaceAllMapped(
      RegExp(r'\{\{\s*(date|time|title)\s*(?::([^{}\n]+))?\}\}', caseSensitive: false),
      (m) => switch (m[1]!.toLowerCase()) {
            'title' => title,
            'date' => _format(m[2]?.trim() ?? 'YYYY-MM-DD', at),
            _ => _format(m[2]?.trim() ?? 'HH:mm', at),
          });

  static String _format(String f, DateTime d) => f.replaceAllMapped(RegExp(r'\[([^\]]*)\]|YYYY|YY|MMMM|MMM|MM|M|DD|D|dddd|ddd|HH|H|hh|h|mm|ss|A|a'), (m) {
        final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
        return switch (m[0]!) {
          'YYYY' => '${d.year}',
          'YY' => two(d.year % 100),
          'MMMM' => _longMonths[d.month - 1],
          'MMM' => months[d.month - 1],
          'MM' => two(d.month),
          'M' => '${d.month}',
          'DD' => two(d.day),
          'D' => '${d.day}',
          'dddd' => _longDays[d.weekday - 1],
          'ddd' => weekdayNames[d.weekday - 1],
          'HH' => two(d.hour),
          'H' => '${d.hour}',
          'hh' => two(h),
          'h' => '$h',
          'mm' => two(d.minute),
          'ss' => two(d.second),
          'A' => d.hour < 12 ? 'AM' : 'PM',
          'a' => d.hour < 12 ? 'am' : 'pm',
          _ => m[1]!,
        };
      });

  /// The file for a template made from [n]. It has no `type`, so that no
  /// version of the app takes it for a note.
  static String of(Note n) => [
        '---',
        if (n.title.isNotEmpty) 'title: ${jsonEncode(n.title)}',
        if (n.tags.isNotEmpty) ...['tags:', for (final t in n.tags) '  - ${jsonEncode(t)}'],
        if (n.project != null && !n.isInbox) 'project: ${jsonEncode(wikilink(n.project!))}',
        if (n.event != null) 'event: ${jsonEncode(wikilink(n.event!))}',
        if (n.people.isNotEmpty) ...['people:', for (final x in n.people) '  - ${jsonEncode(wikilink(x))}'],
        for (final c in categories)
          if (n.others[c.key] case final names?) ...['${c.key}:', for (final x in names) '  - ${jsonEncode(wikilink(x))}'],
        '---',
        if (n.bodyParts.text.isNotEmpty) ...['', n.bodyParts.text],
        if (n.tasks.isNotEmpty) ...['', for (final t in n.tasks) '- [ ] ${t.text}'],
        '',
      ].join('\n');
}
