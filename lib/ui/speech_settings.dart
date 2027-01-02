import 'package:material_ui/material_ui.dart';

import '../core/note.dart';
import '../data/store.dart';
import '../services/sarvam.dart';
import '../services/speech.dart';
import 'scope.dart';

/// Nothing is set up yet to transcribe with.
Future<void> setUpSpeech(BuildContext context) => showSheet<void>(
    context,
    (c) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 16),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 12), child: Text('Turn recordings into text', style: c.text.titleLarge)),
              const SpeechSettings(),
            ]),
          ),
        ));

String megabytes(int bytes) => '${(bytes / 1e6).round()} MB';

/// Writes down [n] another way than usual, in place of what it has.
Future<void> transcribeWith(BuildContext context, Note n) async {
  final store = context.readStore, m = ScaffoldMessenger.of(context), speech = store.speech;
  final here = speech != null && speech.available ? speech.ready : const <String>[];
  final sarvam = store.settings.sarvamKey.isNotEmpty && !n.excludeFromAi && n.type == NoteType.voice;
  if (here.isEmpty && !sarvam) return setUpSpeech(context);
  final by = await showSheet<String>(
      context,
      (c) => SafeArea(
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.only(bottom: 12), children: [
              if (n.transcript.isNotEmpty) const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text('The new text takes the place of the transcript, with any changes you made to it.')),
              for (final l in here) ListTile(leading: const Icon(Icons.lock_outline), title: Text(Speech.languages[l]!.label), subtitle: const Text('On this device'), onTap: () => Navigator.pop(c, l)),
              if (sarvam) ListTile(leading: const Icon(Icons.cloud_outlined), title: const Text('Sarvam'), subtitle: const Text('Sends the recording to Sarvam'), onTap: () => Navigator.pop(c, 'sarvam')),
            ]),
          ));
  if (by == null) return;
  final before = n.transcript;
  await store.transcribe(n, by: by);
  final now = store.byStem(n.stem);
  if (before.isEmpty || now == null || now.transcript == before || store.work[n.stem]?.failed == true) return;
  sayOn(m, 'Transcribed again', action: 'Undo', onAction: () => store.update(now, (x) => x.transcript = before));
}

/// Where recordings are turned into text, and all that it needs.
class SpeechSettings extends StatefulWidget {
  const SpeechSettings({super.key});
  @override
  State<SpeechSettings> createState() => _SpeechSettingsState();
}

class _SpeechSettingsState extends State<SpeechSettings> {
  late final Store _store = context.readStore;
  late final _key = TextEditingController(text: _store.settings.sarvamKey);
  late String? _language = _store.settings.speechLanguage;
  bool _show = false;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _saveKey() async {
    final here = _store.settings.onDevice; // adding a key must not change the choice made
    final ok = await attempt(context, 'Saving the key', () async {
      await _store.settings.setSarvamKey(_key.text);
      _store.settings.onDevice = here;
      return true;
    });
    if (ok != true || !mounted) return;
    FocusScope.of(context).unfocus();
    context.say(_key.text.trim().isEmpty ? 'Key removed' : 'Key saved');
    setState(() {});
    _store.resumeWaiting();
  }

  void _choose(String language) {
    setState(() => _language = _store.settings.speechLanguage = language);
    _store.resumeWaiting();
  }

  Future<void> _fetch(Speech speech) async {
    final l = _language!;
    final ok = await attempt(context, 'The download', () async {
      await speech.fetch(l);
      return true;
    });
    if (ok == true) await _store.resumeWaiting();
  }

  @override
  Widget build(BuildContext context) {
    final s = _store.settings, speech = _store.speech, can = speech?.available ?? false, here = _store.onDevice, c = context.colors;
    Widget pad(Widget w, [double top = 0]) => Padding(padding: EdgeInsets.fromLTRB(16, top, 16, 8), child: w);
    Widget say(String t) => pad(Text(t, style: context.text.bodyMedium?.copyWith(color: c.onSurfaceVariant)));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (can)
        pad(SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: true, icon: Icon(Icons.lock_outline), label: Text('On this device')),
              ButtonSegment(value: false, icon: Icon(Icons.cloud_outlined), label: Text('Sarvam')),
            ],
            selected: {here},
            onSelectionChanged: (v) => setState(() => s.onDevice = v.first))),
      if (here) ...[
        say('Free, and recordings never leave this device. It hears one language at a time.'),
        pad(
            DropdownButtonFormField<String>(
                initialValue: Speech.languages.containsKey(_language) ? _language : null,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Spoken language', hintText: 'Choose one', border: OutlineInputBorder()),
                items: [for (final e in Speech.languages.entries) DropdownMenuItem(value: e.key, child: Text(e.value.label))],
                onChanged: (v) => _choose(v!)),
            8),
        if (_language case final l? when Speech.languages.containsKey(l))
          ListenableBuilder(
            listenable: speech!,
            builder: (context, _) {
              final name = Speech.languages[l]!.label.split(' · ').last;
              if (speech.fetching case final f?) {
                return ListTile(
                    title: Text('Downloading ${Speech.languages[f]!.label.split(' · ').last}… ${(speech.progress * 100).round()}%'), subtitle: Padding(padding: const EdgeInsets.only(top: 8), child: LinearProgressIndicator(value: speech.progress)));
              }
              return speech.has(l)
                  ? ListTile(
                      leading: Icon(Icons.check_circle_outline, color: c.primary),
                      title: Text('$name is ready'),
                      subtitle: const Text('Works without a connection'),
                      trailing: IconButton(tooltip: 'Remove $name', icon: const Icon(Icons.delete_outline), onPressed: () => attempt(context, 'Removing it', () => speech.remove(l))))
                  : pad(FilledButton.icon(onPressed: () => _fetch(speech), icon: const Icon(Icons.download_outlined), label: Text('Download $name · ${megabytes(speech.toFetch(l))}')));
            },
          ),
      ],
      if (!here) say('Recordings are sent to Sarvam, with your own key.'),
      pad(
          TextField(
            controller: _key,
            obscureText: !_show,
            autocorrect: false,
            enableSuggestions: false,
            onSubmitted: (_) => _saveKey(),
            decoration: InputDecoration(
              labelText: 'Sarvam API key',
              helperText: 'From dashboard.sarvam.ai. Kept encrypted on this device.${here ? ' Needed here only to suggest tasks.' : ''}',
              helperMaxLines: 3,
              border: const OutlineInputBorder(),
              suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(tooltip: _show ? 'Hide key' : 'Show key', icon: Icon(_show ? Icons.visibility_off_outlined : Icons.visibility_outlined), onPressed: () => setState(() => _show = !_show)),
                IconButton(tooltip: 'Save key', icon: const Icon(Icons.check), onPressed: _saveKey),
              ]),
            ),
          ),
          8),
      if (!here)
        pad(
            DropdownButtonFormField<String>(
                initialValue: Sarvam.languages.containsKey(s.language) ? s.language : 'unknown',
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Spoken language', border: OutlineInputBorder()),
                items: [for (final e in Sarvam.languages.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                onChanged: (v) => s.language = v ?? 'unknown'),
            8),
      SwitchListTile(title: const Text('Transcribe new recordings'), subtitle: const Text('Otherwise tap the captions button on a note'), value: s.autoTranscribe, onChanged: (v) => setState(() => s.autoTranscribe = v)),
      SwitchListTile(
          title: const Text('Suggest tasks'),
          subtitle: Text(s.sarvamKey.isEmpty ? 'Needs a Sarvam key' : 'Sends the text of each new transcript to Sarvam to look for tasks. You choose which to add'),
          value: s.suggestTasks && s.sarvamKey.isNotEmpty,
          onChanged: s.sarvamKey.isEmpty ? null : (v) => setState(() => s.suggestTasks = v)),
    ]);
  }
}
