import 'dart:convert';

import 'dates.dart';
import 'frontmatter.dart';
import 'links.dart';
import 'meeting.dart';
import 'repeat.dart';
import 'sticky.dart';
import 'tasks.dart';
import 'threads.dart';

/// Files that make the Markdown of the same name beside them a voice or video note.
const mediaExtensions = [
  'm4a', 'opus', 'ogg', 'oga', 'mp3', 'aac', 'wav', 'amr', 'flac', 'webm', '3gp', 'mp4', 'mov', 'mkv', 'm4v', //
];
const videoExtensions = ['mp4', 'mov', 'mkv', 'm4v', 'webm', '3gp'];
const _alwaysVideo = ['mov', 'mkv', 'm4v'];
const imageExtensions = ['jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'heic', 'heif'];

/// The `type:` property.
enum NoteType { voice, video, text, todo, structured, clip, photo, document, journal }

/// Shared and unsorted notes sit in a project of this name until filed.
const inboxName = 'Inbox';

/// Properties with a meaning of their own, here or in Obsidian.
const noteKeys = {
  'title', 'created', 'type', 'tags', 'people', 'project', 'event', 'followup', 'followup_repeat', //
  'meeting', 'meeting_minutes', 'meeting_kind', 'meeting_reminder', 'meeting_link', 'reply_to', 'references',
  'starred', 'duration', 'source', 'site', 'author', 'archived_from', 'clip_note', 'exclude_ai',
  'sticky', 'sticky_due', 'sticky_repeat', 'sticky_remind', 'sticky_monthly', 'sticky_color', 'sticky_done',
  'category', 'reaction', 'heard', // an earlier app's
  'tag', 'aliases', 'alias', 'cssclasses', 'cssclass',
};

class Note {
  Note({
    required this.stem,
    required this.dir,
    required this.created,
    required this.type,
    this.mediaExt,
    this.title = '',
    this.body = '',
    this.transcript = '',
    this.tags = const [],
    this.people = const [],
    this.project,
    this.event,
    this.others = const {},
    this.reminder,
    this.repeat,
    this.meeting,
    this.sticky,
    this.refs = const [],
    this.starred = false,
    this.duration,
    this.source,
    this.site,
    this.author,
    this.archivedFrom,
    this.clipNote,
    this.excludeFromAi = false,
    this.tasks = const [],
    this.raw,
  });

  final String stem; // file name without extension
  final String dir;
  final DateTime created;
  final NoteType type;
  final String? mediaExt; // the recording or video beside it
  String title;
  String body; // "## Context" for voice and video, "## Note" for the rest
  String transcript;
  List<String> tags;
  List<String> people;
  String? project;
  String? event;
  Map<String, List<String>> others; // names in every other property, some of them categories
  DateTime? reminder; // `followup:`
  Repeat? repeat; // of the reminder: `followup_repeat:`
  Meeting? meeting;
  Sticky? sticky; // a goal or a renewal, kept on the board
  List<String> refs; // stems of the notes this one refers to
  bool starred;
  Duration? duration;
  String? source;
  String? site;
  String? author;
  String? archivedFrom;
  String? clipNote; // what was written with a link, once the page is read in below it
  bool excludeFromAi; // never sent for transcription
  List<Task> tasks;
  final String? raw; // the file as last read

  String get path => '$dir/$stem.md';
  String? get mediaPath => mediaExt == null ? null : '$dir/$stem.$mediaExt';
  bool get hasMedia => mediaExt != null;
  bool get isInbox => project?.toLowerCase() == inboxName.toLowerCase() && people.isEmpty && event == null;
  bool get archived => archivedFrom != null;

  /// The first thing worth reading, for lists, quotes and notifications.
  String get label {
    if (title.isNotEmpty) return title;
    for (final t in [bodyParts.text, transcript]) {
      final line = plainLinks(t).split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).firstOrNull;
      if (line != null) return line;
    }
    if (tasks.isNotEmpty) return plainLinks(tasks.first.text);
    return switch (type) {
      NoteType.voice => 'Voice note${duration == null ? '' : ' · ${formatDuration(duration!)}'}',
      NoteType.video => 'Video',
      NoteType.photo => bodyParts.images.length > 1 ? '${bodyParts.images.length} photos' : 'Photo',
      NoteType.document => bodyParts.files.firstOrNull ?? 'Document',
      _ => source ?? 'Note',
    };
  }

  Set<String>? _mentions;
  String? _mentionsOf;

  /// What the words of this note link to, in lower case: the names of people,
  /// projects and events, or the stems of notes.
  Set<String> get mentions {
    final text = [body, transcript, for (final t in tasks) t.text].join('\n');
    if (_mentions == null || _mentionsOf != text) {
      _mentionsOf = text;
      _mentions = {for (final l in textLinks(text)) l.target.toLowerCase()};
    }
    return _mentions!;
  }

  BodyParts? _parts;
  String? _partsOf;

  /// [body] with its embedded pictures and files taken out.
  BodyParts get bodyParts {
    if (_parts == null || _partsOf != body) {
      _partsOf = body;
      _parts = BodyParts.of(body);
    }
    return _parts!;
  }

  bool matches(String query) {
    final words = query.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return true;
    final hay = [
      title, body, transcript, source ?? '', author ?? '', project ?? '', for (final t in threadsOf(this)) t.name, //
      for (final t in tags) '#$t',
      for (final t in tasks) t.text,
    ].join('\n').toLowerCase();
    return words.every(hay.contains);
  }
}

final _embed = RegExp(r'!\[\[([^\]\n|#]+)(?:[|#][^\]\n]*)?\]\]');
final _fileLink = RegExp(r'(?<!!)\[\[([^\]\n|#]+\.(?:pdf|docx?|xlsx?|pptx?|odt|ods|odp|rtf|txt|csv|epub|zip))(?:\|[^\]\n]*)?\]\]', caseSensitive: false);

class BodyParts {
  const BodyParts(this.text, this.images, this.files);
  factory BodyParts.of(String body) {
    final images = <String>[], files = <String>[];
    final text = body.replaceAllMapped(_embed, (m) {
      final name = m[1]!.trim(), ext = name.split('.').last.toLowerCase();
      if (!name.contains('.')) return m[0]!; // an embedded note
      (imageExtensions.contains(ext) ? images : files).add(name);
      return '';
    }).replaceAllMapped(_fileLink, (m) {
      files.add(m[1]!.trim());
      return '';
    });
    return BodyParts(text.replaceAll(RegExp(r'\n{3,}'), '\n\n').trim(), images, files);
  }
  final String text;
  final List<String> images;
  final List<String> files;
}

// --- Reading and writing ---

/// Finds the text of a `## name` section: (start of heading, start of text, end).
(int, int, int)? _section(String body, String name, {bool stopAtEmbed = false}) {
  final h = RegExp('^## $name[ \\t]*(?:\\n|\$)', multiLine: true).firstMatch(body);
  if (h == null) return null;
  final end = RegExp(stopAtEmbed ? r'^(?:## |!\[\[)' : r'^## ', multiLine: true).allMatches(body, h.end).firstOrNull?.start;
  return (h.start, h.end, end ?? body.length);
}

String _read(String body, String name, {bool stopAtEmbed = false}) {
  final s = _section(body, name, stopAtEmbed: stopAtEmbed);
  return s == null ? '' : body.substring(s.$2, s.$3);
}

String _write(String body, String name, String text, {bool stopAtEmbed = false, bool atStart = false}) {
  final s = _section(body, name, stopAtEmbed: stopAtEmbed);
  final block = text.trim().isEmpty ? '' : '## $name\n${text.trimRight()}\n\n';
  if (s != null) return body.replaceRange(s.$1, s.$3, block);
  if (block.isEmpty) return body;
  final rest = body.trim();
  return atStart ? '\n$block${rest.isEmpty ? '' : '$rest\n'}' : '${rest.isEmpty ? '' : '\n$rest'}\n\n$block';
}

// A line starting with "## " would end the section when read back.
String _escape(String s) => s.trim().replaceAllMapped(RegExp(r'^## ', multiLine: true), (_) => r'\## ');
String _unescape(String s) => s.replaceAllMapped(RegExp(r'^\\(#+ )', multiLine: true), (m) => m[1]!).trim();

NoteType? _typeOf(Object? v) => NoteType.values.where((t) => t.name == '${v ?? ''}'.trim().toLowerCase()).firstOrNull;

Meeting? _meeting(Map v) {
  final at = DateTime.tryParse(_str(v['meeting']));
  if (at == null) return null;
  final minutes = int.tryParse(_str(v['meeting_minutes'])) ?? 0;
  return Meeting(at,
      minutes: minutes > 0 ? minutes : 30, call: _str(v['meeting_kind']).toLowerCase() == 'call', remind: int.tryParse(_str(v['meeting_reminder'])), join: _opt(v['meeting_link']));
}

String _str(Object? v) => v == null ? '' : '$v'.trim();
String? _opt(Object? v) => _str(v).isEmpty ? null : _str(v);

/// The note in [text], or null when the file is not one of ours: a Markdown
/// file counts if it has a recording of the same name beside it
/// ([mediaExt]), or states a type this app knows.
Note? parseNote(String text, {required String dir, required String stem, required DateTime fallback, String? mediaExt}) {
  final fm = Frontmatter.parse(text);
  final v = fm.values, body = fm.body;
  final stated = _typeOf(v['type']);
  if (mediaExt == null && (stated == null || stated == NoteType.voice || stated == NoteType.video)) return null;
  final type = stated ?? (_alwaysVideo.contains(mediaExt) ? NoteType.video : NoteType.voice);
  return Note(
    stem: stem,
    dir: dir,
    created: DateTime.tryParse(_str(v['created'])) ?? fallback,
    type: type,
    mediaExt: mediaExt,
    title: _str(v['title']),
    body: _unescape(mediaExt == null ? _read(body, 'Note') : _read(body, 'Context', stopAtEmbed: true)),
    transcript: _unescape(_read(body, 'Transcript')),
    tags: tagList(v['tags']),
    people: linkNames(v['people']),
    project: linkNames(v['project']).firstOrNull,
    event: linkNames(v['event']).firstOrNull,
    others: {
      for (final MapEntry(:key, :value) in v.entries)
        if (value is String || value is List)
          if ('$key'.toLowerCase() case final k when !noteKeys.contains(k))
            if (linkNames(value) case final names when names.isNotEmpty) k: names,
    },
    reminder: DateTime.tryParse(_str(v['followup'])),
    repeat: Repeat.parse(_opt(v['followup_repeat'])),
    meeting: _meeting(v),
    sticky: Sticky.parse(v),
    refs: {...linkNames(v['reply_to']), ...linkNames(v['references'])}.toList(),
    starred: v['starred'] == true,
    duration: parseDuration(v['duration']),
    source: _opt(v['source']),
    site: _opt(v['site']),
    author: _opt(v['author']),
    archivedFrom: v['archived_from']?.toString(),
    clipNote: v['clip_note']?.toString(),
    excludeFromAi: v['exclude_ai'] == true,
    tasks: parseTasks(_read(body, 'Tasks')),
    raw: text,
  );
}

/// The Markdown for [n]. Only what differs from [Note.raw] is rewritten;
/// every other property, section and line stays as it was.
String renderNote(Note n) {
  final fm = Frontmatter.parse(n.raw ?? '');
  final was = n.raw == null
      ? Note(stem: n.stem, dir: n.dir, created: n.created, type: n.type, mediaExt: n.mediaExt)
      : parseNote(n.raw!, dir: n.dir, stem: n.stem, fallback: n.created, mediaExt: n.mediaExt) ??
          Note(stem: n.stem, dir: n.dir, created: n.created, type: n.type, mediaExt: n.mediaExt);

  void put(String key, Object? before, Object? after, List<String>? Function() lines) {
    if (jsonEncode(before) != jsonEncode(after)) fm.set(key, lines());
  }

  List<String>? one(String key, String? v) => v == null || v.isEmpty ? null : ['$key: ${jsonEncode(v)}'];
  List<String>? link(String key, String? v) => one(key, v == null ? null : wikilink(v));
  List<String>? many(String key, Iterable<String> v) =>
      v.isEmpty ? null : ['$key:', for (final x in v) '  - ${jsonEncode(x)}'];

  if (n.raw == null) {
    fm.set('title', ['title: ${jsonEncode(n.title)}']);
    fm.set('created', ['created: ${isoSecond(n.created)}']);
    fm.set('type', ['type: ${n.type.name}']);
    if (n.mediaExt != null) fm.body = '\n![[${n.stem}.${n.mediaExt}]]\n';
  }
  put('title', was.title, n.title, () => ['title: ${jsonEncode(n.title)}']);
  put('tags', was.tags, n.tags, () => many('tags', n.tags));
  put('project', was.project, n.project, () => link('project', n.project));
  put('event', was.event, n.event, () => link('event', n.event));
  put('people', was.people, n.people, () => many('people', n.people.map(wikilink)));
  for (final k in {...was.others.keys, ...n.others.keys}) {
    final key = fm.spelt(k);
    put(key, was.others[k], n.others[k], () => many(key, (n.others[k] ?? const []).map(wikilink)));
  }
  put('followup', was.reminder?.toString(), n.reminder?.toString(),
      () => n.reminder == null ? null : ['followup: ${isoSecond(n.reminder!)}']);
  put('followup_repeat', was.repeat?.rule, n.repeat?.rule, () => one('followup_repeat', n.repeat?.rule));
  final m = n.meeting, wm = was.meeting;
  put('meeting', wm?.at.toString(), m?.at.toString(), () => m == null ? null : ['meeting: ${isoSecond(m.at)}']);
  put('meeting_minutes', wm?.minutes, m?.minutes, () => m == null ? null : ['meeting_minutes: ${m.minutes}']);
  put('meeting_kind', wm?.call, m?.call, () => m == null ? null : ['meeting_kind: ${m.call ? 'call' : 'meeting'}']);
  put('meeting_reminder', wm?.remind, m?.remind, () => m?.remind == null ? null : ['meeting_reminder: ${m!.remind}']);
  put('meeting_link', wm?.join, m?.join, () => one('meeting_link', m?.join));
  final before = Sticky.write(was.sticky), sticky = Sticky.write(n.sticky);
  for (final k in sticky.keys) {
    put(k, before[k], sticky[k], () => sticky[k] == null ? null : ['$k: ${sticky[k]}']);
  }
  if (jsonEncode(was.refs) != jsonEncode(n.refs)) {
    // The first goes in reply_to, which holds one link; the rest beside it.
    fm.set('reply_to', link('reply_to', n.refs.firstOrNull));
    fm.set('references', many('references', n.refs.skip(1).map(wikilink)));
  }
  put('starred', was.starred, n.starred, () => n.starred ? ['starred: true'] : null);
  put('duration', was.duration?.inSeconds, n.duration?.inSeconds, () => one('duration', formatDuration(n.duration!)));
  put('source', was.source, n.source, () => one('source', n.source));
  put('site', was.site, n.site, () => one('site', n.site));
  put('author', was.author, n.author, () => one('author', n.author));
  put('archived_from', was.archivedFrom, n.archivedFrom,
      () => n.archivedFrom == null ? null : ['archived_from: ${jsonEncode(n.archivedFrom)}']);
  put('clip_note', was.clipNote, n.clipNote, () => n.clipNote == null ? null : ['clip_note: ${jsonEncode(n.clipNote)}']);
  put('exclude_ai', was.excludeFromAi, n.excludeFromAi, () => n.excludeFromAi ? ['exclude_ai: true'] : null);

  if (was.body != n.body.trim()) {
    fm.body = _write(fm.body, n.hasMedia ? 'Context' : 'Note', _escape(n.body), stopAtEmbed: n.hasMedia, atStart: true);
  }
  final section = _read(fm.body, 'Tasks'), merged = mergeTasks(section, n.tasks);
  if (merged != section.trimRight()) fm.body = _write(fm.body, 'Tasks', merged);
  if (was.transcript != n.transcript.trim()) fm.body = _write(fm.body, 'Transcript', _escape(n.transcript));
  return fm.render();
}
