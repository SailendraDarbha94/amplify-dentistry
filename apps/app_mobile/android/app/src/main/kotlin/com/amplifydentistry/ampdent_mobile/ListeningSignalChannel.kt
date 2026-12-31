package com.amplifydentistry.ampdent_mobile

import android.content.Context
import android.media.AudioManager
import android.media.ToneGenerator
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Answers `ampdent/listening_signal` (lib/features/dantai/listening_signal.dart). `stopped` is sent
 * when dantAI's microphone turned itself off (a long pause, a phone call, a lost connection): a
 * short falling tone and two vibrations tell a dentist who is not looking at the phone that
 * nothing more is being heard.
 *
 * The tone plays on the media volume, the one the volume buttons change while the app is open, so
 * it is as loud as the dentist set it and silent when that volume is at zero. The vibration needs
 * `android.permission.VIBRATE`. Neither is ever an error to the app: a phone that can do neither
 * just stays quiet.
 */
object ListeningSignalChannel {
    /** Channel name; must equal `listeningSignalChannel` in Dart. */
    const val NAME = "ampdent/listening_signal"

    /** The three falling notes of TONE_CDMA_CALLDROP_LITE, 125 ms each. */
    private const val TONE_MS = 375

    /** Two pulses: wait, on, off, on (milliseconds). */
    private val PULSES = longArrayOf(0, 250, 150, 250)

    private const val TAG = "ListeningSignal"

    /** Registers the handler on [messenger]; called from MainActivity.configureFlutterEngine. */
    fun register(messenger: BinaryMessenger, context: Context) {
        val app = context.applicationContext
        MethodChannel(messenger, NAME).setMethodCallHandler { call, result ->
            when (call.method) {
                "stopped" -> {
                    tone()
                    vibrate(app)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun tone() {
        try {
            val generator = ToneGenerator(AudioManager.STREAM_MUSIC, ToneGenerator.MAX_VOLUME)
            generator.startTone(ToneGenerator.TONE_CDMA_CALLDROP_LITE, TONE_MS)
            // Released once the tone is over; a generator holds an audio track until then.
            Handler(Looper.getMainLooper()).postDelayed({ generator.release() }, TONE_MS + 250L)
        } catch (e: RuntimeException) {
            // The audio system had no track to give ("Init failed").
            Log.w(TAG, "no tone: ${e.javaClass.simpleName}")
        }
    }

    private fun vibrate(context: Context) {
        try {
            val vibrator = vibrator(context) ?: return
            if (!vibrator.hasVibrator()) return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                vibrator.vibrate(VibrationEffect.createWaveform(PULSES, -1))
            } else {
                @Suppress("DEPRECATION")
                vibrator.vibrate(PULSES, -1)
            }
        } catch (e: RuntimeException) {
            Log.w(TAG, "no vibration: ${e.javaClass.simpleName}")
        }
    }

    private fun vibrator(context: Context): Vibrator? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            (context.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager)
                ?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }
}
