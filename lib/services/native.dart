import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

/// True on a phone. Read from the Flutter target rather than `dart:io`, so a
/// widget test counts as a phone unless it says otherwise.
bool get isPhone => defaultTargetPlatform == TargetPlatform.android;

class Share {
  Share({this.text = '', this.subject = '', this.paths = const [], this.failed = 0});
  final String text;
  final String subject;
  final List<String> paths;
  final int failed;
}

/// The Kotlin side is MainActivity.kt; the desktop has none and falls back.
class Native {
  static const _channel = MethodChannel('chitragupta/native');

  static void onShared(VoidCallback f) => _channel.setMethodCallHandler((call) async {
        if (call.method == 'shared') f();
      });

  static Future<List<Share>> takeShares() async {
    if (!isPhone) return [];
    final list = await _channel.invokeListMethod<Map>('takeShares') ?? [];
    return [
      for (final m in list)
        Share(text: '${m['text']}', subject: '${m['subject']}', paths: [...(m['paths'] as List).cast<String>()], failed: m['failed'] as int),
    ];
  }

  static Future<bool> openFile(String path) async =>
      isPhone ? await _channel.invokeMethod<bool>('open', path) ?? false : launchUrl(Uri.file(path));

  static Future<Duration?> duration(String path) async {
    if (!isPhone) return null;
    try {
      final r = await _channel.invokeMapMethod<String, Object?>('mediaInfo', {'path': path});
      return r?['ms'] == null ? null : Duration(milliseconds: r!['ms']! as int);
    } on MissingPluginException {
      return null;
    }
  }

  static final _stills = <String, Future<String?>>{};

  /// A picture from the start of a video, kept in the app's cache.
  static Future<String?> still(String video) => _stills[video] ??= () async {
        if (!isPhone) return null;
        try {
          final f = File(video);
          final key = '${video.hashCode.toRadixString(16)}_${(await f.lastModified()).millisecondsSinceEpoch}.jpg';
          final out = p.join((await getTemporaryDirectory()).path, 'stills', key);
          if (await File(out).exists()) return out;
          final r = await _channel.invokeMapMethod<String, Object?>('mediaInfo', {'path': video, 'still': out});
          return r?['still'] as String?;
        } catch (_) {
          return null;
        }
      }();
}
