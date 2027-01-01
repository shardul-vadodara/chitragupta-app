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
  Share({this.text = '', this.subject = '', this.paths = const [], this.failed = 0, this.action});
  final String text;
  final String subject;
  final List<String> paths;
  final int failed;

  /// Not a share but a tap on the widget: `write`, `photo` or `microphone`.
  final String? action;
}

/// Made from the widget or the tile, while the app was closed.
typedef QuickRecording = ({String path, DateTime at, Duration? length});

/// The Kotlin side is MainActivity.kt; on Windows it is flutter_window.cpp.
class Native {
  static const _channel = MethodChannel('chitragupta/native');

  /// From Windows: [quick] is Ctrl+Alt+N pressed in another program, [write]
  /// the same in this one, and [closeQuick] the small window being closed.
  static void listen({required VoidCallback shared, required VoidCallback quick, required VoidCallback write, required VoidCallback closeQuick}) =>
      _channel.setMethodCallHandler((call) async {
        switch (call.method) {
          case 'shared':
            shared();
          case 'quick':
            quick();
          case 'write':
            write();
          case 'closeQuick':
            closeQuick();
        }
      });

  /// Whether the app stays near the clock once closed, so that Ctrl+Alt+N
  /// works. False if another program holds that shortcut.
  static Future<bool> stayNearClock(bool on) async => await _ask<bool>('stay', on) ?? true;

  /// The small window has been drawn and can be seen.
  static Future<void> quickReady() async => _ask<void>('quickReady');

  /// Puts the window back where it was before the small one.
  static Future<void> quickDone() async => _ask<void>('quickDone');

  /// Brings the window forward, as when a reminder is clicked.
  static Future<void> showWindow() async => _ask<void>('show');

  /// The version installed: "1.4.0". Null where it is not known.
  static Future<String?> version() async => (await _ask<String>('version'))?.split('+').first;

  /// Hands a downloaded app to Android. "allow" means the person has first to
  /// let this app install others, on the page now open.
  static Future<String?> install(String path) => _ask<String>('install', path);

  static Future<List<Share>> takeShares() async {
    if (!isPhone) return [];
    final list = await _channel.invokeListMethod<Map>('takeShares') ?? [];
    return [
      for (final m in list)
        if (m['action'] case final String a)
          Share(action: a)
        else
          Share(text: '${m['text']}', subject: '${m['subject']}', paths: [...(m['paths'] as List).cast<String>()], failed: m['failed'] as int),
    ];
  }

  /// Whether a picture or file was copied. Android shows no notice for this.
  static Future<bool> hasPasted() async => await _ask<bool>('hasPasted') ?? false;

  /// The copied pictures and files, as paths. Pictures with no file of their
  /// own are saved in [dir].
  static Future<List<String>> pasted(String dir) async => [...?(await _ask<List>('pasted', dir))?.cast<String>()];

  static Future<bool> copyPhoto(String path) async => await _ask<bool>('copyPhoto', path) ?? false;

  /// Null on a system that has no such call.
  static Future<T?> _ask<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      return null;
    }
  }

  /// Ends when the web page in the view with this identifier crashes. Until
  /// then a crash would have closed the app.
  static Future<void> pageDied(int view) => _channel.invokeMethod<void>('pageDied', view);

  /// Waits while they are being filed without the app, so none is filed twice.
  static Future<List<QuickRecording>> takeRecordings() async {
    if (!isPhone) return [];
    final list = await _channel.invokeListMethod<Map>('takeRecordings') ?? [];
    return [
      for (final m in list)
        (
          path: '${m['path']}',
          at: m['at'] == null ? DateTime.now() : DateTime.fromMillisecondsSinceEpoch(m['at'] as int),
          length: m['ms'] == null ? null : Duration(milliseconds: m['ms'] as int),
        ),
    ];
  }

  /// The recording is in the vault: the waiting copy can go.
  static Future<void> filed(String path) => _channel.invokeMethod('filed', path);

  /// No more to file, so the background engine may end.
  static Future<void> filingDone() => _channel.invokeMethod('done');

  /// False while the widget is recording.
  static Future<bool> claimMicrophone() async => !isPhone || (await _channel.invokeMethod<bool>('claimMicrophone') ?? true);
  static Future<void> releaseMicrophone() async {
    if (isPhone) await _channel.invokeMethod('releaseMicrophone');
  }

  /// Asks the launcher to place the widget. False where it cannot.
  static Future<bool> addWidget() async => await _channel.invokeMethod<bool>('addWidget') ?? false;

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
