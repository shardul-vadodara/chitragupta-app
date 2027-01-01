import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'native.dart';
import 'settings.dart';

typedef Release = ({String version, String page, String url, int size, String sha256});

/// True when [a] is a later version than [b]: 1.10.0 is later than 1.9.2.
bool isNewer(String a, String b) {
  List<int> parts(String s) => [for (final x in s.split('+').first.split('.')) int.tryParse(x) ?? 0];
  final x = parts(a), y = parts(b);
  for (var i = 0; i < 3; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d > 0;
  }
  return false;
}

/// Looks for a newer release on GitHub, downloads it, and has the system
/// install it. Only the page of releases is asked for; nothing is sent.
class Updater extends ChangeNotifier {
  Updater({required this.settings, required this.tempDir, http.Client? client, this.installed, bool? phone})
      : _http = client ?? http.Client(),
        _phone = phone ?? Platform.isAndroid;

  static const page = 'https://github.com/shardul-vadodara/chitragupta-app/releases/latest';
  static const _latest = 'https://api.github.com/repos/shardul-vadodara/chitragupta-app/releases/latest';
  static const _downloads = 'https://github.com/shardul-vadodara/chitragupta-app/releases/download/';

  final Settings settings;
  final String tempDir;
  final http.Client _http;
  final bool _phone;
  String? installed; // the version running

  Release? found; // newer than the one running
  double? progress; // while downloading, 0 to 1
  String? _file;

  /// Downloaded, and waiting for Install.
  bool get ready => _file != null;

  /// Once a day, quietly: having no connection is no news. One already known
  /// of is looked up again each time the app starts, as its checksum is needed.
  Future<void> daily() async {
    if (_file == null && progress == null) {
      // What the last update was unpacked from.
      await Directory(p.join(tempDir, 'update')).delete(recursive: true).then((_) {}, onError: (_) {});
    }
    final last = settings.updatesChecked, now = DateTime.now();
    if (!settings.checkUpdates) return;
    try {
      installed ??= await Native.version();
      final known = found == null && settings.newest != null && installed != null && isNewer(settings.newest!, installed!);
      if (!known && last != null && now.difference(last).inHours.abs() < 24) return;
      await check();
    } catch (e) {
      debugPrint('Update: $e');
    }
  }

  /// The newer release, or null when this is the latest.
  Future<Release?> check() async {
    installed ??= await Native.version();
    final now = installed;
    if (now == null) return null;
    final r = await _http.get(Uri.parse(_latest), headers: {'Accept': 'application/vnd.github+json'}).timeout(const Duration(seconds: 30));
    if (r.statusCode != 200) throw HttpException('GitHub answered ${r.statusCode}');
    settings.updatesChecked = DateTime.now();
    final fresh = read(jsonDecode(utf8.decode(r.bodyBytes)) as Map, phone: _phone);
    if (progress != null) return found;
    final newer = fresh != null && isNewer(fresh.version, now) ? fresh : null;
    if (newer?.sha256 != found?.sha256) _file = null;
    found = newer;
    settings.newest = newer?.version;
    notifyListeners();
    return found;
  }

  /// Null until the build has added its files: they come some minutes after
  /// the release. One without a checksum is not taken.
  static Release? read(Map j, {required bool phone}) {
    final tag = RegExp(r'^v(\d+\.\d+\.\d+)$').firstMatch('${j['tag_name']}');
    if (tag == null) return null;
    final name = phone ? 'chitragupta-android.apk' : 'chitragupta-windows.zip';
    for (final a in j['assets'] as List? ?? const []) {
      if (a is! Map || a['name'] != name) continue;
      final sum = RegExp(r'^sha256:([0-9a-f]{64})$').firstMatch('${a['digest']}')?[1], url = '${a['browser_download_url']}', size = a['size'];
      if (sum == null || size is! int || !url.startsWith(_downloads)) return null;
      return (version: tag[1]!, page: page, url: url, size: size, sha256: sum);
    }
    return null;
  }

  Future<void> download() async {
    final r = found;
    if (r == null || progress != null || _file != null) return;
    progress = 0;
    notifyListeners();
    final dir = Directory(p.join(tempDir, 'update')), file = File(p.join(dir.path, 'chitragupta-${r.version}${p.extension(r.url)}'));
    IOSink? out;
    try {
      if (await dir.exists()) await dir.delete(recursive: true);
      await dir.create(recursive: true);
      final answer = await _http.send(http.Request('GET', Uri.parse(r.url))).timeout(const Duration(seconds: 30));
      if (answer.statusCode != 200) throw HttpException('GitHub answered ${answer.statusCode}');
      out = file.openWrite();
      var got = 0, shown = 0;
      await for (final part in answer.stream.timeout(const Duration(minutes: 1))) {
        out.add(part);
        got += part.length;
        if (got > r.size) break;
        if (got - shown > r.size / 100) {
          shown = got;
          progress = got / r.size;
          notifyListeners();
        }
      }
      await out.close();
      out = null;
      final sum = got == r.size ? '${await sha256.bind(file.openRead()).first}' : '';
      if (sum != r.sha256) throw const HttpException('the file did not arrive whole. Try again');
      _file = file.path;
    } finally {
      await out?.close().then((_) {}, onError: (_) {});
      progress = null;
      notifyListeners();
    }
  }

  /// Android asks before it installs. Windows puts the new files in place once
  /// this app has closed, and opens it again. Returns what to tell the person.
  Future<String?> install() async {
    final file = _file;
    if (file == null) return null;
    if (_phone) {
      return switch (await Native.install(file)) {
        'allow' => 'Allow Chitragupta to install apps, then come back and tap Install',
        'ok' => null,
        _ => 'Android could not open the update',
      };
    }
    final home = p.dirname(Platform.resolvedExecutable), fresh = Directory(p.join(p.dirname(file), 'new'));
    final probe = File(p.join(home, '.update-check'));
    try {
      await probe.writeAsString('');
      await probe.delete();
    } on FileSystemException {
      return 'Windows does not let the app change its folder. Move it out of there, or unzip the new version by hand';
    }
    if (await fresh.exists()) await fresh.delete(recursive: true);
    await fresh.create();
    // Windows has tar since 2018, and it opens zip files.
    final tar = p.join(Platform.environment['SystemRoot'] ?? r'C:\Windows', 'System32', 'tar.exe');
    final done = await Process.run(tar, ['-xf', file, '-C', fresh.path]);
    final exe = p.join(fresh.path, 'chitragupta.exe');
    if (done.exitCode != 0 || !await File(exe).exists()) return 'The update could not be unpacked';
    await Process.start(exe, ['--replace', '$pid', home], mode: ProcessStartMode.detached);
    exit(0);
  }
}
