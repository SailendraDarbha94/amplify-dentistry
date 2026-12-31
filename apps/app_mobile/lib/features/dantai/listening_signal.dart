/// The signal dantAI gives when its microphone turns itself off: after a
/// long pause, when a phone call takes the microphone, or when a lost
/// connection stops the dictation. The dentist is looking at the patient,
/// not at the phone, and may go on talking to a microphone that is off; so
/// the phone says it without the screen. A stop the dentist tapped is not
/// signalled.
library;

import 'package:ampdent_core/ampdent_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Channel to the native signal on Android; must equal
/// `ListeningSignalChannel.NAME`
/// (android/app/src/main/kotlin/.../ListeningSignalChannel.kt).
const MethodChannel listeningSignalChannel = MethodChannel(
  'ampdent/listening_signal',
);

/// Says, without the screen, that listening has stopped. Tests supply a
/// fake.
abstract class ListeningSignal {
  /// The microphone turned itself off. Never throws: a phone that cannot
  /// sound or vibrate must not stop the dictation from being drafted.
  Future<void> stopped();
}

/// [ListeningSignal] on the phone.
///
/// - Android: a short falling tone on the media volume and two vibrations
///   (`ListeningSignalChannel.kt`). Flutter's own `HapticFeedback.vibrate`
///   is a key-press tick there, too faint for a phone lying on a tray, and
///   is only the fallback when the native side does not answer.
/// - iOS: the system vibration (`HapticFeedback.vibrate`). No tone: that
///   needs native code, which has not been built or tried on an iPhone.
class PlatformListeningSignal implements ListeningSignal {
  /// Creates the signal over [channel].
  const PlatformListeningSignal({this.channel = listeningSignalChannel});

  /// The channel to the native signal.
  final MethodChannel channel;

  static const Logger _log = Logger('dantai');

  @override
  Future<void> stopped() async {
    try {
      if (defaultTargetPlatform == TargetPlatform.android) {
        try {
          await channel.invokeMethod<void>('stopped');
          return;
        } on MissingPluginException {
          // An engine without the native side: fall back to the tick.
        } on PlatformException catch (e) {
          _log.warning('the native listening signal failed (${e.runtimeType})');
        }
      }
      await HapticFeedback.vibrate();
    } on Object catch (e) {
      _log.warning('no listening signal (${e.runtimeType})');
    }
  }
}
