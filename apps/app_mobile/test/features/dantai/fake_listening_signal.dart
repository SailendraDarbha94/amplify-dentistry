import 'package:ampdent_mobile/features/dantai/listening_signal.dart';

/// Counts the times the phone was told to say that listening stopped.
class FakeListeningSignal implements ListeningSignal {
  /// Signals given.
  int stops = 0;

  @override
  Future<void> stopped() async => stops++;
}
