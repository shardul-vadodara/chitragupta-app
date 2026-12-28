import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

  String? get vault => _prefs.getString('vault');
  set vault(String? v) => v == null ? _prefs.remove('vault') : _prefs.setString('vault', v);
  bool get autoTranscribe => _prefs.getBool('auto_transcribe') ?? true;
  set autoTranscribe(bool v) => _prefs.setBool('auto_transcribe', v);
  String get language => _prefs.getString('language') ?? 'unknown';
  set language(String v) => _prefs.setString('language', v);
  ThemeMode get themeMode => ThemeMode.values.asNameMap()[_prefs.getString('theme')] ?? ThemeMode.system;
  set themeMode(ThemeMode v) => _prefs.setString('theme', v.name);

  /// Recordings still to be transcribed, so one made offline is picked up later.
  Set<String> get waiting => {...?_prefs.getStringList('waiting')};
  set waiting(Set<String> v) => _prefs.setStringList('waiting', v.toList());
}
