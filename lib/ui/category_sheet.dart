import 'package:material_ui/material_ui.dart';

import '../core/threads.dart';
import 'scope.dart';
import 'theme.dart';

/// Makes a category, or changes [was]. Its key when saved, empty when it was
/// deleted, null when nothing was done.
Future<String?> editCategory(BuildContext context, [OwnKind? was]) => showSheet<String>(context, (_) => _CategorySheet(was: was));

class _CategorySheet extends StatefulWidget {
  const _CategorySheet({this.was});
  final OwnKind? was;
  @override
  State<_CategorySheet> createState() => _CategorySheetState();
}

class _CategorySheetState extends State<_CategorySheet> {
  late final _name = TextEditingController(text: widget.was?.label);
  late String _icon = categoryIcons.containsKey(widget.was?.icon) ? widget.was!.icon : categoryIcons.keys.first;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _do(String what, Future<void> Function() f, String result) async {
    setState(() => _busy = true);
    final nav = Navigator.of(context);
    final ok = await attempt(context, what, () async {
      await f();
      return true;
    });
    if (!mounted) return;
    ok == true ? nav.pop(result) : setState(() => _busy = false);
  }

  void _save() {
    final label = _name.text.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (label.isEmpty || _busy) return;
    if (takenCategories(except: widget.was).contains(label.toLowerCase())) return setState(() => _error = 'This is already there. Choose another name');
    final key = widget.was?.key ?? categoryKey(label);
    if (key.isEmpty) return setState(() => _error = 'Use at least one letter');
    _do('Saving the category', () => context.readStore.saveCategory(OwnKind(key, label, _icon)), key);
  }

  void _delete() {
    final store = context.readStore, m = ScaffoldMessenger.of(context), was = widget.was!;
    _do('Deleting the category', () async {
      await store.removeCategory(was);
      sayOn(m, '${was.label} deleted. Its notes are untouched', action: 'Undo', onAction: () => store.saveCategory(was));
    }, '');
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(child: Text(widget.was == null ? 'New category' : 'Edit category', style: context.text.titleLarge)),
              if (widget.was != null) IconButton(tooltip: 'Delete category', icon: const Icon(Icons.delete_outline), onPressed: _busy ? null : _delete),
            ]),
            const SizedBox(height: 12),
            TextField(
                controller: _name,
                autofocus: widget.was == null,
                textCapitalization: TextCapitalization.words,
                onChanged: (_) => setState(() => _error = null),
                onSubmitted: (_) => _save(),
                decoration: InputDecoration(labelText: 'Name', hintText: 'Place, Book, Group', border: const OutlineInputBorder(), errorText: _error)),
            const SizedBox(height: 12),
            Wrap(spacing: 4, runSpacing: 4, children: [
              for (final MapEntry(key: name, value: icon) in categoryIcons.entries)
                IconButton(
                    tooltip: 'Icon: $name',
                    isSelected: _icon == name,
                    style: _icon == name ? IconButton.styleFrom(backgroundColor: context.colors.primary, foregroundColor: context.colors.onPrimary) : null,
                    icon: Icon(icon),
                    onPressed: () => setState(() => _icon = name)),
            ]),
            const SizedBox(height: 14),
            FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(0, 50)), onPressed: _busy || _name.text.trim().isEmpty ? null : _save, child: Text(widget.was == null ? 'Create category' : 'Save')),
          ]),
        ),
      );
}
