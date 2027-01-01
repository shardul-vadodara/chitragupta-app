import 'dart:async';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'native.dart';
import 'reminders.dart';

/// Asks for the microphone if need be. The recorder asks, not permission_handler,
/// which never answers when Android cancels the question.
Future<bool> microphoneAllowed() async {
  final rec = AudioRecorder();
  try {
    return await rec.hasPermission();
  } finally {
    await rec.dispose();
  }
}

/// One recording at a time, for the whole app.
class RecorderModel extends ChangeNotifier {
  RecorderModel(this._notifier);
  final Notifier _notifier;
  AudioRecorder? _rec;
  final _watch = Stopwatch();
  Timer? _tick;
  StreamSubscription<Amplitude>? _amp;

  /// The note a recording is for, by stem. Null for one that makes its own.
  String? into;

  bool active = false;
  bool paused = false;
  final levels = <double>[]; // 0 to 1, latest last
  Duration get elapsed => _watch.elapsed;

  /// Null when it started; otherwise why it did not, in words to show.
  Future<String?> start({String? into}) async {
    if (active) return null;
    final rec = _rec ??= AudioRecorder();
    try {
      if (!await rec.hasPermission()) return 'Allow the microphone to record voice notes';
      if (!await Native.claimMicrophone()) return 'Stop the widget’s recording first';
      final dir = await getTemporaryDirectory();
      final base = p.join(dir.path, 'rec_${DateTime.now().millisecondsSinceEpoch}');
      if (isPhone) {
        // Without the notification Android silences the microphone when the screen goes off.
        try {
          await _notifier.showRecording();
        } catch (e) {
          debugPrint('Recording service: $e');
        }
      }
      try {
        await rec.start(RecordConfig(numChannels: 1, bitRate: isPhone ? 64000 : 96000), path: '$base.m4a');
      } catch (_) {
        if (isPhone) rethrow;
        // Windows editions without the media features have no AAC encoder.
        await rec.start(const RecordConfig(encoder: AudioEncoder.wav, numChannels: 1), path: '$base.wav');
      }
    } catch (e) {
      await _hide();
      return 'Recording could not start: $e';
    }
    active = true;
    this.into = into;
    paused = false;
    levels.clear();
    _watch
      ..reset()
      ..start();
    _amp = rec.onAmplitudeChanged(const Duration(milliseconds: 100)).listen((a) {
      if (paused) return;
      levels.add(((a.current + 50) / 50).clamp(0.04, 1));
      if (levels.length > 60) levels.removeAt(0);
      notifyListeners();
    });
    _tick = Timer.periodic(const Duration(milliseconds: 500), (_) => notifyListeners());
    notifyListeners();
    return null;
  }

  Future<void> togglePause() async {
    if (!active) return;
    paused ? await _rec!.resume() : await _rec!.pause();
    paused = !paused;
    paused ? _watch.stop() : _watch.start();
    notifyListeners();
  }

  Future<(String, Duration)?> stop() async {
    if (!active) return null;
    final path = await _rec!.stop();
    final length = _watch.elapsed;
    await _end();
    return path == null || !await File(path).exists() ? null : (path, length);
  }

  Future<void> discard() async {
    if (!active) return;
    await _rec!.cancel();
    await _end();
  }

  Future<void> _hide() async {
    try {
      await Native.releaseMicrophone();
      if (isPhone) await _notifier.hideRecording();
    } catch (_) {}
  }

  Future<void> _end() async {
    active = paused = false;
    into = null;
    _watch.stop();
    _tick?.cancel();
    await _amp?.cancel();
    await _hide();
    notifyListeners();
  }
}

/// One thing playing at a time, for the whole app.
class PlayerModel extends ChangeNotifier {
  AudioPlayer? _player;
  String? path;
  bool playing = false;
  Duration position = Duration.zero;
  Duration total = Duration.zero;
  double speed = 1;

  AudioPlayer _make() {
    final a = AudioPlayer();
    a.onPositionChanged.listen((d) {
      position = d;
      notifyListeners();
    });
    a.onDurationChanged.listen((d) {
      total = d;
      notifyListeners();
    });
    a.onPlayerComplete.listen((_) {
      playing = false;
      position = Duration.zero;
      notifyListeners();
    });
    return a;
  }

  Future<void> toggle(String file) async {
    final a = _player ??= _make();
    if (path == file && playing) {
      playing = false;
      notifyListeners();
      return a.pause();
    }
    final resume = path == file && position > Duration.zero;
    if (!resume) position = total = Duration.zero;
    path = file;
    playing = true;
    notifyListeners();
    try {
      resume ? await a.resume() : await a.play(DeviceFileSource(file));
      await a.setPlaybackRate(speed);
    } catch (e) {
      playing = false;
      notifyListeners();
      rethrow;
    }
  }

  Future<void> seek(Duration d) async {
    position = d;
    notifyListeners();
    await _player?.seek(d);
  }

  Future<void> cycleSpeed() async {
    speed = switch (speed) { 1 => 1.5, 1.5 => 2, _ => 1 };
    notifyListeners();
    if (playing) await _player?.setPlaybackRate(speed);
  }

  Future<void> stop() async {
    if (path == null) return;
    path = null;
    playing = false;
    position = Duration.zero;
    notifyListeners();
    await _player?.stop();
  }
}
