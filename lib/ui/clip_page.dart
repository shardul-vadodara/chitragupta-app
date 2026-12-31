import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../core/note.dart';
import '../services/clipper.dart';
import '../services/native.dart';
import 'note_page.dart';
import 'scope.dart';

/// Opens [n]'s page inside the app, to be saved as it then shows: signed in,
/// scrolled, or only the words chosen. Android only.
Future<void> openAndClip(BuildContext context, Note n) async {
  final url = Uri.tryParse(n.source ?? '');
  if (url == null || !(url.isScheme('http') || url.isScheme('https'))) return;
  await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ClipPage(note: n, url: url)));
}

class ClipPage extends StatefulWidget {
  const ClipPage({super.key, required this.note, required this.url});
  final Note note;
  final Uri url;
  @override
  State<ClipPage> createState() => _ClipPageState();
}

/// Sends what is chosen on the page, once it stops changing.
const _watch = '''
(() => {
  if (window.__clipWatch) return;
  window.__clipWatch = true;
  let soon;
  document.addEventListener('selectionchange', () => {
    clearTimeout(soon);
    soon = setTimeout(() => {
      const s = getSelection();
      if (!s.rangeCount || s.isCollapsed) return ClipChosen.postMessage('');
      const box = document.createElement('div');
      for (let i = 0; i < s.rangeCount; i++) box.append(s.getRangeAt(i).cloneContents());
      ClipChosen.postMessage(box.innerHTML.slice(0, 4000000));
    }, 250);
  });
})();
''';

/// The page as it stands. Pictures get the address they were really loaded
/// from, since pages often fill it in late.
const _page = '''
(() => {
  const root = document.documentElement.cloneNode(true);
  const now = document.images, copy = root.querySelectorAll('img');
  if (now.length === copy.length) for (let i = 0; i < now.length; i++) {
    const src = now[i].currentSrc;
    if (/^https?:/.test(src)) copy[i].setAttribute('data-src', src);
  }
  root.querySelectorAll('script, style, svg, iframe').forEach((e) => e.remove());
  return root.outerHTML;
})()
''';

class _ClipPageState extends State<ClipPage> {
  final _web = WebViewController();
  int _progress = 0;
  String? _host, _error;
  String _chosen = '';
  Timer? _forget;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _host = Clipper.siteName(widget.url);
    _open();
  }

  Future<void> _open() async {
    await _web.setJavaScriptMode(JavaScriptMode.unrestricted);
    await _web.addJavaScriptChannel('ClipChosen', onMessageReceived: (m) => _choose(m.message));
    await _web.setNavigationDelegate(NavigationDelegate(
        // Web pages only: a page must not start other apps from here.
        onNavigationRequest: (r) => (Uri.tryParse(r.url)?.scheme ?? '').startsWith('http') || r.url == 'about:blank' ? NavigationDecision.navigate : NavigationDecision.prevent,
        onProgress: (p) => mounted ? setState(() => _progress = p) : null,
        onPageStarted: (u) {
          if (!mounted) return;
          _forget?.cancel();
          setState(() {
            _host = Clipper.siteName(Uri.tryParse(u) ?? widget.url);
            _chosen = '';
            _error = null;
          });
        },
        onPageFinished: (_) => _web.runJavaScript(_watch),
        onWebResourceError: (e) => (e.isForMainFrame ?? false) && mounted ? setState(() => _error = e.description) : null,
      ));
    if (_web.platform case final AndroidWebViewController a) unawaited(Native.pageDied(a.webViewIdentifier).then((_) => _died()));
    await _web.loadRequest(widget.url);
  }

  void _died() {
    if (!mounted) return;
    final m = ScaffoldMessenger.of(context);
    Navigator.of(context).pop();
    sayOn(m, 'This page used too much memory and was closed');
  }

  @override
  void dispose() {
    _forget?.cancel();
    super.dispose();
  }

  /// Tapping Save takes the focus from the page, and Android then drops the
  /// selection. So it is let go a moment later.
  void _choose(String html) {
    _forget?.cancel();
    if (html.trim().isNotEmpty) {
      setState(() => _chosen = html);
    } else if (_chosen.isNotEmpty) {
      _forget = Timer(const Duration(milliseconds: 900), () => mounted && !_busy ? setState(() => _chosen = '') : null);
    }
  }

  Future<void> _save({required bool all}) async {
    final store = context.readStore, nav = Navigator.of(context), m = ScaffoldMessenger.of(context), chosen = all ? null : _chosen;
    _forget?.cancel();
    setState(() => _busy = true);
    final undo = await attempt(context, 'Saving the page', () async {
      final got = '${await _web.runJavaScriptReturningResult(_page)}';
      final html = got.startsWith('"') ? jsonDecode(got) as String : got; // Android gives it quoted
      final url = Uri.tryParse(await _web.currentUrl() ?? '') ?? widget.url;
      return store.clipOpen(store.byStem(widget.note.stem) ?? widget.note, html, url, selection: chosen);
    });
    if (!mounted) return;
    if (undo == null) return setState(() => _busy = false);
    nav.pop();
    sayOn(m, all ? 'Page saved to the note' : 'Selection saved to the note', action: 'Undo', onAction: undo);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors, some = _chosen.isNotEmpty;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (did, _) async {
        if (did) return;
        final nav = Navigator.of(context);
        await _web.canGoBack() ? await _web.goBack() : nav.pop();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(tooltip: 'Close', icon: const Icon(Icons.close), onPressed: () => Navigator.of(context).pop()),
          title: Text(_host ?? '', overflow: TextOverflow.ellipsis),
          actions: [
            IconButton(tooltip: 'Reload', icon: const Icon(Icons.refresh), onPressed: _web.reload),
            IconButton(tooltip: 'Open in your browser', icon: const Icon(Icons.open_in_new), onPressed: () async {
              final u = await _web.currentUrl();
              if (context.mounted) await openUrl(context, u ?? '${widget.url}');
            }),
          ],
          bottom: PreferredSize(preferredSize: const Size.fromHeight(3), child: _progress < 100 ? LinearProgressIndicator(value: _progress / 100, minHeight: 3) : const SizedBox(height: 3)),
        ),
        body: Column(children: [
          Expanded(
            child: _error == null
                ? WebViewWidget(controller: _web)
                : EmptyState(icon: Icons.cloud_off, title: 'This page did not open', hint: _error!, action: FilledButton(onPressed: _web.reload, child: const Text('Try again'))),
          ),
          Material(
            color: c.surfaceContainerLow,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(some ? 'Only the part you selected' : 'Sign in or scroll if you need to. Select text to save only that part.',
                      textAlign: TextAlign.center, style: context.text.bodySmall?.copyWith(color: c.onSurfaceVariant)),
                  const SizedBox(height: 8),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(minimumSize: const Size(0, 50)),
                    onPressed: _busy || _error != null || (_progress < 30 && !some) ? null : () => _save(all: !some),
                    icon: _busy ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.save_alt),
                    label: Text(_busy ? 'Saving…' : some ? 'Save selection' : 'Save page'),
                  ),
                ]),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
