import 'package:material_ui/material_ui.dart';

import '../services/native.dart';
import '../services/updater.dart';
import 'note_page.dart';
import 'scope.dart';

/// Offers the newer version, when there is one.
class UpdateBanner extends StatelessWidget {
  const UpdateBanner({super.key});

  Future<void> _go(BuildContext context, Updater u) async {
    if (!u.ready) {
      final ok = await attempt(context, 'Downloading', () async {
        await u.download();
        return true;
      });
      if (ok != true || !context.mounted || !isPhone) return; // Windows would close the app: that is for a second tap
    }
    if (context.recorder.active) {
      context.say('Finish the recording first');
      return;
    }
    if (!isPhone) {
      // A page being left saves what was typed; the app is about to close.
      Navigator.of(context).popUntil((r) => r.isFirst);
      await context.readStore.written();
      if (!context.mounted) return;
    }
    final why = await attempt(context, 'Installing', () async => await u.install() ?? '');
    if (why != null && why.isNotEmpty && context.mounted) context.say(why);
  }

  @override
  Widget build(BuildContext context) {
    final u = context.readStore.updater, c = context.colors;
    if (u == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: u,
      builder: (context, _) {
        final r = u.found, p = u.progress;
        if (r == null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: Material(
            color: c.primaryContainer,
            borderRadius: BorderRadius.circular(16),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                leading: Icon(Icons.system_update_alt, color: c.onPrimaryContainer),
                title: Text(u.ready ? 'Version ${r.version} is ready' : 'Version ${r.version} is out', style: TextStyle(color: c.onPrimaryContainer)),
                subtitle: InkWell(onTap: () => openUrl(context, r.page), child: Text('What’s new', style: TextStyle(color: c.onPrimaryContainer, decoration: TextDecoration.underline))),
                trailing: FilledButton(
                    onPressed: p != null ? null : () => _go(context, u),
                    child: Text(p != null ? '${(p * 100).round()}%' : !u.ready ? 'Update' : isPhone ? 'Install' : 'Restart')),
              ),
              if (p != null) Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 12), child: LinearProgressIndicator(value: p, minHeight: 6, borderRadius: BorderRadius.circular(3), semanticsLabel: 'Downloading')),
            ]),
          ),
        );
      },
    );
  }
}
