import 'package:material_ui/material_ui.dart';

import '../core/links.dart';
import '../core/note.dart';
import '../core/starters.dart';
import '../core/template.dart';
import 'scope.dart';
import 'views.dart';

/// Chooses a template to start a note from.
class TemplateSheet extends StatefulWidget {
  const TemplateSheet({super.key});
  @override
  State<TemplateSheet> createState() => _TemplateSheetState();
}

class _TemplateSheetState extends State<TemplateSheet> {
  List<Template>? _all;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final all = await attempt(context, 'Reading templates', context.readStore.vault!.templates);
    if (mounted) setState(() => _all = all ?? const []);
  }

  Future<void> _delete(Template t) async {
    final vault = context.readStore.vault!;
    // On top of the sheet, where a message at the bottom would be hidden.
    final sure = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(title: Text('Delete “${t.name}”?'), content: const Text('It moves to the vault’s trash. Notes made from it stay.'), actions: [
              TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Delete')),
            ]));
    if (sure != true || !mounted) return;
    await attempt(context, 'Deleting', () => vault.trashTemplate(t));
    await _load();
  }

  /// A ready-made one is copied into the vault by its first edit.
  Future<void> _edit(Template t) async {
    final saved = await Navigator.of(context).push(MaterialPageRoute<bool>(fullscreenDialog: true, builder: (_) => _TemplateEditor(t)));
    if (saved == true && mounted) await _load();
  }

  void _hide(Set<String> names) => setState(() => context.readStore.settings.hiddenTemplates = names);

  @override
  Widget build(BuildContext context) {
    final all = _all;
    if (all == null) return const SizedBox(height: 160, child: Center(child: CircularProgressIndicator()));
    final own = {for (final t in all) t.name.toLowerCase()}, hidden = context.readStore.settings.hiddenTemplates;
    final ready = [for (final t in starters) if (!own.contains(t.name.toLowerCase())) t];
    final shown = [for (final t in ready) if (!hidden.contains(t.name)) t], away = ready.length - shown.length;
    Widget heading(String s) => Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 4), child: Text(s, style: context.text.titleSmall?.copyWith(color: context.colors.primary)));
    Widget menu(Template t, Map<String, VoidCallback> items) => PopupMenuButton<VoidCallback>(
        tooltip: 'Options for ${t.name}', onSelected: (f) => f(), itemBuilder: (_) => [for (final e in items.entries) PopupMenuItem(value: e.value, child: Text(e.key))]);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          heading('Yours'),
          if (all.isEmpty)
            Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 8), child: Text('Open a note and choose “Save as template” from its menu, or customise one below.', style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant))),
          for (final t in all)
            ListTile(
                leading: const Icon(Icons.copy_all_outlined), title: Text(t.name), onTap: () => Navigator.pop(context, t), trailing: menu(t, {'Edit': () => _edit(t), 'Delete': () => _delete(t)})),
          if (shown.isNotEmpty) heading('Ready-made'),
          for (final t in shown)
            ListTile(
                leading: const Icon(Icons.auto_awesome_outlined),
                title: Text(t.name),
                subtitle: Text(t.about),
                onTap: () => Navigator.pop(context, t),
                trailing: menu(t, {'Customise': () => _edit(t), 'Hide': () => _hide({...hidden, t.name})})),
          if (away > 0) Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: () => _hide(const {}), child: Text('Show $away hidden'))),
        ]),
      ),
    );
  }
}

class _TemplateEditor extends StatefulWidget {
  const _TemplateEditor(this.template);
  final Template template;
  @override
  State<_TemplateEditor> createState() => _TemplateEditorState();
}

class _TemplateEditorState extends State<_TemplateEditor> {
  late final _title = TextEditingController(text: widget.template.words.$1), _body = TextEditingController(text: widget.template.words.$2);
  bool _busy = false;

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  bool get _changed => (_title.text, _body.text) != widget.template.words;

  Future<void> _save() async {
    setState(() => _busy = true);
    final vault = context.readStore.vault!, t = widget.template, text = t.withWords(_title.text, _body.text);
    final ok = await attempt(context, 'Saving the template', () async {
      await (t is Starter ? vault.addTemplate(t.name, text) : vault.editTemplate(t, text));
      return true;
    });
    if (!mounted) return;
    ok == true ? Navigator.of(context).pop(true) : setState(() => _busy = false);
  }

  Future<void> _leave() async {
    final sure = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(title: const Text('Leave without saving?'), actions: [
              TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Keep editing')),
              FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Leave')),
            ]));
    if (sure == true && mounted) Navigator.of(context).pop(false);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([_title, _body]),
        builder: (context, _) => PopScope(
          canPop: !_changed || _busy,
          onPopInvokedWithResult: (left, _) => left ? null : _leave(),
          child: Scaffold(
            appBar: AppBar(title: Text(widget.template.name), actions: [
              Padding(padding: const EdgeInsets.only(right: 12), child: FilledButton(onPressed: _busy ? null : _save, child: const Text('Save'))),
            ]),
            body: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: ListView(padding: const EdgeInsets.all(16), children: [
                  TextField(controller: _title, decoration: const InputDecoration(labelText: 'Title of the note', border: OutlineInputBorder())),
                  const SizedBox(height: 16),
                  TextField(
                      controller: _body,
                      minLines: 10,
                      maxLines: null,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(labelText: 'Text', alignLabelWithHint: true, border: OutlineInputBorder())),
                  const SizedBox(height: 12),
                  Text('A line that begins with  - [ ]  becomes a task.\n{{date:D MMM YYYY}} becomes the day, and {{time}} the time.', style: context.text.bodySmall?.copyWith(color: context.colors.onSurfaceVariant)),
                ]),
              ),
            ),
          ),
        ),
      );
}

Future<void> saveAsTemplate(BuildContext context, Note n) async {
  final vault = context.readStore.vault!, m = ScaffoldMessenger.of(context);
  final all = await attempt(context, 'Reading templates', vault.templates);
  if (all == null || !context.mounted) return;
  final name = await askName(context, title: 'Save as template', name: cleanName(n.label), taken: {for (final t in all) t.name.toLowerCase()}, clash: 'There is already a template of this name');
  if (name == null || !context.mounted) return;
  final ok = await attempt(context, 'Saving the template', () async {
    await vault.addTemplate(name, Template.of(n));
    return true;
  });
  if (ok == true) sayOn(m, 'Saved. Use it from + where you write');
}
