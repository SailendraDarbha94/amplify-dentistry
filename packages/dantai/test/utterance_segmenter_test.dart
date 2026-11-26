import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ampdent_dantai/ampdent_dantai.dart';
import 'package:test/test.dart';

const int _rate = 16000;

/// Builds 16-bit mono PCM from stretches of tone (speech stand-in) and
/// low-level noise (room stand-in).
class _Audio {
  final BytesBuilder _bytes = BytesBuilder();
  int _seed = 12345;
  int _sample = 0;

  int _noise(int amplitude) {
    _seed = (_seed * 1103515245 + 12345) & 0x7fffffff;
    return (_seed % (2 * amplitude + 1)) - amplitude;
  }

  void _add(int ms, int Function() next) {
    final data = ByteData(_rate * ms ~/ 1000 * 2);
    for (var i = 0; i < data.lengthInBytes ~/ 2; i++) {
      data.setInt16(i * 2, next().clamp(-32768, 32767), Endian.little);
    }
    _bytes.add(data.buffer.asUint8List());
  }

  /// Speech: syllables of a 300 Hz tone of [amplitude] (220 ms on, 60 ms
  /// off) over room noise of [room]. Like speech and unlike a steady
  /// noise, it dips to the room's level between sounds.
  void speech(int ms, {int amplitude = 8000, int room = 40}) {
    var position = 0;
    _add(ms, () {
      final voiced = (position++ * 1000 ~/ _rate) % 280 < 220;
      final v = amplitude * math.sin(2 * math.pi * 300 * _sample++ / _rate);
      return (voiced ? v.round() : 0) + _noise(room);
    });
  }

  /// Room noise only.
  void quiet(int ms, {int room = 40}) => _add(ms, () => _noise(room));

  Uint8List take() => _bytes.toBytes();
}

List<SegmenterEvent> _run(Uint8List pcm, {int chunk = 3200}) {
  final segmenter = UtteranceSegmenter();
  final events = <SegmenterEvent>[];
  for (var i = 0; i < pcm.length; i += chunk) {
    events.addAll(
      segmenter.add(
        Uint8List.sublistView(pcm, i, math.min(pcm.length, i + chunk)),
      ),
    );
  }
  return events;
}

List<SpeechSegment> _segments(List<SegmenterEvent> events) =>
    events.whereType<SpeechSegment>().toList();

void main() {
  test('a sentence followed by a pause is one clip with padded edges', () {
    final audio = _Audio()
      ..quiet(1000)
      ..speech(1500)
      ..quiet(1500);
    final segments = _segments(_run(audio.take()));
    expect(segments, hasLength(1));
    final clip = segments.single;
    expect(clip.hardCut, isFalse);
    // 400 ms before, 1500 ms of speech, 400 ms after (to the 20 ms slice).
    expect(clip.duration.inMilliseconds, inInclusiveRange(2260, 2340));
    expect(clip.pcm.length, clip.duration.inMilliseconds * _rate ~/ 1000 * 2);
  });

  test('a pause splits two sentences; a gap between words does not', () {
    final split = _Audio()
      ..speech(1000)
      ..quiet(1200)
      ..speech(800)
      ..quiet(1200);
    expect(_segments(_run(split.take())), hasLength(2));

    final joined = _Audio()
      ..speech(1000)
      ..quiet(300)
      ..speech(800)
      ..quiet(1200);
    final one = _segments(_run(joined.take()));
    expect(one, hasLength(1));
    expect(one.single.duration.inMilliseconds, inInclusiveRange(2460, 2540));
  });

  test('a spoken "no" is kept; a click is not', () {
    final no = _Audio()
      ..quiet(600)
      ..speech(200)
      ..quiet(1200);
    expect(_segments(_run(no.take())), hasLength(1));

    final click = _Audio()
      ..quiet(600)
      ..speech(40)
      ..quiet(1200);
    expect(_segments(_run(click.take())), isEmpty);
  });

  test('speech without a pause is cut before the 30 second limit', () {
    final audio = _Audio()
      ..speech(40000)
      ..quiet(1200);
    final segments = _segments(_run(audio.take()));
    expect(segments, hasLength(2));
    expect(segments.first.hardCut, isTrue);
    expect(segments.first.duration, const Duration(seconds: 25));
    expect(segments.last.hardCut, isFalse);
    for (final s in segments) {
      expect(s.duration, lessThanOrEqualTo(SpeechClip.maxClipDuration));
    }
    // Nothing between the two clips is lost.
    final total = segments.fold(0, (sum, s) => sum + s.duration.inMilliseconds);
    expect(total, inInclusiveRange(40380, 40420));
  });

  test('a long clip ends at the first short gap once past 18 seconds', () {
    final audio = _Audio()
      ..speech(10000)
      ..quiet(300) // too early: not a cut
      ..speech(9000)
      ..quiet(300) // past the soft limit: cut here
      ..speech(3000)
      ..quiet(1200);
    final segments = _segments(_run(audio.take()));
    expect(segments, hasLength(2));
    expect(segments.every((s) => !s.hardCut), isTrue);
    expect(
      segments.first.duration.inMilliseconds,
      inInclusiveRange(19500, 19600),
    );
  });

  test('silence after speech reports the timeout once', () {
    final audio = _Audio()
      ..speech(1000)
      ..quiet(9000);
    final events = _run(audio.take());
    final timeouts = events.whereType<SilenceTimeout>().toList();
    expect(timeouts, hasLength(1));
    expect(timeouts.single.heardSpeech, isTrue);
    // The clip comes before the timeout.
    expect(events.first, isA<SpeechSegment>());
  });

  test('silence with no speech gives up later, and says nothing was heard', () {
    final short = _Audio()..quiet(14000);
    expect(_run(short.take()).whereType<SilenceTimeout>(), isEmpty);
    final long = _Audio()..quiet(16000);
    final timeouts = _run(long.take()).whereType<SilenceTimeout>().toList();
    expect(timeouts, hasLength(1));
    expect(timeouts.single.heardSpeech, isFalse);
  });

  test('resume starts the silence clock again', () {
    final segmenter = UtteranceSegmenter();
    final first = _Audio()..quiet(16000);
    expect(
      segmenter.add(first.take()).whereType<SilenceTimeout>(),
      hasLength(1),
    );
    segmenter.resume();
    final second = _Audio()..quiet(16000);
    expect(
      segmenter.add(second.take()).whereType<SilenceTimeout>(),
      hasLength(1),
    );
  });

  test('steady room noise is not taken for speech once it has been heard', () {
    // Suction running throughout: noise far above the absolute threshold.
    final audio = _Audio()
      ..quiet(5000, room: 2000)
      ..speech(1500, amplitude: 12000, room: 2000)
      ..quiet(1500, room: 2000)
      ..speech(1000, amplitude: 12000, room: 2000)
      ..quiet(1500, room: 2000);
    final segments = _segments(_run(audio.take()));
    // The first three seconds, before the noise level is known, go out as
    // one clip; after that only the two sentences do.
    expect(segments, hasLength(3));
    expect(segments[1].duration.inMilliseconds, inInclusiveRange(2200, 2400));
    expect(segments[2].duration.inMilliseconds, inInclusiveRange(1700, 1900));
  });

  test('chunk size does not change the clips', () {
    final audio = _Audio()
      ..quiet(700)
      ..speech(1300)
      ..quiet(1100)
      ..speech(600)
      ..quiet(1100);
    final pcm = audio.take();
    final whole = _segments(_run(pcm, chunk: pcm.length));
    final odd = _segments(_run(pcm, chunk: 333));
    expect(odd, hasLength(whole.length));
    for (var i = 0; i < whole.length; i++) {
      expect(odd[i].pcm, whole[i].pcm);
    }
  });

  test('flush returns speech in progress and nothing otherwise', () {
    final segmenter = UtteranceSegmenter();
    expect(segmenter.flush(), isNull);
    final talking = _Audio()
      ..quiet(500)
      ..speech(700);
    expect(_segments(segmenter.add(talking.take())), isEmpty);
    expect(segmenter.inSpeech, isTrue);
    final clip = segmenter.flush();
    expect(clip, isNotNull);
    expect(clip!.duration.inMilliseconds, inInclusiveRange(1060, 1140));
    expect(segmenter.inSpeech, isFalse);
    expect(segmenter.flush(), isNull);
  });

  test('the level meter rises with speech', () {
    final segmenter = UtteranceSegmenter();
    segmenter.add((_Audio()..quiet(200)).take());
    final quiet = segmenter.level;
    segmenter.add((_Audio()..speech(200)).take());
    final loud = segmenter.level;
    expect(quiet, inInclusiveRange(0.0, 0.2));
    expect(loud, inInclusiveRange(0.6, 1.0));
  });

  test('WAV header describes 16 kHz mono 16-bit audio', () {
    final pcm = Uint8List.fromList(List.generate(640, (i) => i % 251));
    final wav = wavFromPcm16(pcm);
    final data = ByteData.sublistView(wav);
    expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
    expect(String.fromCharCodes(wav.sublist(8, 16)), 'WAVEfmt ');
    expect(data.getUint32(4, Endian.little), 36 + 640);
    expect(data.getUint16(20, Endian.little), 1);
    expect(data.getUint16(22, Endian.little), 1);
    expect(data.getUint32(24, Endian.little), 16000);
    expect(data.getUint32(28, Endian.little), 32000);
    expect(data.getUint16(32, Endian.little), 2);
    expect(data.getUint16(34, Endian.little), 16);
    expect(String.fromCharCodes(wav.sublist(36, 40)), 'data');
    expect(data.getUint32(40, Endian.little), 640);
    expect(wav.sublist(44), pcm);
  });
}
