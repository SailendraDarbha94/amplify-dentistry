import 'dart:typed_data';

import 'package:record/record.dart';

/// The phone's microphone as dantAI uses it: 16 kHz mono 16-bit PCM,
/// streamed while the dentist dictates. Tests supply a fake.
abstract class Microphone {
  /// Whether the app may record, asking the user the first time.
  Future<bool> requestPermission();

  /// Starts recording and returns the audio as it arrives.
  Future<Stream<Uint8List>> start();

  /// Stops recording.
  Future<void> stop();

  /// Releases the recorder.
  Future<void> dispose();
}

/// [Microphone] over the `record` plugin. Echo cancellation and noise
/// suppression are left on: the room has suction and handpieces running.
/// Nothing is written to a file.
class RecordMicrophone implements Microphone {
  /// Creates the microphone.
  RecordMicrophone();

  AudioRecorder? _recorder;

  AudioRecorder get _active => _recorder ??= AudioRecorder();

  @override
  Future<bool> requestPermission() => _active.hasPermission();

  @override
  Future<Stream<Uint8List>> start() => _active.startStream(
    const RecordConfig(
      encoder: AudioEncoder.pcm16bits,
      sampleRate: 16000,
      numChannels: 1,
      echoCancel: true,
      noiseSuppress: true,
    ),
  );

  @override
  Future<void> stop() async {
    await _recorder?.stop();
  }

  @override
  Future<void> dispose() async {
    final recorder = _recorder;
    _recorder = null;
    await recorder?.dispose();
  }
}
