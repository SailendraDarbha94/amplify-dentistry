/// How long the phone has been on, asleep or not. Unlike the date and time
/// it cannot be set in the phone's settings, so the app lock measures its
/// waits with it (`app_lock_settings.dart`, [LockMoment]).
///
/// Read from the system's C library, which every process of the platforms
/// below already has loaded: no plugin and no native code of our own. A
/// `Stopwatch` would not do, since its clock stands still while the phone
/// sleeps.
library;

import 'dart:ffi';
import 'dart:io' show Platform;
import 'dart:typed_data';

@Native<Int32 Function(Int32, Pointer<Int64>)>(
  symbol: 'clock_gettime',
  isLeaf: true,
)
external int _clockGettime(int clock, Pointer<Int64> time);

/// `CLOCK_BOOTTIME` of Linux and Android, which counts sleep too.
const int _clockBoottime = 7;

/// `CLOCK_MONOTONIC` of Darwin, which there counts sleep too.
const int _clockMonotonicDarwin = 6;

/// Time since the phone was started, sleep included; null where it cannot be
/// read, and the lock then goes by the date and time.
Duration? phoneUptime() {
  final int clock;
  if (Platform.isAndroid || Platform.isLinux) {
    clock = _clockBoottime;
  } else if (Platform.isIOS || Platform.isMacOS) {
    clock = _clockMonotonicDarwin;
  } else {
    return null;
  }
  try {
    // `struct timespec`: seconds and nanoseconds, each a C `long`.
    final time = Int64List(2);
    if (_clockGettime(clock, time.address) != 0) return null;
    final (seconds, nanos) = sizeOf<Long>() == 8
        ? (time[0], time[1])
        : (time.buffer.asInt32List()[0], time.buffer.asInt32List()[1]);
    return Duration(seconds: seconds, microseconds: nanos ~/ 1000);
  } on Object {
    // The symbol is missing: no phone known does this.
    return null;
  }
}
