import 'package:yaml/yaml.dart';

final _block = RegExp(r'^---[ \t]*\n([\s\S]*?)\n?---[ \t]*(?:\n|$)');
final _key = RegExp(r'^([^\s#\-][^:]*):');

/// The properties at the top of a Markdown file, held as the lines they were
/// written in. Setting a key rewrites that key alone, so anything another
/// program or a person added keeps its exact text and place.
class Frontmatter {
  Frontmatter._(this._blocks, this.body, this.values);

  factory Frontmatter.parse(String text) {
    final src = text.replaceAll('\r\n', '\n');
    final m = _block.firstMatch(src);
    if (m == null) return Frontmatter._([], src, const {});
    final blocks = <(String?, List<String>)>[];
    for (final line in m[1]!.split('\n')) {
      final key = _key.firstMatch(line)?[1]?.trim();
      if (key != null || blocks.isEmpty) {
        blocks.add((key, [line]));
      } else {
        blocks.last.$2.add(line);
      }
    }
    Map values = const {};
    try {
      final y = loadYaml(m[1]!);
      if (y is Map) values = y;
    } on YamlException {
      // Left as it is on disk; it simply cannot be read.
    }
    return Frontmatter._(blocks, src.substring(m.end), values);
  }

  final List<(String?, List<String>)> _blocks;
  String body;
  final Map values;

  /// [key] as this file writes it: `Place` and `place` are one property.
  String spelt(String key) => _blocks.map((b) => b.$1).nonNulls.firstWhere((k) => k.toLowerCase() == key, orElse: () => key);

  /// Replaces [key] with [lines], or removes it when [lines] is null.
  void set(String key, List<String>? lines) {
    final i = _blocks.indexWhere((b) => b.$1 == key);
    if (lines == null) {
      if (i >= 0) _blocks.removeAt(i);
    } else if (i >= 0) {
      _blocks[i] = (key, lines);
    } else {
      _blocks.add((key, lines));
    }
  }

  String render() {
    final lines = [for (final b in _blocks) ...b.$2].where((l) => l.isNotEmpty);
    return '---\n${lines.map((l) => '$l\n').join()}---\n$body';
  }
}
