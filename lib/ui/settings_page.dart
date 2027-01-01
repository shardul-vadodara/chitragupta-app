import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../data/store.dart';
import '../services/native.dart';
import '../services/sarvam.dart';
import '../services/updater.dart';
import 'scope.dart';
import 'update_banner.dart';

/// Asks for the folder, and first for the right to use it. The vault is an
/// ordinary folder that Obsidian and sync apps write to as well, which on
/// Android needs "All files access".
Future<void> chooseVault(BuildContext context) async {
  final store = context.readStore, m = ScaffoldMessenger.of(context);
  await attempt(context, 'Opening the folder', () async {
    if (isPhone) {
      var ok = await Permission.manageExternalStorage.request().isGranted;
      if (!ok) ok = await Permission.storage.request().isGranted; // Android 10 and older
      if (!ok) return sayOn(m, 'Allow “All files access” so the app can use your folder');
    }
    // A path, not a content address: the vault is read with ordinary file
    // calls, which all-files access allows. The probe below checks it works.
    // ignore: deprecated_member_use
    var dir = await FilePicker.getDirectoryPath(dialogTitle: 'Choose your vault');
    if (dir == null) return;
    // Picking the app's own folder inside the vault is an easy mistake.
    if (p.basename(dir) == 'Chitragupta') dir = p.dirname(dir);
    // Android hands back a path even where it will not let the app write.
    final probe = File(p.join(dir, '.chitragupta-check'));
    await probe.writeAsString('ok');
    await probe.delete();
    await store.open(dir);
  });
}

class WelcomePage extends StatelessWidget {
  const WelcomePage({super.key});
  @override
  Widget build(BuildContext context) {
    final saved = context.store.settings.vault;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.history_edu, size: 52, color: context.colors.primary),
                const SizedBox(height: 20),
                Text('Chitragupta', style: context.text.headlineMedium?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                Text('Speak it, write it, share it. Everything is kept as plain files in a folder you own.', style: context.text.bodyLarge),
                const SizedBox(height: 28),
                FilledButton.icon(
                    style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 52)),
                    onPressed: () => chooseVault(context),
                    icon: const Icon(Icons.folder_open),
                    label: Text(saved == null ? 'Choose your vault folder' : 'Choose the folder again')),
                const SizedBox(height: 14),
                Text(
                    isPhone
                        ? 'Pick your Obsidian vault, or any folder in shared storage such as Documents. Android will ask for “All files access”. Notes already in a Chitragupta folder there are picked up as they are.'
                        : 'Pick your Obsidian vault or any other folder. Notes already in a Chitragupta folder there are picked up as they are.',
                    style: context.text.bodyMedium?.copyWith(color: context.colors.onSurfaceVariant)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.onTheme});
  final VoidCallback onTheme;
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final Store _store = context.readStore;
  late final _key = TextEditingController(text: _store.settings.sarvamKey);
  bool _show = false;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _saveKey() async {
    final ok = await attempt(context, 'Saving the key', () async {
      await _store.settings.setSarvamKey(_key.text);
      return true;
    });
    if (ok != true || !mounted) return;
    FocusScope.of(context).unfocus();
    context.say(_key.text.trim().isEmpty ? 'Key removed' : 'Key saved');
    _store.resumeWaiting();
  }

  @override
  Widget build(BuildContext context) {
    final s = context.store.settings;
    Widget heading(String t) => Padding(padding: const EdgeInsets.fromLTRB(16, 24, 16, 8), child: Text(t, style: context.text.titleSmall?.copyWith(color: context.colors.primary)));
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: ListView(padding: const EdgeInsets.only(bottom: 32), children: [
            heading('Vault'),
            ListTile(leading: const Icon(Icons.folder_outlined), title: Text(s.vault ?? 'Not chosen'), subtitle: const Text('Notes are in its Chitragupta folder'), trailing: const Icon(Icons.chevron_right), onTap: () => chooseVault(context)),
            if (isPhone) ...[
              heading('Quick capture'),
              ListTile(
                  leading: const Icon(Icons.widgets_outlined),
                  title: const Text('Add the home-screen widget'),
                  subtitle: const Text('Record without opening the app. There is also a “Record note” tile: edit Quick Settings to add it'),
                  onTap: () async {
                    final ok = await attempt(context, 'Adding the widget', Native.addWidget);
                    if (ok == false && context.mounted) context.say('Hold an empty spot on the home screen, choose Widgets, then Chitragupta');
                  }),
            ],
            if (Platform.isWindows) ...[
              heading('Quick capture'),
              SwitchListTile(
                  title: const Text('Ctrl+Alt+N from any program'),
                  subtitle: const Text('Opens a small window to type, paste or speak. Closing the app then leaves it near the clock; to end it, right-click its icon there'),
                  value: s.quickKey,
                  onChanged: (v) async {
                    setState(() => s.quickKey = v);
                    final ok = await Native.stayNearClock(v);
                    if (!ok && context.mounted) context.say('Another program uses Ctrl+Alt+N, so it does not work here');
                  }),
            ],
            if (isPhone) ...[
              heading('Web clipper'),
              ListTile(
                  leading: const Icon(Icons.logout),
                  title: const Text('Sign out of all sites'),
                  subtitle: const Text('Forgets where you signed in while using “Open and clip”'),
                  onTap: () async {
                    final ok = await attempt(context, 'Signing out', () async {
                      await WebViewCookieManager().clearCookies();
                      await WebViewController().clearLocalStorage();
                      return true;
                    });
                    if (ok == true && context.mounted) context.say('Signed out of every site');
                  }),
            ],
            heading('Transcription'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: _key,
                obscureText: !_show,
                autocorrect: false,
                enableSuggestions: false,
                onSubmitted: (_) => _saveKey(),
                decoration: InputDecoration(
                  labelText: 'Sarvam API key',
                  helperText: 'From dashboard.sarvam.ai. Kept encrypted on this device. Recordings you transcribe are sent to Sarvam.',
                  helperMaxLines: 3,
                  border: const OutlineInputBorder(),
                  suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(tooltip: _show ? 'Hide key' : 'Show key', icon: Icon(_show ? Icons.visibility_off_outlined : Icons.visibility_outlined), onPressed: () => setState(() => _show = !_show)),
                    IconButton(tooltip: 'Save key', icon: const Icon(Icons.check), onPressed: _saveKey),
                  ]),
                ),
              ),
            ),
            SwitchListTile(title: const Text('Transcribe new recordings'), subtitle: const Text('Otherwise tap the captions button on a note'), value: s.autoTranscribe, onChanged: (v) => setState(() => s.autoTranscribe = v)),
            SwitchListTile(title: const Text('Suggest tasks'), subtitle: const Text('Sends each new transcript to Sarvam to look for tasks. You choose which to add'), value: s.suggestTasks, onChanged: (v) => setState(() => s.suggestTasks = v)),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: DropdownButtonFormField<String>(
                  initialValue: Sarvam.languages.containsKey(s.language) ? s.language : 'unknown',
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Spoken language', border: OutlineInputBorder()),
                  items: [for (final e in Sarvam.languages.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                  onChanged: (v) => s.language = v ?? 'unknown'),
            ),
            heading('Appearance'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SegmentedButton<ThemeMode>(
                  showSelectedIcon: false,
                  segments: const [ButtonSegment(value: ThemeMode.system, label: Text('System')), ButtonSegment(value: ThemeMode.light, label: Text('Light')), ButtonSegment(value: ThemeMode.dark, label: Text('Dark'))],
                  selected: {s.themeMode},
                  onSelectionChanged: (v) {
                    setState(() => s.themeMode = v.first);
                    widget.onTheme();
                  }),
            ),
            heading('About'),
            if (context.readStore.updater case final u?) _Updates(updater: u),
            ListTile(leading: const Icon(Icons.description_outlined), title: const Text('Licences'), onTap: () => showLicensePage(context: context, applicationName: 'Chitragupta', applicationLegalese: 'Free software under the GNU GPL, version 3 or later')),
          ]),
        ),
      ),
    );
  }
}

class _Updates extends StatefulWidget {
  const _Updates({required this.updater});
  final Updater updater;
  @override
  State<_Updates> createState() => _UpdatesState();
}

class _UpdatesState extends State<_Updates> {
  bool _looking = false;

  Future<void> _look() async {
    setState(() => _looking = true);
    final ok = await attempt(context, 'Checking', () async {
      await widget.updater.check();
      return true;
    });
    if (!mounted) return;
    setState(() => _looking = false);
    if (ok == true && widget.updater.found == null) context.say('You have the latest version');
  }

  @override
  Widget build(BuildContext context) {
    final s = context.readStore.settings;
    return Column(children: [
      const Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: UpdateBanner()),
      FutureBuilder(
        future: Native.version(),
        builder: (context, v) => ListTile(
            leading: const Icon(Icons.info_outline),
            title: Text('Version ${v.data ?? ''}'),
            subtitle: const Text('Tap to check for a newer one'),
            trailing: _looking ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)) : null,
            onTap: _looking ? null : _look),
      ),
      SwitchListTile(title: const Text('Check for updates'), subtitle: const Text('Asks GitHub once a day'), value: s.checkUpdates, onChanged: (v) => setState(() => s.checkUpdates = v)),
    ]);
  }
}
