// People, projects, events and the user's own categories are written as `[[links]]`, so backlinks and
// the graph in Obsidian work without any setup.

String cleanName(String input) =>
    input.replaceAll(RegExp(r'[\[\]|#^\\/:*?"<>]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

String wikilink(String name) => '[[$name]]';

/// Names in a property value: a link, a list of links, or plain "A, B".
/// An unquoted `[[A]]` is read by YAML as a nested list, which works too.
List<String> linkNames(Object? value) {
  final out = <String>[];
  void add(String s) {
    final name =
        s.split('|').first.split('#').first.replaceAll(RegExp(r'[\[\]]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (name.isNotEmpty && !out.any((o) => o.toLowerCase() == name.toLowerCase())) out.add(name);
  }

  void walk(Object? v) {
    if (v is List) {
      v.forEach(walk);
    } else if (v != null) {
      final links = RegExp(r'\[\[(.*?)\]\]').allMatches('$v').toList();
      for (final s in links.isEmpty ? '$v'.split(',') : links.map((m) => m[1]!)) {
        add(s);
      }
    }
  }

  walk(value);
  return out;
}

// \p{M} keeps Gujarati and Devanagari vowel signs inside a tag.
final _notTag = RegExp(r'[^\p{L}\p{M}\p{N}_\-/\u200c\u200d]', unicode: true);
final _inlineTag = RegExp(r'(?<=^|\s)#([\p{L}\p{M}\p{N}_\-/]+)', unicode: true, multiLine: true);
final _code = RegExp(r'```[\s\S]*?```|`[^`\n]*`');

String cleanTag(String s) => s.trim().replaceFirst(RegExp(r'^#+'), '').replaceAll(RegExp(r'\s+'), '-').replaceAll(_notTag, '');

List<String> tagList(Object? value) {
  final items = value is List ? value : (value is String ? value.split(RegExp(r'[,\s]+')) : const []);
  return {for (final t in items) cleanTag('$t')}.where((t) => t.isNotEmpty).toList();
}

/// `#tags` written in running text.
Set<String> inlineTags(String text) => {
      for (final m in _inlineTag.allMatches(text.replaceAll(_code, ' ')))
        if (!RegExp(r'^\d+$').hasMatch(m[1]!)) m[1]!,
    };

final _url = RegExp(r'https?://[^\s<>"]+', caseSensitive: false);

/// The first web address in [text], without punctuation that follows it.
Uri? firstUrl(String text) {
  final m = _url.firstMatch(text);
  if (m == null) return null;
  final uri = Uri.tryParse(m[0]!.replaceFirst(RegExp(r'[.,;:!?\)\]]+$'), ''));
  return uri == null || uri.host.isEmpty ? null : uri;
}

// --- Links in running text ---

/// `[[name]]` or `[[name|words]]`, but not a picture or a file.
final _textLink = RegExp(r'(?<!!)\[\[([^\[\]\n|#]+)(?:#[^\[\]\n|]*)?(?:\|([^\[\]\n]*))?\]\]');
final _hasExtension = RegExp(r'\.(?:pdf|docx?|xlsx?|pptx?|odt|ods|odp|rtf|txt|csv|epub|zip)$', caseSensitive: false);

/// A link as written at [start] to [end]: where it leads, and what it reads as.
class TextLink {
  const TextLink(this.start, this.end, this.target, this.label, this.labelStart);
  final int start, end, labelStart;
  final String target, label;
}

List<TextLink> textLinks(String text) => [
      if (text.contains('[['))
        for (final m in _textLink.allMatches(text))
          if (!_hasExtension.hasMatch(m[1]!.trim()))
            // Obsidian may write the folder too; the name is what counts.
            if (m[1]!.split('/').last.trim() case final target when target.isNotEmpty)
              if ((m[2]?.trim().isNotEmpty ?? false) ? m[2]! : null case final alias)
                TextLink(m.start, m.end, target, alias ?? m[1]!, alias == null ? m.start + 2 : m.end - 2 - alias.length),
    ];

/// The text as it reads, without brackets.
String plainLinks(String text) {
  final links = textLinks(text);
  if (links.isEmpty) return text;
  final out = StringBuffer();
  var at = 0;
  for (final l in links) {
    out
      ..write(text.substring(at, l.start))
      ..write(l.label);
    at = l.end;
  }
  return '$out${text.substring(at)}';
}

/// A link that reads as [words] and leads to the note [stem].
String noteLink(String stem, String words) {
  var w = cleanName(words);
  if (w.length > 60) w = '${w.substring(0, 57).trimRight()}…';
  return w.isEmpty || w == stem ? wikilink(stem) : '[[$stem|$w]]';
}
