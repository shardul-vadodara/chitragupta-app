import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'sarvam.dart';

/// A file to fetch once. [size] and [sha256] are of the packed file.
typedef SpeechFile = ({String name, int size, String sha256});

/// Writes down a recording on this device, with TinyASR. The work is done by
/// the Rust library in native/speech; the languages are fetched when asked for.
class Speech extends ChangeNotifier {
  Speech({required this.dir, http.Client? client, String? library, bool? available, this.run = _run})
      : _http = client ?? http.Client(),
        _known = available,
        _library = library ?? (Platform.isWindows ? 'speech.dll' : 'libspeech.so');

  static Future<Speech> start() async {
    final home = (await getApplicationSupportDirectory()).path;
    // Android's own backup allows 25 MB, and would save nothing if this were in it.
    return Speech(dir: Platform.isAndroid ? p.join(p.dirname(home), 'no_backup', 'speech') : p.join(home, 'speech'));
  }

  /// One fixed state of the files, so that what was tried here is what comes.
  static const _from = 'https://raw.githubusercontent.com/dkaraush/tinyasr/1aeee83863b9fd795a8b994965d379735dfdab67/models/';
  static const _gu = (name: 'gu-bn-pa-si-or-as.tzf', size: 38290793, sha256: '5199fb8981ed019731d7baa1b078043607814b9c10ee76f0ef741a4583d9c83d');
  static const _hi = (name: 'hi-mr-ur.tzf', size: 31845599, sha256: '5f537351717b1770462a9d5b5c073e02a8f861b7610afcf517f7b7127cff3840');
  static const _en = (name: 'en.tzf', size: 35370459, sha256: '90099a89382206519d84202a902d818cac6779187932e2b1f4571c48ba314574');
  static const _bn = (name: 'bn.tzf', size: 35834382, sha256: 'acf676cdf33b97072f83224a5af7af105f1a4d86d7e448b6a4afc5d387cba791');
  static const _ta = (name: 'ta-te-kn-ml.tzf', size: 38749394, sha256: '650a602c38c3472f0edc7aed79419fa059dc1b8887dc2e49e2333503add04853');
  static const vad = (name: 'silero_vad.onnx', size: 1936861, sha256: '4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13');

  static const languages = <String, ({String label, SpeechFile file})>{
    'gu': (label: 'ગુજરાતી · Gujarati', file: _gu),
    'hi': (label: 'हिन्दी · Hindi', file: _hi),
    'en-US': (label: 'English', file: _en),
    'mr': (label: 'मराठी · Marathi', file: _hi),
    'bn': (label: 'বাংলা · Bengali', file: _bn),
    'ta': (label: 'தமிழ் · Tamil', file: _ta),
    'te': (label: 'తెలుగు · Telugu', file: _ta),
    'kn': (label: 'ಕನ್ನಡ · Kannada', file: _ta),
    'ml': (label: 'മലയാളം · Malayalam', file: _ta),
    'pa': (label: 'ਪੰਜਾਬੀ · Punjabi', file: _gu),
    'or': (label: 'ଓଡ଼ିଆ · Odia', file: _gu),
    'as': (label: 'অসমীয়া · Assamese', file: _gu),
    'ur': (label: 'اردو · Urdu', file: _hi),
    'si': (label: 'සිංහල · Sinhala', file: _gu),
  };

  final String dir, _library;
  final http.Client _http;
  final bool? _known;
  final String Function(String library, List<String> paths, String language, int threads) run;

  String? fetching; // the language on its way
  double progress = 0;

  /// Whether this build and device have the library at all.
  late final bool available = _known ?? () {
    try {
      return DynamicLibrary.open(_library).lookupFunction<Uint32 Function(), int Function()>('speech_version')() > 0;
    } catch (_) {
      return false;
    }
  }();

  /// Where [f] is kept, unpacked. A newer file has another name.
  @visibleForTesting
  File place(SpeechFile f) => File(p.join(dir, '${f.sha256.substring(0, 8)}-${f.name}'));

  bool has(String? language) {
    final l = languages[language];
    return l != null && place(l.file).existsSync() && place(vad).existsSync();
  }

  /// The languages ready to use. One file often holds several.
  List<String> get ready => [for (final l in languages.keys) if (has(l)) l];

  /// What is still to come for [language], in bytes.
  int toFetch(String language) => [for (final f in [vad, languages[language]!.file]) if (!place(f).existsSync()) f.size].fold(0, (a, b) => a + b);

  Future<void> fetch(String language) async {
    if (fetching != null) return;
    fetching = language;
    progress = 0;
    notifyListeners();
    try {
      await Directory(dir).create(recursive: true);
      final total = toFetch(language);
      var before = 0;
      for (final f in [vad, languages[language]!.file]) {
        if (place(f).existsSync()) continue;
        await _fetch(f, (got) {
          final now = (before + got) / total;
          if (now - progress < 0.01) return;
          progress = now;
          notifyListeners();
        });
        before += f.size;
      }
    } finally {
      fetching = null;
      notifyListeners();
    }
  }

  Future<void> _fetch(SpeechFile f, void Function(int) heard) async {
    final part = File(p.join(dir, '${f.name}.part')), open = File('${part.path}.open');
    IOSink? out;
    try {
      final answer = await _http.send(http.Request('GET', Uri.parse('$_from${f.name}.gz'))).timeout(const Duration(seconds: 30));
      if (answer.statusCode != 200) throw HttpException('GitHub answered ${answer.statusCode}');
      out = part.openWrite();
      var got = 0;
      await for (final piece in answer.stream.timeout(const Duration(minutes: 1))) {
        out.add(piece);
        got += piece.length;
        if (got > f.size) break;
        heard(got);
      }
      await out.close();
      out = null;
      if (got != f.size || '${await sha256.bind(part.openRead()).first}' != f.sha256) throw const HttpException('the file did not arrive whole. Try again');
      await part.openRead().transform(gzip.decoder).pipe(open.openWrite());
      await open.rename(place(f).path);
    } finally {
      await out?.close().then((_) {}, onError: (_) {});
      for (final x in [part, open]) {
        await x.delete().then((_) {}, onError: (_) {});
      }
    }
  }

  /// Takes the file of [language] off the device, and with it the others in it.
  Future<void> remove(String language) async {
    final f = place(languages[language]!.file);
    if (await f.exists()) await f.delete();
    notifyListeners();
  }

  Future<void> _turn = Future.value();

  /// One at a time: each wants all the fast cores, and some 170 MB. [heard]
  /// is told how far it is, 0 to 1, once its turn has come.
  Future<String> transcribe(String audio, String language, {void Function(double)? heard}) {
    final mine = _turn.then((_) => _transcribe(audio, language, heard));
    _turn = mine.then((_) {}, onError: (_) {});
    return mine;
  }

  Future<String> _transcribe(String audio, String language, void Function(double)? heard) async {
    if (!has(language)) throw TranscribeException('Download ${languages[language]?.label ?? 'a language'} in Settings first');
    final paths = [place(languages[language]!.file).path, place(vad).path, audio];
    // Phones have a few fast cores; more would wait for the slow ones.
    final threads = Platform.numberOfProcessors.clamp(1, 4);
    Timer? tick;
    if (heard != null && _known == null) {
      final done = DynamicLibrary.open(_library).lookupFunction<Float Function(), double Function()>('speech_progress');
      tick = Timer.periodic(const Duration(seconds: 1), (_) => heard(done()));
    }
    try {
      return await _apart(run, _library, paths, language, threads);
    } finally {
      tick?.cancel();
    }
  }

  /// By itself, so that only what it needs is sent along.
  static Future<String> _apart(String Function(String, List<String>, String, int) work, String library, List<String> paths, String language, int threads) =>
      Isolate.run(() => work(library, paths, language, threads));

  static String _run(String library, List<String> paths, String language, int threads) => using((mem) {
        final lib = DynamicLibrary.open(library);
        final go = lib.lookupFunction<Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, Uint32, Pointer<Pointer<Utf8>>),
            int Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, int, Pointer<Pointer<Utf8>>)>('speech_run');
        final free = lib.lookupFunction<Void Function(Pointer<Utf8>), void Function(Pointer<Utf8>)>('speech_free');
        Pointer<Utf8> c(String s) => s.toNativeUtf8(allocator: mem);
        final out = mem<Pointer<Utf8>>();
        final code = go(c(paths[0]), c(paths[1]), c(paths[2]), c(language), threads, out);
        final text = out.value.toDartString();
        free(out.value);
        if (code != 0) throw TranscribeException(text);
        return text.trim();
      });
}
