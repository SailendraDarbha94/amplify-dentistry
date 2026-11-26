import 'dart:typed_data';

/// Wraps 16-bit little-endian PCM in a WAV container (the format the speech
/// service is told to prefer).
Uint8List wavFromPcm16(
  Uint8List pcm, {
  int sampleRate = 16000,
  int channels = 1,
}) {
  const headerLength = 44;
  const bytesPerSample = 2;
  final out = Uint8List(headerLength + pcm.length);
  final data = ByteData.sublistView(out);
  void ascii(int offset, String text) {
    for (var i = 0; i < text.length; i++) {
      out[offset + i] = text.codeUnitAt(i);
    }
  }

  ascii(0, 'RIFF');
  data.setUint32(4, 36 + pcm.length, Endian.little);
  ascii(8, 'WAVE');
  ascii(12, 'fmt ');
  data.setUint32(16, 16, Endian.little); // PCM chunk size
  data.setUint16(20, 1, Endian.little); // PCM
  data.setUint16(22, channels, Endian.little);
  data.setUint32(24, sampleRate, Endian.little);
  data.setUint32(28, sampleRate * channels * bytesPerSample, Endian.little);
  data.setUint16(32, channels * bytesPerSample, Endian.little);
  data.setUint16(34, 8 * bytesPerSample, Endian.little);
  ascii(36, 'data');
  data.setUint32(40, pcm.length, Endian.little);
  out.setRange(headerLength, out.length, pcm);
  return out;
}
