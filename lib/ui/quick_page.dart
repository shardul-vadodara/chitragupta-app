import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../services/native.dart';
import 'composer.dart';
import 'mentions.dart';
import 'scope.dart';

/// The small window Ctrl+Alt+N opens over any program. What is typed, pasted
/// or spoken goes to the Inbox, and the window goes away.
class QuickPage extends StatefulWidget {
  const QuickPage({super.key, required this.text});
  final LinkController text; // outlives the window, so closing it by mistake loses nothing

  static Route<void> route(LinkController text) => PageRouteBuilder(
      settings: const RouteSettings(name: 'quick'), transitionDuration: Duration.zero, reverseTransitionDuration: Duration.zero, pageBuilder: (_, _, _) => QuickPage(text: text));

  @override
  State<QuickPage> createState() => _QuickPageState();
}

class _QuickPageState extends State<QuickPage> {
  final _start = ValueNotifier<Capture?>(Capture.text);
  List<String> _refs = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => Native.quickReady());
  }

  @override
  void dispose() {
    _start.dispose();
    super.dispose();
  }

  /// Whatever was opened from here has closed by the time this is asked.
  void _close() => Navigator.of(context).pop();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _close},
      child: Scaffold(
        body: Column(children: [
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.inbox_outlined, color: c.primary),
                  const SizedBox(height: 8),
                  Text('Quick note to your Inbox', style: context.text.titleMedium),
                  const SizedBox(height: 4),
                  Text('Enter saves. Esc closes.', style: context.text.bodyMedium?.copyWith(color: c.onSurfaceVariant)),
                ]),
              ),
            ),
          ),
          Composer(to: const [], refs: _refs, onRefs: (r) => setState(() => _refs = r), start: _start, text: widget.text, onSent: _close),
        ]),
      ),
    );
  }
}
