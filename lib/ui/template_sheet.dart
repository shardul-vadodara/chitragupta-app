import 'package:material_ui/material_ui.dart';

import '../core/links.dart';
import '../core/note.dart';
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

  @override
  Widget build(BuildContext context) {
    final all = _all;
    if (all == null) return const SizedBox(height: 160, child: Center(child: CircularProgressIndicator()));
    if (all.isEmpty) {
      return const SafeArea(
          child: Padding(
              padding: EdgeInsets.only(bottom: 16),
              child: EmptyState(icon: Icons.copy_all_outlined, title: 'No templates yet', hint: 'Open a note and choose “Save as template” from its menu. Markdown files in the vault’s Templates folder show here too.')));
    }
    return SafeArea(
      child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(8, 0, 8, 12), children: [
        for (final t in all)
          ListTile(
              leading: const Icon(Icons.copy_all_outlined),
              title: Text(t.name),
              onTap: () => Navigator.pop(context, t),
              trailing: IconButton(tooltip: 'Delete template', icon: const Icon(Icons.delete_outline), onPressed: () => _delete(t))),
      ]),
    );
  }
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
