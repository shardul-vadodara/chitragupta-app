import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../core/suggest.dart';

class TranscribeException implements Exception {
  TranscribeException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Speech to text with Sarvam AI (https://docs.sarvam.ai). Up to 30 seconds
/// goes to the direct endpoint; longer or unknown lengths run as a batch job.
class Sarvam {
  Sarvam({required this.apiKey, this.language = 'unknown', http.Client? client, this.poll = const Duration(seconds: 5)})
      : _http = client ?? http.Client();

  static const model = 'saaras:v4';
  static const _base = 'https://api.sarvam.ai';
  final String apiKey;
  final String language; // 'unknown' detects it
  final http.Client _http;
  final Duration poll;

  static const languages = {
    'unknown': 'Detect automatically',
    'gu-IN': 'ગુજરાતી · Gujarati',
    'hi-IN': 'हिन्दी · Hindi',
    'en-IN': 'English',
    'mr-IN': 'मराठी · Marathi',
    'sa-IN': 'संस्कृतम् · Sanskrit',
    'bn-IN': 'বাংলা · Bengali',
    'ta-IN': 'தமிழ் · Tamil',
    'te-IN': 'తెలుగు · Telugu',
    'kn-IN': 'ಕನ್ನಡ · Kannada',
    'ml-IN': 'മലയാളം · Malayalam',
    'pa-IN': 'ਪੰਜਾਬੀ · Punjabi',
    'od-IN': 'ଓଡ଼ିଆ · Odia',
  };

  static String mime(String path) => switch (p.extension(path).toLowerCase()) {
        '.m4a' || '.mp4' || '.m4v' || '.mov' => 'audio/mp4',
        '.mp3' => 'audio/mpeg',
        '.ogg' || '.opus' || '.oga' => 'audio/ogg',
        '.wav' => 'audio/wav',
        '.aac' => 'audio/aac',
        '.flac' => 'audio/flac',
        '.amr' => 'audio/amr',
        '.webm' => 'audio/webm',
        _ => 'application/octet-stream',
      };

  Map<String, String> get _auth => {'api-subscription-key': apiKey};

  Future<String> transcribe(File audio, {Duration? length}) async {
    return _guarded(() => length != null && length.inSeconds < 29 ? _direct(audio) : _batch(audio));
  }

  Future<T> _guarded<T>(Future<T> Function() f) async {
    if (apiKey.isEmpty) throw TranscribeException('Add your Sarvam API key in Settings');
    try {
      return await f();
    } on SocketException {
      throw TranscribeException('No connection to Sarvam');
    } on http.ClientException {
      throw TranscribeException('No connection to Sarvam');
    } on TimeoutLike catch (_) {
      throw TranscribeException('Sarvam took too long to answer');
    }
  }

  static const chatModel = 'sarvam-105b';

  /// The tasks spoken of in [text], which was said at [said].
  Future<List<Suggestion>> tasksIn(String text, {required DateTime said, required DateTime now}) => _guarded(() async {
        Future<http.Response> ask({required bool strict}) => _http
            .post(Uri.parse('$_base/v1/chat/completions'),
                headers: {..._auth, 'Content-Type': 'application/json'},
                body: jsonEncode({
                  'model': chatModel,
                  'messages': [
                    {'role': 'system', 'content': suggestionPrompt(said)},
                    {'role': 'user', 'content': text.length > 24000 ? text.substring(0, 24000) : text},
                  ],
                  'temperature': 0.1,
                  // Thinking is paid for and counts towards the limit; this needs none.
                  'max_tokens': strict ? 2048 : 8192,
                  if (strict) 'reasoning_effort': 'none',
                  if (strict)
                    'response_format': {
                      'type': 'json_schema',
                      'json_schema': {'name': 'tasks', 'strict': true, 'schema': suggestionSchema},
                    },
                }))
            .timeout(const Duration(minutes: 2), onTimeout: _late);
        var r = await ask(strict: true);
        // A model without these options is asked again plainly.
        if (r.statusCode == 400 || r.statusCode == 422) r = await ask(strict: false);
        final choice = (_json(r)['choices'] as List?)?.firstOrNull;
        final message = choice is Map ? choice['message'] : null;
        try {
          return parseSuggestions(message is Map ? '${message['content']}' : '', now);
        } on FormatException {
          throw TranscribeException('Sarvam sent an answer that could not be read');
        }
      });

  Map<String, dynamic> _json(http.Response r) {
    Object? j;
    try {
      j = jsonDecode(utf8.decode(r.bodyBytes));
    } on FormatException {
      j = null;
    }
    if (r.statusCode >= 300) {
      final e = j is Map ? j['error'] : null;
      final detail = e is Map ? e['message'] : null;
      throw TranscribeException(switch (r.statusCode) {
        401 || 403 => 'Sarvam did not accept the API key',
        402 => 'Your Sarvam account is out of credits',
        429 => 'Sarvam is limiting requests or credits have run out. Try again later',
        _ => 'Sarvam: ${detail ?? 'error ${r.statusCode}'}',
      });
    }
    if (j is! Map<String, dynamic>) throw TranscribeException('Sarvam sent an answer that could not be read');
    return j;
  }

  Future<String> _direct(File audio) async {
    final type = mime(audio.path).split('/');
    final req = http.MultipartRequest('POST', Uri.parse('$_base/speech-to-text'))
      ..headers.addAll(_auth)
      ..fields.addAll({'model': model, 'mode': 'transcribe', 'language_code': language})
      ..files.add(http.MultipartFile.fromBytes('file', await audio.readAsBytes(),
          filename: 'note${p.extension(audio.path)}', contentType: http.MediaType(type[0], type[1])));
    final r = await http.Response.fromStream(await _http.send(req).timeout(const Duration(minutes: 3), onTimeout: _late));
    return '${_json(r)['transcript'] ?? ''}'.trim();
  }

  Never _late() => throw TimeoutLike();

  Future<Map<String, dynamic>> _post(String path, Object body) async => _json(await _http
      .post(Uri.parse('$_base/speech-to-text/job/v1$path'), headers: {..._auth, 'Content-Type': 'application/json'}, body: jsonEncode(body))
      .timeout(const Duration(minutes: 2), onTimeout: _late));

  Future<String> _batch(File audio) async {
    final job = await _post('', {
      'job_parameters': {'model': model, 'mode': 'transcribe', 'language_code': language},
    });
    final id = '${job['job_id']}', name = 'note${p.extension(audio.path).toLowerCase()}';
    final upload = await _post('/upload-files', {'job_id': id, 'files': [name]});
    final target = ((upload['upload_urls'] as Map?)?[name] as Map?)?['file_url'];
    if (target == null) throw TranscribeException('Sarvam gave no place to upload the recording');
    final put = await _http
        .put(Uri.parse('$target'),
            headers: {'x-ms-blob-type': 'BlockBlob', 'Content-Type': mime(audio.path)}, body: await audio.readAsBytes())
        .timeout(const Duration(minutes: 10), onTimeout: _late);
    if (put.statusCode >= 300) throw TranscribeException('Uploading the recording failed (${put.statusCode})');
    await _post('/$id/start', {});

    final stopAt = DateTime.now().add(const Duration(minutes: 30));
    Map<String, dynamic> status;
    while (true) {
      await Future<void>.delayed(poll);
      status = _json(await _http
          .get(Uri.parse('$_base/speech-to-text/job/v1/$id/status'), headers: _auth)
          .timeout(const Duration(minutes: 1), onTimeout: _late));
      final state = status['job_state'];
      if (state == 'Failed') throw TranscribeException('Sarvam: ${status['error_message'] ?? 'transcription failed'}');
      if (state == 'Completed' || state == 'PartiallyCompleted') break;
      if (DateTime.now().isAfter(stopAt)) throw TimeoutLike();
    }
    final details = [for (final d in status['job_details'] as List? ?? []) d as Map];
    final outputs = [for (final d in details) for (final o in d['outputs'] as List? ?? []) '${(o as Map)['file_name']}'];
    if (outputs.isEmpty) {
      throw TranscribeException('Sarvam: ${details.firstOrNull?['error_message'] ?? 'no transcript was produced'}');
    }
    final urls = (await _post('/download-files', {'job_id': id, 'files': outputs}))['download_urls'] as Map? ?? {};
    final texts = <String>[];
    for (final o in outputs) {
      final url = (urls[o] as Map?)?['file_url'];
      if (url == null) continue;
      final j = _json(await _http.get(Uri.parse('$url')).timeout(const Duration(minutes: 2), onTimeout: _late));
      texts.add('${j['transcript'] ?? ''}'.trim());
    }
    return texts.where((t) => t.isNotEmpty).join('\n\n');
  }
}

class TimeoutLike implements Exception {}
