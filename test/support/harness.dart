import 'dart:io';

import 'package:chitragupta/core/reminder_plan.dart';
import 'package:chitragupta/data/store.dart';
import 'package:chitragupta/services/clipper.dart';
import 'package:chitragupta/services/reminders.dart';
import 'package:chitragupta/services/sarvam.dart';
import 'package:chitragupta/services/settings.dart';
import 'package:chitragupta/services/speech.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeNotifier extends Notifier {
  List<PendingReminder> wanted = [];
  @override
  Future<bool> askPermission() async => true;
  @override
  Future<void> sync(List<PendingReminder> w) async => wanted = w;
  @override
  Future<void> showRecording() async {}
  @override
  Future<void> hideRecording() async {}
  @override
  Future<String?> launchedFrom() async => null;
}

/// A store over a real vault in a temporary folder.
class Harness {
  Harness._(this.dir, this.store, this.notifier);
  final Directory dir;
  final Store store;
  final FakeNotifier notifier;

  static Future<Harness> start({String key = '', Future<http.Response> Function(http.Request)? web, void Function(Directory)? seed, Speech Function(Directory)? speech}) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({'sarvam_key': key});
    final dir = Directory.systemTemp.createTempSync('vault');
    seed?.call(dir);
    final client = MockClient(web ?? (_) async => http.Response('', 404));
    final n = FakeNotifier();
    final store = Store(
        settings: await Settings.load(),
        notifier: n,
        clipper: Clipper(client: client, tempDir: '${dir.path}/.cache'),
        sarvam: (s) => Sarvam(apiKey: s.sarvamKey, client: client, poll: Duration.zero),
        speech: speech?.call(dir));
    await store.open(dir.path);
    return Harness._(dir, store, n);
  }

  /// A device that can write down Gujarati.
  static Speech Function(Directory) hears({bool ready = true}) => (d) {
        final s = Speech(dir: '${d.path}/.speech', available: true, run: _hear);
        if (ready) {
          for (final f in [Speech.vad, Speech.languages['gu']!.file]) {
            s.place(f).createSync(recursive: true);
          }
        }
        return s;
      };
  static String _hear(String library, List<String> paths, String language, int threads) {
    if (File(paths.last).lengthSync() == 1) throw TranscribeException('This kind of recording cannot be read on this device');
    return 'સાંભળ્યું ($language)';
  }

  File file(String name, [List<int> bytes = const [1, 2, 3]]) => File('${dir.path}/.in/$name')
    ..createSync(recursive: true)
    ..writeAsBytesSync(bytes);

  void end() {
    store.dispose();
    dir.deleteSync(recursive: true);
  }
}

/// A one-pixel PNG, padded: the clipper ignores tracking pixels by size.
final png = [
  ...[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0x0D, 0x49, 0x48, 0x44, 0x52, 0, 0, 0, 1, 0, 0, 0, 1, 8, 6, 0, 0, 0, 0x1F, 0x15, 0xC4, 0x89], //
  ...[0, 0, 0, 0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0xF8, 0xCF, 0xC0, 0xF0, 0x1F, 0, 5, 0, 1, 0xFF, 0x56, 0xC7, 0x2F, 0x0D, 0, 0, 0, 0, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82],
  ...List.filled(300, 0),
];
