import 'package:material_ui/material_ui.dart';

import '../core/filter.dart';
import '../data/store.dart';
import 'scope.dart';
import 'search_page.dart';
import 'stream_page.dart';

const viewIcon = Icons.filter_alt_outlined;

void openView(BuildContext context, SavedView v) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ViewPage(name: v.name)));

/// Asks for a name and keeps [filter] under it. The saved name, or null.
Future<String?> nameView(BuildContext context, NoteFilter filter, {SavedView? was}) async {
  final store = context.readStore;
  final name = await askName(context,
      title: 'Save view', name: was?.name ?? filter.describe(), taken: {for (final v in store.views) if (v.name != was?.name) v.name.toLowerCase()}, clash: 'There is already a view of this name');
  if (name == null || !context.mounted) return null;
  return attempt(context, 'Saving the view', () async {
    await store.saveView(SavedView(name, filter), was: was?.name);
    return name;
  });
}

/// Asks for a name that is not [taken] (in lower case).
Future<String?> askName(BuildContext context, {required String title, required String name, required Set<String> taken, required String clash}) =>
    showDialog<String>(context: context, builder: (_) => _NameDialog(title: title, name: name, taken: taken, clash: clash));

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.title, required this.name, required this.taken, required this.clash});
  final String title, name, clash;
  final Set<String> taken;
  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _name = TextEditingController(text: widget.name)..selection = TextSelection(baseOffset: 0, extentOffset: widget.name.length);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: _name,
        builder: (context, v, _) {
          final name = v.text.trim(), taken = widget.taken.contains(name.toLowerCase());
          void done() => name.isEmpty || taken ? null : Navigator.pop(context, name);
          return AlertDialog(
            title: Text(widget.title),
            content: TextField(
                controller: _name,
                autofocus: true,
                textCapitalization: TextCapitalization.sentences,
                onSubmitted: (_) => done(),
                decoration: InputDecoration(labelText: 'Name', border: const OutlineInputBorder(), errorText: taken ? widget.clash : null)),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
              FilledButton(onPressed: name.isEmpty || taken ? null : done, child: const Text('Save')),
            ],
          );
        },
      );
}

/// The notes a saved view finds, as a stream.
class ViewPage extends StatefulWidget {
  const ViewPage({super.key, required this.name});
  final String name;
  @override
  State<ViewPage> createState() => _ViewPageState();
}

class _ViewPageState extends State<ViewPage> {
  late String _name = widget.name;

  Future<void> _delete(SavedView v) async {
    final Store store = context.readStore;
    final m = ScaffoldMessenger.of(context), nav = Navigator.of(context);
    final ok = await attempt(context, 'Deleting the view', () async {
      await store.removeView(v);
      return true;
    });
    if (ok != true) return;
    nav.pop();
    sayOn(m, 'View deleted. Its notes are untouched', action: 'Undo', onAction: () => store.saveView(v));
  }

  @override
  Widget build(BuildContext context) {
    final view = context.store.views.where((v) => v.name == _name).firstOrNull;
    if (view == null) return Scaffold(appBar: AppBar(), body: const EmptyState(icon: viewIcon, title: 'This view is gone', hint: 'It was renamed or deleted.'));
    return StreamPage(
      title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(view.name, overflow: TextOverflow.ellipsis, style: context.text.titleMedium),
        if (view.filter.describe() case final d when d != view.name) Text(d, overflow: TextOverflow.ellipsis, style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant)),
      ]),
      pick: (s) => s.find(view.filter),
      composer: false,
      actions: [
        IconButton(
            tooltip: 'Change filters',
            icon: const Icon(Icons.tune),
            onPressed: () async {
              final name = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => SearchPage(view: view)));
              if (name != null && mounted) setState(() => _name = name);
            }),
        IconButton(tooltip: 'Delete view', icon: const Icon(Icons.delete_outline), onPressed: () => _delete(view)),
      ],
      empty: const EmptyState(icon: viewIcon, title: 'No notes match now', hint: 'New ones show here as soon as they do.'),
    );
  }
}
