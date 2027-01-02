import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/dates.dart';
import '../core/suggest.dart';

/// Kept on this device, not in the vault. The API key is in the system's
/// encrypted storage.
class Settings {
  Settings._(this._prefs, this.sarvamKey);
  final SharedPreferences _prefs;
  static const _secure = FlutterSecureStorage();

  String sarvamKey;

  static Future<Settings> load() async {
    final prefs = await SharedPreferences.getInstance();
    var key = '';
    try {
      key = await _secure.read(key: 'sarvam_key') ?? '';
    } catch (_) {
      // Unreadable after a restore to another phone: ask for it again.
    }
    return Settings._(prefs, key);
  }

  Future<void> setSarvamKey(String v) async {
    sarvamKey = v.trim();
    await _secure.write(key: 'sarvam_key', value: sarvamKey);
  }

  /// Takes in what was saved while the app was closed, by the widget.
  Future<void> reload() => _prefs.reload();

  String? get vault => _prefs.getString('vault');
  set vault(String? v) => v == null ? _prefs.remove('vault') : _prefs.setString('vault', v);
  bool get autoTranscribe => _prefs.getBool('auto_transcribe') ?? true;
  set autoTranscribe(bool v) => _prefs.setBool('auto_transcribe', v);
  bool get suggestTasks => _prefs.getBool('suggest_tasks') ?? true;
  set suggestTasks(bool v) => _prefs.setBool('suggest_tasks', v);

  /// Look for a new version once a day.
  bool get checkUpdates => _prefs.getBool('check_updates') ?? true;
  set checkUpdates(bool v) => _prefs.setBool('check_updates', v);
  DateTime? get updatesChecked => DateTime.tryParse(_prefs.getString('updates_checked') ?? '');
  set updatesChecked(DateTime? v) => v == null ? _prefs.remove('updates_checked') : _prefs.setString('updates_checked', isoSecond(v));

  /// The newest version seen, so that it is offered again after a restart.
  String? get newest => _prefs.getString('newest_version');
  set newest(String? v) => v == null ? _prefs.remove('newest_version') : _prefs.setString('newest_version', v);

  /// Ready-made templates the person does not want to see.
  Set<String> get hiddenTemplates => {...?_prefs.getStringList('hidden_templates')};
  set hiddenTemplates(Set<String> v) => _prefs.setStringList('hidden_templates', [...v]);

  /// Windows: Ctrl+Alt+N from any program, which needs the app to stay near the clock.
  bool get quickKey => _prefs.getBool('quick_key') ?? true;
  set quickKey(bool v) => _prefs.setBool('quick_key', v);

  /// Recordings are written down here, not sent to Sarvam.
  bool get onDevice => _prefs.getBool('on_device') ?? sarvamKey.isEmpty;
  set onDevice(bool v) => _prefs.setBool('on_device', v);

  /// What is spoken, for that.
  String? get speechLanguage => _prefs.getString('speech_language');
  set speechLanguage(String? v) => v == null ? _prefs.remove('speech_language') : _prefs.setString('speech_language', v);

  String get language => _prefs.getString('language') ?? 'unknown';
  set language(String v) => _prefs.setString('language', v);
  ThemeMode get themeMode => ThemeMode.values.asNameMap()[_prefs.getString('theme')] ?? ThemeMode.system;
  set themeMode(ThemeMode v) => _prefs.setString('theme', v.name);

  /// Tasks heard in a note and not yet answered, by its stem.
  Map<String, List<Suggestion>> get suggestions {
    try {
      final j = jsonDecode(_prefs.getString('suggestions') ?? '{}') as Map;
      return {
        for (final e in j.entries)
          '${e.key}': [for (final s in e.value as List) (text: '${(s as Map)['text']}', due: DateTime.tryParse('${s['due']}'))],
      };
    } catch (_) {
      return {};
    }
  }

  set suggestions(Map<String, List<Suggestion>> v) => _prefs.setString(
      'suggestions',
      jsonEncode({
        for (final e in v.entries) e.key: [for (final s in e.value) {'text': s.text, 'due': s.due == null ? null : isoSecond(s.due!)}],
      }));

  /// Recordings still to be transcribed, so one made offline is picked up later.
  Set<String> get waiting => {...?_prefs.getStringList('waiting')};
  set waiting(Set<String> v) => _prefs.setStringList('waiting', v.toList());
}
