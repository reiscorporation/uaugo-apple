package helpaitech.comboio

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import java.util.Locale

/**
 * Respostas faladas que NÃO são orientação de trajeto ("Procurando posto",
 * "Não entendi", "Parada incluída"): canal do assistente, não o de
 * navegação (01/12, aviso da Play "Distração do motorista": o canal de
 * navegação é só para orientações de trajeto). Usa o motor de voz do
 * celular com os atributos de assistente e abaixa a música durante a frase.
 */
object AssistVoice {
    private var tts: TextToSpeech? = null
    private var ready = false
    private val pending = mutableListOf<() -> Unit>()
    private var focus: AudioFocusRequest? = null
    private val waiting = HashMap<String, (Boolean) -> Unit>()

    private val attrs: AudioAttributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_ASSISTANT)
        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
        .build()

    private fun ensure(ctx: Context, then: () -> Unit) {
        if (ready) return then()
        pending.add(then)
        if (tts != null) return
        tts = TextToSpeech(ctx.applicationContext) { st ->
            ready = st == TextToSpeech.SUCCESS
            tts?.setAudioAttributes(attrs)
            tts?.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
                override fun onStart(id: String?) {}
                override fun onDone(id: String?) = finish(id, true)
                @Deprecated("Deprecated in Java")
                override fun onError(id: String?) = finish(id, false)
                override fun onStop(id: String?, interrupted: Boolean) = finish(id, false)
            })
            val list = pending.toList(); pending.clear()
            list.forEach { it() }
        }
    }

    private fun finish(id: String?, ok: Boolean) {
        val cb = synchronized(waiting) { waiting.remove(id ?: "") } ?: return
        android.os.Handler(android.os.Looper.getMainLooper()).post { cb(ok) }
    }

    /** Fala e chama [done] no fim (false = não falou). */
    fun speak(ctx: Context, text: String, lang: String, voice: String?, rate: Float, done: (Boolean) -> Unit) {
        ensure(ctx) {
            val t = tts
            if (!ready || t == null) return@ensure done(false)
            runCatching { t.language = Locale.forLanguageTag(lang) }
            if (voice != null) t.voices?.firstOrNull { it.name == voice }?.let { t.voice = it }
            t.setSpeechRate(rate * 2f) // flutter_tts: 0,5 = normal (1,0 aqui)
            val am = ctx.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
            if (am != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val r = focus ?: AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
                    .setAudioAttributes(attrs).setOnAudioFocusChangeListener { }.build().also { focus = it }
                am.requestAudioFocus(r)
            }
            val id = "a" + System.nanoTime()
            synchronized(waiting) {
                waiting[id] = { ok ->
                    if (am != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) focus?.let { am.abandonAudioFocusRequest(it) }
                    done(ok)
                }
            }
            if (t.speak(text, TextToSpeech.QUEUE_FLUSH, null, id) != TextToSpeech.SUCCESS) finish(id, false)
        }
    }

    fun stop() { tts?.stop() }
}
