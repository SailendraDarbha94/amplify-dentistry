import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:meta/meta.dart';

/// How microphone audio is cut into clips. The defaults suit a dentist
/// dictating in a surgery: a clip ends at a pause, never runs past what the
/// speech service takes in one request, and listening stops by itself when
/// nobody is speaking.
@immutable
class SegmenterConfig {
  /// Creates a configuration.
  const SegmenterConfig({
    this.sampleRate = 16000,
    this.frame = const Duration(milliseconds: 20),
    this.pause = const Duration(milliseconds: 900),
    this.minSpeech = const Duration(milliseconds: 100),
    this.softMax = const Duration(seconds: 18),
    this.softPause = const Duration(milliseconds: 240),
    this.hardMax = const Duration(seconds: 25),
    this.padding = const Duration(milliseconds: 400),
    this.idleAfterSpeech = const Duration(seconds: 5),
    this.idleBeforeSpeech = const Duration(seconds: 15),
    this.minLevel = 300,
    this.speechRatio = 2,
    this.floorWindow = const Duration(seconds: 3),
  });

  /// Samples per second of the 16-bit mono input.
  final int sampleRate;

  /// Length of the slices the level is measured over.
  final Duration frame;

  /// Silence that ends a clip.
  final Duration pause;

  /// Speech a clip must hold to be kept; shorter bursts are clicks. Short
  /// enough that a spoken "no" always passes.
  final Duration minSpeech;

  /// Past this length a clip ends at the next short gap ([softPause]).
  final Duration softMax;

  /// The short gap that ends a clip longer than [softMax].
  final Duration softPause;

  /// A clip is cut here even mid-word (the speech service takes 30 s).
  final Duration hardMax;

  /// Silence kept before the first and after the last speech of a clip, so
  /// word edges are not clipped.
  final Duration padding;

  /// Silence after speech that means the dentist has finished.
  final Duration idleAfterSpeech;

  /// Silence with no speech at all after which listening gives up.
  final Duration idleBeforeSpeech;

  /// Lowest level (RMS of 16-bit samples) that can count as speech.
  final double minLevel;

  /// How far above the room's noise a slice must be to count as speech.
  final double speechRatio;

  /// How far back the room's noise level is measured (the quietest slice in
  /// this window), so steady noise such as suction is not taken for speech.
  final Duration floorWindow;

  int _frames(Duration d) =>
      math.max(1, d.inMicroseconds ~/ frame.inMicroseconds);
}

/// Something the segmenter reports while audio is fed in.
@immutable
sealed class SegmenterEvent {
  const SegmenterEvent();
}

/// A clip of speech ready to be transcribed.
final class SpeechSegment extends SegmenterEvent {
  /// Creates a segment.
  const SpeechSegment({
    required this.pcm,
    required this.duration,
    this.hardCut = false,
  });

  /// 16-bit little-endian mono samples.
  final Uint8List pcm;

  /// Length of [pcm].
  final Duration duration;

  /// The clip reached the length limit and was cut without a pause.
  final bool hardCut;
}

/// Nobody has spoken for a while: listening should stop.
final class SilenceTimeout extends SegmenterEvent {
  /// Creates the event.
  const SilenceTimeout({required this.heardSpeech});

  /// Whether anything was said since listening started.
  final bool heardSpeech;
}

/// Cuts a stream of 16-bit mono PCM into clips at pauses. Audio is left out
/// only where the level stays at the room's noise: a clip is discarded when
/// it holds less than [SegmenterConfig.minSpeech] of sound above that noise,
/// and silence beyond the padding is trimmed from its ends. Speech quieter
/// than [SegmenterConfig.speechRatio] times the noise is therefore lost;
/// the thresholds were set on synthetic signals and need a trial on
/// recordings from a working surgery.
class UtteranceSegmenter {
  /// Creates a segmenter.
  UtteranceSegmenter([this.config = const SegmenterConfig()])
    : _frameBytes =
          config.sampleRate * config.frame.inMicroseconds ~/ 1000000 * 2;

  /// The configuration.
  final SegmenterConfig config;

  final int _frameBytes;
  Uint8List _carry = Uint8List(0);

  final List<Uint8List> _segment = [];
  final Queue<Uint8List> _preRoll = Queue<Uint8List>();
  int _speechFrames = 0;
  int _trailingSilent = 0;

  int _silentRun = 0;
  bool _heardSpeech = false;
  bool _timedOut = false;

  final Queue<double> _recentLevels = Queue<double>();
  double _level = 0;

  /// Loudness of the latest slice, 0 (silent) to 1 (full scale), for a
  /// microphone meter.
  double get level => _level;

  /// Whether a clip with speech is being collected.
  bool get inSpeech => _speechFrames > 0;

  /// Feeds microphone bytes (any chunk size) and returns what they
  /// completed, in order.
  List<SegmenterEvent> add(Uint8List bytes) {
    final events = <SegmenterEvent>[];
    final Uint8List data;
    if (_carry.isEmpty) {
      data = bytes;
    } else {
      data = Uint8List(_carry.length + bytes.length)
        ..setRange(0, _carry.length, _carry)
        ..setRange(_carry.length, _carry.length + bytes.length, bytes);
    }
    var offset = 0;
    while (data.length - offset >= _frameBytes) {
      _onFrame(
        Uint8List.fromList(
          Uint8List.sublistView(data, offset, offset + _frameBytes),
        ),
        events,
      );
      offset += _frameBytes;
    }
    _carry = Uint8List.fromList(Uint8List.sublistView(data, offset));
    return events;
  }

  /// Ends the clip in progress (the microphone was stopped). Null when it
  /// holds no speech.
  SpeechSegment? flush() {
    _carry = Uint8List(0);
    final keep = _speechFrames >= config._frames(config.minSpeech);
    final segment = keep ? _take(hardCut: false) : null;
    _resetSegment();
    return segment;
  }

  /// Starts a new listening run: the silence clock starts again. The
  /// measured room noise is kept.
  void resume() {
    _silentRun = 0;
    _heardSpeech = false;
    _timedOut = false;
  }

  void _onFrame(Uint8List frame, List<SegmenterEvent> events) {
    final rms = _rms(frame);
    final threshold = math.max(
      config.minLevel,
      _noiseFloor(rms) * config.speechRatio,
    );
    _level = _meter(rms);
    if (rms >= threshold) {
      _silentRun = 0;
      _heardSpeech = true;
      _timedOut = false;
      if (_speechFrames == 0) {
        _segment.addAll(_preRoll);
        _preRoll.clear();
      }
      _segment.add(frame);
      _speechFrames++;
      _trailingSilent = 0;
    } else {
      _silentRun++;
      if (_speechFrames == 0) {
        _preRoll.add(frame);
        if (_preRoll.length > config._frames(config.padding)) {
          _preRoll.removeFirst();
        }
      } else {
        _segment.add(frame);
        _trailingSilent++;
        final paused = _trailingSilent >= config._frames(config.pause);
        final longEnough =
            _segment.length >= config._frames(config.softMax) &&
            _trailingSilent >= config._frames(config.softPause);
        if (paused && _speechFrames < config._frames(config.minSpeech)) {
          _resetSegment(); // a click, not speech
        } else if (paused || longEnough) {
          events.add(_take(hardCut: false));
          _resetSegment();
        }
      }
      final limit = config._frames(
        _heardSpeech ? config.idleAfterSpeech : config.idleBeforeSpeech,
      );
      if (!_timedOut && _silentRun >= limit) {
        _timedOut = true;
        events.add(SilenceTimeout(heardSpeech: _heardSpeech));
      }
    }
    if (_segment.length >= config._frames(config.hardMax)) {
      events.add(_take(hardCut: true));
      _resetSegment();
    }
  }

  SpeechSegment _take({required bool hardCut}) {
    final extra = _trailingSilent - config._frames(config.padding);
    final count = _segment.length - math.max<int>(0, extra);
    final pcm = Uint8List(count * _frameBytes);
    for (var i = 0; i < count; i++) {
      pcm.setRange(i * _frameBytes, (i + 1) * _frameBytes, _segment[i]);
    }
    return SpeechSegment(
      pcm: pcm,
      duration: config.frame * count,
      hardCut: hardCut,
    );
  }

  void _resetSegment() {
    _segment.clear();
    _preRoll.clear();
    _speechFrames = 0;
    _trailingSilent = 0;
  }

  /// The quietest slice of the last [SegmenterConfig.floorWindow]: speech
  /// dips to the room's noise between words, steady noise never does. Zero
  /// until a full window has been heard, so the first words are judged
  /// against [SegmenterConfig.minLevel] alone.
  double _noiseFloor(double rms) {
    final window = config._frames(config.floorWindow);
    _recentLevels.add(rms);
    if (_recentLevels.length <= window) return 0;
    _recentLevels.removeFirst();
    return _recentLevels.reduce(math.min);
  }

  static double _rms(Uint8List frame) {
    final samples = ByteData.sublistView(frame);
    final count = frame.length ~/ 2;
    if (count == 0) return 0;
    var sum = 0.0;
    for (var i = 0; i < count; i++) {
      final s = samples.getInt16(i * 2, Endian.little);
      sum += s * s;
    }
    return math.sqrt(sum / count);
  }

  /// Maps a level to 0..1 over a 60 dB range below full scale.
  static double _meter(double rms) {
    if (rms <= 1) return 0;
    final db = 20 * math.log(rms / 32768) / math.ln10;
    return ((db + 60) / 60).clamp(0.0, 1.0);
  }
}
