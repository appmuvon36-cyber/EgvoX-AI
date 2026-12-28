package ai.egvox.capture.record

import ai.egvox.capture.AppLanguage
import ai.egvox.capture.core.record.AudioRoute
import ai.egvox.capture.core.task.LocalizedText
import android.annotation.SuppressLint
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.os.Bundle
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.speech.tts.Voice
import java.util.Locale
import java.util.concurrent.atomic.AtomicInteger

/** How a prompt reaches somebody who does not look at the screen. The sentences come from the signed catalog only. */
interface Prompter {
    enum class Speech { STARTED, SILENT, NO_VOICE }

    /** The choice of the person on this phone. */
    val voiceOn: Boolean
    val route: AudioRoute

    /** Gets the voice ready, so the first prompt does not wait for it. */
    fun open()

    /** Cuts off what is being spoken. [onEnd] is called once if the answer is [Speech.STARTED], from any thread. */
    fun speak(text: LocalizedText, onEnd: () -> Unit): Speech
    fun vibrate()
    fun close()
}

/** The voice settings of this phone. They hold for every account on it. */
interface VoiceSettings {
    var voiceOn: Boolean

    /** From 0 to 1, on top of the volume of the phone. */
    var voiceVolume: Float
}

class PhonePrompter(private val context: Context, private val settings: VoiceSettings) : Prompter {
    private class Utterance(val id: String, val onEnd: () -> Unit)

    private val audio = context.getSystemService(AudioManager::class.java)
    private val attributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build()
    private val focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK).setAudioAttributes(attributes).build()
    private val ids = AtomicInteger()
    private var engine: TextToSpeech? = null
    /** Null until the voice engine has answered. */
    @Volatile private var ready: Boolean? = null
    private var utterance: Utterance? = null

    override val voiceOn: Boolean get() = settings.voiceOn

    override val route: AudioRoute
        get() {
            val types = audio.getDevices(AudioManager.GET_DEVICES_OUTPUTS).map { it.type }
            return when {
                types.any { it in BLUETOOTH } -> AudioRoute.BLUETOOTH
                types.any { it in WIRED } -> AudioRoute.WIRED
                AudioDeviceInfo.TYPE_BUILTIN_SPEAKER in types -> AudioRoute.BUILT_IN
                else -> AudioRoute.NONE
            }
        }

    @Synchronized
    override fun open() {
        if (engine != null) return
        engine = TextToSpeech(context) { status -> ready = status == TextToSpeech.SUCCESS }.apply {
            setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                override fun onStart(id: String) = Unit
                override fun onDone(id: String) = ended(id)
                override fun onStop(id: String, interrupted: Boolean) = ended(id)
                override fun onError(id: String, code: Int) = ended(id)

                @Deprecated("Android still asks for it")
                override fun onError(id: String) = ended(id)
            })
        }
    }

    @Synchronized
    override fun speak(text: LocalizedText, onEnd: () -> Unit): Prompter.Speech {
        val language = AppLanguage.current()
        val speaker = engine ?: return Prompter.Speech.SILENT
        if (ready != true) return if (ready == null) Prompter.Speech.SILENT else Prompter.Speech.NO_VOICE
        val voice = speaker.offlineVoice(Locale.forLanguageTag(language.tag)) ?: return Prompter.Speech.NO_VOICE
        if (audio.getStreamVolume(AudioManager.STREAM_MUSIC) == 0) return Prompter.Speech.SILENT
        // Refused during a call, among others.
        if (audio.requestAudioFocus(focus) != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) return Prompter.Speech.SILENT
        val before = utterance
        val next = Utterance("prompt-${ids.incrementAndGet()}", onEnd).also { utterance = it }
        speaker.voice = voice
        speaker.setAudioAttributes(attributes)
        val volume = Bundle().apply { putFloat(TextToSpeech.Engine.KEY_PARAM_VOLUME, settings.voiceVolume) }
        val words = if (language == AppLanguage.INDONESIAN) text.id else text.en
        val started = speaker.speak(words, TextToSpeech.QUEUE_FLUSH, volume, next.id) == TextToSpeech.SUCCESS
        before?.onEnd()
        if (!started) release()
        return if (started) Prompter.Speech.STARTED else Prompter.Speech.SILENT
    }

    /** Only voices on the phone: a prompt has to work without a network, and nothing of a task goes to a speech service. */
    private fun TextToSpeech.offlineVoice(locale: Locale): Voice? {
        val usable = voices.orEmpty().filter {
            it.locale.isO3Language == locale.isO3Language && !it.isNetworkConnectionRequired &&
                TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED !in it.features
        }
        return usable.firstOrNull { it.name == defaultVoice?.name } ?: usable.maxWithOrNull(compareBy({ it.quality }, { it.name }))
    }

    @Synchronized
    private fun ended(id: String) {
        val done = utterance?.takeIf { it.id == id } ?: return
        release()
        done.onEnd()
    }

    private fun release() {
        utterance = null
        audio.abandonAudioFocusRequest(focus)
    }

    override fun vibrate() {
        val vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            context.getSystemService(VibratorManager::class.java).defaultVibrator
        } else {
            @Suppress("DEPRECATION") context.getSystemService(Vibrator::class.java)
        }
        vibrator.vibrate(VibrationEffect.createPredefined(VibrationEffect.EFFECT_DOUBLE_CLICK))
    }

    @Synchronized
    override fun close() {
        engine?.shutdown()
        engine = null
        ready = null
        val open = utterance
        release()
        open?.onEnd()
    }

    private companion object {
        // The names of the newer kinds are compiled in as numbers, so older versions simply never report them.
        @SuppressLint("InlinedApi")
        val BLUETOOTH = setOf(
            AudioDeviceInfo.TYPE_BLUETOOTH_A2DP, AudioDeviceInfo.TYPE_BLUETOOTH_SCO, AudioDeviceInfo.TYPE_BLE_HEADSET,
            AudioDeviceInfo.TYPE_BLE_SPEAKER, AudioDeviceInfo.TYPE_BLE_BROADCAST,
        )
        val WIRED = setOf(
            AudioDeviceInfo.TYPE_WIRED_HEADPHONES, AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_USB_HEADSET,
        )
    }
}
