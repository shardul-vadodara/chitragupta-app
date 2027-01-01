import 'dates.dart';
import 'links.dart';
import 'note.dart';
import 'threads.dart';

/// What to look for. Every condition narrows the result.
class NoteFilter {
  const NoteFilter({this.words = '', this.types = const {}, this.threads = const {}, this.tags = const {}, this.days, this.from, this.to, this.starred = false});

  final String words;
  final Set<NoteType> types; // any of these
  final Set<ThreadId> threads;
  final Set<String> tags;
  final int? days; // the last so many, today included
  final DateTime? from, to; // or between two days, both included
  final bool starred;

  bool get isEmpty => words.trim().isEmpty && types.isEmpty && threads.isEmpty && tags.isEmpty && days == null && from == null && to == null && !starred;

  NoteFilter copy({String? words, Set<NoteType>? types, Set<ThreadId>? threads, Set<String>? tags, bool? starred}) => NoteFilter(
      words: words ?? this.words, types: types ?? this.types, threads: threads ?? this.threads, tags: tags ?? this.tags, days: days, from: from, to: to, starred: starred ?? this.starred);

  NoteFilter dated({int? days, DateTime? from, DateTime? to}) =>
      NoteFilter(words: words, types: types, threads: threads, tags: tags, days: days, from: from, to: to, starred: starred);

  bool matches(Note n, DateTime now) {
    if (starred && !n.starred) return false;
    if (types.isNotEmpty && !types.contains(n.type)) return false;
    final day = dateOnly(n.created);
    if (days != null && day.isBefore(addDays(dateOnly(now), 1 - days!))) return false;
    if (from != null && day.isBefore(from!)) return false;
    if (to != null && day.isAfter(to!)) return false;
    if (threads.isNotEmpty && !threadsOf(n).toSet().containsAll(threads)) return false;
    if (tags.isNotEmpty) {
      final has = {for (final t in [...n.tags, ...inlineTags(n.body)]) t.toLowerCase()};
      if (!tags.every((t) => has.contains(t.toLowerCase()))) return false;
    }
    return n.matches(words);
  }

  /// In words, for the list of views.
  String describe() => [
        for (final t in threads) t.name,
        for (final t in tags) '#$t',
        if (types.isNotEmpty) typeWords(types),
        if (starred) 'Starred',
        ?dateWords,
        if (words.trim().isNotEmpty) '“${words.trim()}”',
      ].join(' · ');

  String? get dateWords {
    if (days != null) return days == 1 ? 'Today' : 'Last $days days';
    if (from == null && to == null) return null;
    String d(DateTime t) => '${t.day} ${months[t.month - 1]} ${t.year}';
    if (from == to) return d(from!);
    return from == null ? 'Until ${d(to!)}' : to == null ? 'Since ${d(from!)}' : '${d(from!)} – ${d(to!)}';
  }

  static NoteFilter parse(Map m) {
    Iterable<String> list(String k) => m[k] is List ? (m[k] as List).whereType<String>() : const [];
    DateTime? date(String k) => DateTime.tryParse('${m[k]}');
    return NoteFilter(
      words: m['words'] is String ? m['words'] as String : '',
      types: {for (final t in list('types')) ?NoteType.values.where((x) => x.name == t).firstOrNull},
      threads: {
        if (m['threads'] case final List l)
          for (final t in l)
            if (t is Map)
              if (t['kind'] case final String kind) ThreadId(ThreadKind(kind), '${t['name'] ?? ''}'), // one of a deleted category finds nothing
      },
      tags: list('tags').toSet(),
      days: m['days'] is int ? m['days'] as int : null,
      from: date('from'),
      to: date('to'),
      starred: m['starred'] == true,
    );
  }

  /// Every key, null where there is no condition, so that saving over an
  /// older version clears what was taken off.
  Map<String, Object?> toJson() => {
        'words': words.trim().isEmpty ? null : words.trim(),
        'types': types.isEmpty ? null : [for (final t in types) t.name],
        'threads': threads.isEmpty ? null : [for (final t in threads) {'kind': t.kind.name, 'name': t.name}],
        'tags': tags.isEmpty ? null : tags.toList(),
        'days': days,
        'from': from == null ? null : isoDate(from!),
        'to': to == null ? null : isoDate(to!),
        'starred': starred ? true : null,
      };
}

/// The kinds of note a person tells apart.
enum NoteKind {
  voice('Voice', {NoteType.voice}),
  photo('Photos and videos', {NoteType.photo, NoteType.video}),
  clip('Links', {NoteType.clip}),
  todo('Checklists', {NoteType.todo}),
  file('Files', {NoteType.document});

  const NoteKind(this.label, this.types);
  final String label;
  final Set<NoteType> types;
}

String typeWords(Set<NoteType> types) {
  final kinds = NoteKind.values.where((k) => types.containsAll(k.types)).map((k) => k.label);
  return kinds.isEmpty ? types.map((t) => t.name).join(', ') : kinds.join(', ');
}

/// A filter kept under a name.
class SavedView {
  const SavedView(this.name, this.filter);
  final String name;
  final NoteFilter filter;
}
