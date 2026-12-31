import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

/// What could be read from a web address.
class Clip {
  Clip({required this.url, this.title = '', this.site = '', this.author = '', this.excerpt = '', this.markdown = '', this.images = const [], this.thin = false});
  final Uri url;
  final String title;
  final String site;
  final String author;
  final String excerpt;
  final String markdown; // with "⟦img:0⟧" where images[0] belongs
  final List<String> images; // downloaded files
  final bool thin; // only a summary could be read: a menu, or a login wall
}

/// Clips web pages: a video or social link becomes a preview card, an article
/// is kept whole as Markdown with its pictures.
class Clipper {
  Clipper({http.Client? client, required this.tempDir}) : _http = client ?? http.Client();
  final http.Client _http;
  final String tempDir;

  static const _limit = Duration(seconds: 15);
  static const _maxPage = 6 << 20, _maxImage = 8 << 20, _maxImages = 25;
  // Sites answer a bare client with a stub; this asks for the ordinary page.
  static const _agent = 'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Mobile Safari/537.36';

  static String siteName(Uri u) => u.host.replaceFirst(RegExp(r'^(www|m|mobile)\.'), '');

  static bool isYouTube(Uri u) => const ['youtube.com', 'youtu.be', 'music.youtube.com'].contains(siteName(u));

  static String? youTubeId(Uri u) {
    if (!isYouTube(u)) return null;
    final s = u.pathSegments;
    final id = siteName(u) == 'youtu.be'
        ? s.firstOrNull
        : u.queryParameters['v'] ?? (s.length > 1 && const ['shorts', 'live', 'embed'].contains(s.first) ? s[1] : null);
    return id != null && RegExp(r'^[\w-]{11}$').hasMatch(id) ? id : null;
  }

  Future<Clip> clip(Uri url) async {
    final yt = await _youTube(url);
    if (yt != null) return yt;
    final r = await _get(url, _maxPage);
    final type = r.headers['content-type'] ?? 'text/html';
    if (r.statusCode >= 400 || !type.contains('html')) return Clip(url: url, site: siteName(url));
    return _page(_decode(r), url);
  }

  /// A page already open in the app's browser, or just the part of it chosen.
  Future<Clip> read(String source, Uri url, {String? selection}) => _page(source, url, selection: selection);

  Future<http.Response> _get(Uri url, int max) async {
    if (!url.isScheme('http') && !url.isScheme('https')) throw const FormatException('Not a web address');
    final req = http.Request('GET', url)..headers.addAll({'User-Agent': _agent, 'Accept-Language': 'en,hi,gu;q=0.8'});
    final res = await _http.send(req).timeout(_limit);
    final bytes = <int>[];
    await for (final chunk in res.stream.timeout(_limit)) {
      bytes.addAll(chunk);
      if (bytes.length > max) throw const FormatException('Too large');
    }
    return http.Response.bytes(bytes, res.statusCode, headers: res.headers);
  }

  String _decode(http.Response r) {
    final head = latin1.decode(r.bodyBytes.take(2048).toList());
    final set = RegExp(r'charset=["\x27]?([\w-]+)', caseSensitive: false).firstMatch('${r.headers['content-type']} $head')?[1]?.toLowerCase();
    return set == 'iso-8859-1' || set == 'windows-1252' ? latin1.decode(r.bodyBytes) : utf8.decode(r.bodyBytes, allowMalformed: true);
  }

  Future<Clip?> _youTube(Uri url) async {
    final id = youTubeId(url);
    if (id == null) return null;
    var title = '', author = '';
    try {
      final r = await _get(Uri.https('www.youtube.com', '/oembed', {'url': 'https://www.youtube.com/watch?v=$id', 'format': 'json'}), 1 << 20);
      if (r.statusCode == 200) {
        final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map;
        title = '${j['title'] ?? ''}';
        author = '${j['author_name'] ?? ''}';
      }
    } catch (_) {
      // The picture alone is still a useful preview.
    }
    final img = await _image(Uri.https('i.ytimg.com', '/vi/$id/hqdefault.jpg'));
    return Clip(url: url, title: title, site: 'YouTube', author: author, markdown: img == null ? '' : '⟦img:0⟧', images: [?img]);
  }

  Future<Clip> _page(String source, Uri url, {String? selection}) async {
    final doc = html.parse(source);
    String meta(List<String> names) {
      for (final n in names) {
        final v = doc.querySelector('meta[property="$n"], meta[name="$n"]')?.attributes['content']?.trim();
        if (v != null && v.isNotEmpty) return v.replaceAll(RegExp(r'\s+'), ' ');
      }
      return '';
    }

    final title = [meta(['og:title', 'twitter:title']), doc.querySelector('title')?.text.trim() ?? ''].firstWhere((s) => s.isNotEmpty, orElse: () => '');
    final excerpt = meta(['og:description', 'description', 'twitter:description']);
    final cover = meta(['og:image', 'twitter:image']);
    final base = Uri.tryParse(doc.querySelector('base')?.attributes['href'] ?? '') ?? url;
    final article = selection == null ? findArticle(doc) : html.parse(selection).body;
    final md = article == null ? null : HtmlToMarkdown(url.resolveUri(base)).convert(article);

    final wanted = <Uri>[...?md?.images];
    var text = md?.text ?? '';
    // Too little text is a menu or a login wall, not an article.
    final thin = selection == null && text.replaceAll(RegExp(r'⟦img:\d+⟧'), '').trim().length < 280;
    if (thin) {
      wanted.clear();
      text = excerpt;
    }
    final coverUri = cover.isEmpty || selection != null ? null : url.resolve(cover);
    if (coverUri != null && !wanted.contains(coverUri)) {
      text = text.replaceAllMapped(RegExp(r'⟦img:(\d+)⟧'), (m) => '⟦img:${int.parse(m[1]!) + 1}⟧');
      wanted.insert(0, coverUri);
      text = '⟦img:0⟧\n\n$text';
    }

    final files = await Future.wait([for (final u in wanted.take(_maxImages)) _image(u)]);
    final got = <String>[];
    final place = <int, int>{};
    for (var i = 0; i < files.length; i++) {
      if (files[i] case final f?) {
        place[i] = got.length;
        got.add(f);
      }
    }
    text = text
        .replaceAllMapped(RegExp(r'⟦img:(\d+)⟧'), (m) => place[int.parse(m[1]!)] == null ? '' : '⟦img:${place[int.parse(m[1]!)]}⟧')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
    final siteTag = meta(['og:site_name']);
    return Clip(
        url: url, title: title, site: siteTag.isEmpty ? siteName(url) : siteTag, author: meta(['author', 'article:author']).replaceFirst(RegExp(r'^https?://.*'), ''), excerpt: excerpt, markdown: text, images: got, thin: thin);
  }

  static int _n = 0;

  Future<String?> _image(Uri u) async {
    try {
      final r = await _get(u, _maxImage);
      if (r.statusCode != 200 || r.bodyBytes.length < 200) return null;
      final b = r.bodyBytes;
      // By content, since addresses and headers are often wrong.
      final ext = b[0] == 0xFF && b[1] == 0xD8
          ? 'jpg'
          : b[0] == 0x89 && b[1] == 0x50
              ? 'png'
              : b[0] == 0x47 && b[1] == 0x49
                  ? 'gif'
                  : b[0] == 0x52 && b[8] == 0x57
                      ? 'webp'
                      : null;
      if (ext == null) return null;
      final f = File(p.join(tempDir, 'clip_${DateTime.now().microsecondsSinceEpoch}_${_n++}.$ext'));
      await f.parent.create(recursive: true);
      await f.writeAsBytes(b);
      return f.path;
    } catch (_) {
      return null;
    }
  }
}

const _junk = 'script, style, noscript, template, iframe, form, nav, footer, aside, button, input, svg, dialog, '
    '[role=navigation], [role=complementary], [aria-hidden=true], [hidden]';
final _junkName = RegExp(r'\b(comments?|share|sharing|social|related|recommended|newsletter|subscribe|promo|advert|ads?|sidebar|breadcrumbs?|cookie|popup)\b', caseSensitive: false);

/// The element that holds the article: the one whose own paragraphs carry the
/// most text that is not links.
Element? findArticle(Document doc) {
  final body = doc.body;
  if (body == null) return null;
  for (final e in body.querySelectorAll(_junk)) {
    e.remove();
  }
  for (final e in body.querySelectorAll('div, section, ul')) {
    if (_junkName.hasMatch('${e.id} ${e.className}'.replaceAll(RegExp(r'[-_]'), ' ')) && e.text.length < body.text.length * 0.4) e.remove();
  }
  final marked = body.querySelectorAll('article, [itemprop=articleBody], main');
  final score = <Element, double>{};
  for (final para in body.querySelectorAll('p, pre, blockquote, li')) {
    final text = para.text.trim();
    if (text.length < 25) continue;
    final linked = para.querySelectorAll('a').fold<int>(0, (n, a) => n + a.text.length);
    final worth = (text.length - 2 * linked).toDouble();
    if (worth <= 0) continue;
    var up = para.parent;
    for (var share = 1.0; up != null && up != body.parent && share > 0.1; up = up.parent, share /= 2) {
      score[up] = (score[up] ?? 0) + worth * share;
    }
  }
  if (score.isEmpty) return marked.firstOrNull;
  final best = score.entries.reduce((a, b) => b.value > a.value ? b : a);
  for (final m in marked) {
    // A page that marks its article is believed, if the text is really there.
    if ((score[m] ?? 0) > best.value * 0.4) return m;
  }
  return best.key;
}

class HtmlToMarkdown {
  HtmlToMarkdown(this.base);
  final Uri base;
  final images = <Uri>[];

  ({String text, List<Uri> images}) convert(Element root) => (text: _tidy(_blocks(root)), images: images);

  String _tidy(String s) => s.replaceAll(RegExp(r'[ \t]+\n'), '\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();

  static const _blockTags = {
    'p', 'div', 'section', 'article', 'main', 'header', 'figure', 'figcaption', 'ul', 'ol', 'li', 'blockquote', 'pre', 'table', 'hr', //
    'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'dl', 'dt', 'dd', 'details', 'summary', 'address', 'center', 'body',
  };

  String _blocks(Node parent) {
    final out = StringBuffer(), run = StringBuffer();
    void flush() {
      final t = run.toString().replaceAll(RegExp(r'[ \t\r\f]*\n[ \t]*'), '\n').trim();
      if (t.isNotEmpty) out.write('$t\n\n');
      run.clear();
    }

    for (final n in parent.nodes) {
      if (n is Element && (_blockTags.contains(n.localName) || n.children.any((c) => _blockTags.contains(c.localName) || c.localName == 'picture'))) {
        flush();
        out.write(_block(n));
      } else {
        run.write(_inline(n));
      }
    }
    flush();
    return out.toString();
  }

  String _block(Element e) {
    switch (e.localName) {
      // Deep enough that they cannot be taken for one of the note's sections.
      case 'h1' || 'h2' || 'h3':
        final t = _line(e);
        return t.isEmpty ? '' : '### $t\n\n';
      case 'h4' || 'h5' || 'h6':
        final t = _line(e);
        return t.isEmpty ? '' : '#### $t\n\n';
      case 'hr':
        return '---\n\n';
      case 'pre':
        return '```\n${e.text.trimRight()}\n```\n\n';
      case 'blockquote':
        final t = _tidy(_blocks(e));
        return t.isEmpty ? '' : '${t.split('\n').map((l) => '> $l'.trimRight()).join('\n')}\n\n';
      case 'ul' || 'ol':
        return _list(e);
      case 'table':
        return _table(e);
      default:
        return _blocks(e);
    }
  }

  String _list(Element e) {
    var i = 0;
    final out = StringBuffer();
    for (final li in e.children.where((c) => c.localName == 'li')) {
      final t = _tidy(_blocks(li)).replaceAll('\n\n', '\n');
      if (t.isEmpty) continue;
      i++;
      final mark = e.localName == 'ol' ? '$i. ' : '- ';
      out.writeln('$mark${t.split('\n').join('\n${' ' * mark.length}')}');
    }
    return out.isEmpty ? '' : '$out\n';
  }

  String _table(Element e) {
    final rows = [
      for (final tr in e.querySelectorAll('tr'))
        [for (final c in tr.children) _line(c).replaceAll('|', r'\|')],
    ].where((r) => r.any((c) => c.isNotEmpty)).toList();
    if (rows.isEmpty) return '';
    final width = rows.map((r) => r.length).reduce((a, b) => a > b ? a : b);
    if (width == 1) return '${rows.map((r) => r.first).join('\n\n')}\n\n';
    String line(List<String> r) => '| ${[...r, for (var i = r.length; i < width; i++) ''].join(' | ')} |';
    return '${[line(rows.first), '|${' --- |' * width}', ...rows.skip(1).map(line)].join('\n')}\n\n';
  }

  String _line(Element e) => _inlineAll(e).replaceAll(RegExp(r'\s+'), ' ').trim();

  String _inlineAll(Node e) => e.nodes.map(_inline).join();

  String _wrap(Element e, String mark) {
    final t = _inlineAll(e);
    final core = t.trim();
    if (core.isEmpty || core.contains('⟦img:')) return t;
    return '${t.startsWith(RegExp(r'\s')) ? ' ' : ''}$mark$core$mark${t.endsWith(' ') || t.endsWith('\n') ? ' ' : ''}';
  }

  String _inline(Node n) {
    if (n is Text) return n.text.replaceAll(RegExp(r'[ \t\r\n\f]+'), ' ');
    if (n is! Element) return '';
    switch (n.localName) {
      case 'br':
        return '\n';
      case 'strong' || 'b':
        return _wrap(n, '**');
      case 'em' || 'i':
        return _wrap(n, '*');
      case 'code':
        return n.text.trim().isEmpty ? '' : '`${n.text.trim()}`';
      case 'img':
        return _img(n);
      case 'a':
        final t = _inlineAll(n);
        final href = n.attributes['href'] ?? '';
        final to = href.isEmpty || href.startsWith('#') ? null : _resolve(href);
        if (to == null || t.trim().isEmpty || t.contains('⟦img:') || !to.scheme.startsWith('http')) return t;
        return '[${t.replaceAll(RegExp(r'\s+'), ' ').trim()}](${'$to'.replaceAll('(', '%28').replaceAll(')', '%29')})';
      default:
        return _inlineAll(n);
    }
  }

  Uri? _resolve(String href) {
    try {
      return base.resolve(href.trim());
    } on FormatException {
      return null;
    }
  }

  String _img(Element e) {
    final a = e.attributes;
    final set = a['srcset'] ?? a['data-srcset'];
    // Pages that load pictures late keep the address in a data- attribute.
    final src = a['data-src'] ?? a['data-original'] ?? a['data-lazy-src'] ?? a['src'] ?? set?.split(RegExp(r'[\s,]+')).first;
    final w = int.tryParse(a['width'] ?? ''), h = int.tryParse(a['height'] ?? '');
    if (src == null || src.startsWith('data:') || (w != null && w < 48) || (h != null && h < 48)) return '';
    final u = _resolve(src);
    if (u == null || !u.scheme.startsWith('http')) return '';
    var i = images.indexOf(u);
    if (i < 0) {
      images.add(u);
      i = images.length - 1;
    }
    return '\n\n⟦img:$i⟧\n\n';
  }
}
