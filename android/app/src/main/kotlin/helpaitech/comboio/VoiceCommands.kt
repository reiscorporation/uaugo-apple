// ============================================================================
// VoiceCommands.kt — Comandos de voz offline (acessibilidade, opcional)
//
// O que faz: Ouve o microfone com o Vosk (reconhecimento de voz no próprio
//   celular, sem internet, sem enviar áudio para lugar nenhum) restrito a uma
//   lista fechada de frases ("roda junto radar", "sim", "não"...). Cada frase
//   reconhecida vai para o Dart (VoiceCommandService) como JSON do Vosk.
//   "UauGo, ir para": em seguida ouve o destino (frase livre) com o
//   reconhecimento do próprio Android, sem abrir outra tela — no aparelho
//   quando ele oferece (sem internet), senão o do Google (internet).
// Quem usa: lib/services/voice_command_service.dart (canais "rodajunto/voice").
// Onde mexer: As frases aceitas são montadas no Dart (grammar).
// ============================================================================

package helpaitech.comboio

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioManager
import android.media.ToneGenerator
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.vosk.Model
import org.vosk.Recognizer
import org.vosk.android.RecognitionListener
import org.vosk.android.SpeechService
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors
import java.util.zip.ZipInputStream

class VoiceCommands(ctx: Context, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler, RecognitionListener {

    companion object {
        const val MIC_REQUEST = 4711
        private const val SAMPLE_RATE = 16000f

        /** 01/12: o do motor que o carro liga (UauGoEngine). Antes só a tela
         *  do celular (MainActivity) criava o VoiceCommands: com o app ligado
         *  pelo Android Auto e o celular bloqueado, alerta falado, pesquisa
         *  por voz e comunicador não funcionavam (ninguém atendia o canal). */
        var forCar: VoiceCommands? = null
    }

    /** Contexto do app (vale sem tela); [activity] só para pedir permissão. */
    private val app: Context = ctx.applicationContext
    /** Tela do celular aberta (pede a permissão do microfone); null = só o carro. */
    var activity: Activity? = ctx as? Activity

    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var events: EventChannel.EventSink? = null
    private var model: Model? = null
    private var modelDir: String? = null
    private var service: SpeechService? = null
    private var micResult: MethodChannel.Result? = null
    private val channel = MethodChannel(messenger, "rodajunto/voice")
    private var dest: SpeechRecognizer? = null
    /** Microfone do comunicador do capacete (Bluetooth) aberto o tempo todo. */
    private var helmet = false
    private var helmetOn = false
    private var destResult: MethodChannel.Result? = null
    /** A frase livre está usando o microfone do comunicador. */
    private var destHelmet = false
    /** Esta frase pode usar o microfone do carro (toque em "Falar"). */
    private var destCar = false
    /** O microfone do carro não captou fala da última vez: a próxima frase
     *  usa o do celular (e, se esse também não ouvir, volta ao do carro). */
    private var carMicDeaf = false
    private var carMicPeak = 0

    init {
        channel.setMethodCallHandler(this)
        EventChannel(messenger, "rodajunto/voice/results").setStreamHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "hasMic" -> result.success(hasMic())
            "requestMic" -> requestMic(result)
            "unzip" -> worker.execute {
                try {
                    unzip(call.argument<String>("zip")!!, call.argument<String>("dir")!!)
                    main.post { result.success(true) }
                } catch (e: Exception) {
                    main.post { result.error("unzip", e.message, null) }
                }
            }
            "start" -> worker.execute {
                try {
                    helmet = call.argument<Boolean>("helmet") ?: false
                    start(call.argument<String>("modelDir")!!, call.argument<String>("grammar")!!)
                    main.post { result.success(true) }
                } catch (e: Exception) {
                    VoiceMicService.stop(app)
                    main.post { result.error("start", e.message, null) }
                }
            }
            "pause" -> {
                service?.setPause(call.argument<Boolean>("paused") ?: false)
                result.success(true)
            }
            "stop" -> {
                stop()
                // [keepMic]: pausa só para ouvir uma frase (destino, alerta). O
                // aviso fica: bloqueado, o Android não deixaria religar.
                if (call.argument<Boolean>("keepMic") != true) VoiceMicService.stop(app)
                result.success(true)
            }
            "listenDestination" -> listenDestination(
                call.argument<String>("language") ?: "pt-BR",
                call.argument<Boolean>("helmet") ?: false,
                call.argument<Boolean>("car") ?: false, result)
            "micState" -> result.success(micState())
            "beep" -> {
                beep()
                result.success(true)
            }
            "cancelDestination" -> {
                finishDestination(null)
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    private fun hasMic() = ContextCompat.checkSelfPermission(
        app, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

    private fun requestMic(result: MethodChannel.Result) {
        if (hasMic()) return result.success(true)
        // Sem a tela do celular não há como pedir: o piloto libera no celular.
        val a = activity ?: return result.success(false)
        micResult = result
        ActivityCompat.requestPermissions(
            a, arrayOf(Manifest.permission.RECORD_AUDIO), MIC_REQUEST)
    }

    /** Resposta da janela de permissão (chamado pela MainActivity). */
    fun onMicPermission(granted: Boolean) {
        micResult?.success(granted)
        micResult = null
    }

    /** Descompacta o modelo baixado (zip do Vosk) na pasta do app. */
    private fun unzip(zipPath: String, destDir: String) {
        val dest = File(destDir).canonicalFile
        dest.mkdirs()
        ZipInputStream(File(zipPath).inputStream().buffered()).use { zip ->
            var entry = zip.nextEntry
            while (entry != null) {
                val out = File(dest, entry.name).canonicalFile
                // Proteção: nenhum arquivo do zip pode sair da pasta de destino.
                require(out.path.startsWith(dest.path + File.separator)) { "zip inválido" }
                if (entry.isDirectory) {
                    out.mkdirs()
                } else {
                    out.parentFile?.mkdirs()
                    FileOutputStream(out).use { zip.copyTo(it) }
                }
                entry = zip.nextEntry
            }
        }
    }

    /** Carrega o modelo (uma vez) e começa a ouvir só as frases da [grammar]. */
    private fun start(dir: String, grammar: String) {
        stop()
        if (model == null || modelDir != dir) {
            model?.close()
            model = Model(dir)
            modelDir = dir
        }
        val rec = Recognizer(model, SAMPLE_RATE, grammar)
        rec.setWords(true)
        if (helmet) {
            // Espera o comunicador virar a entrada antes de abrir o microfone.
            val ready = java.util.concurrent.CountDownLatch(1)
            main.post { withHelmet(true) { ready.countDown() } }
            ready.await(4, java.util.concurrent.TimeUnit.SECONDS)
        }
        // Antes de abrir o microfone: vale também com o celular bloqueado.
        VoiceMicService.start(app)
        service = SpeechService(rec, SAMPLE_RATE).also { it.startListening(this) }
    }

    /** "ok", "parado" (sem gravação) ou "mudo" (o Android calou o microfone). */
    private fun micState(): String {
        val s = service ?: return "parado"
        if (Build.VERSION.SDK_INT < 29) return "ok"
        // O gravador do Vosk é privado: acha pelo tipo (o nome muda no R8).
        val rec = runCatching {
            SpeechService::class.java.declaredFields
                .first { it.type == android.media.AudioRecord::class.java }
                .apply { isAccessible = true }.get(s) as android.media.AudioRecord
        }.getOrNull() ?: return "ok"
        val cfg = rec.activeRecordingConfiguration
        return when {
            cfg == null -> "parado"
            cfg.isClientSilenced -> "mudo"
            else -> "ok"
        }.also { if (it != "ok") android.util.Log.w("UauGoVoz", "microfone $it (aviso fixo=${VoiceMicService.active})") }
    }

    private fun stop() {
        service?.stop()
        service?.shutdown()
        service = null
        main.post { helmetMic(false) }
    }

    /**
     * Comunicador Bluetooth: liga o modo de chamada (HFP/SCO) para o
     * microfone do capacete virar a entrada. Sem comunicador conectado, não
     * faz nada (fica o microfone do celular). A música do comunicador fica
     * com qualidade de ligação enquanto está ligado (escolha do piloto).
     */
    /** Desligar o comunicador fica para daqui a pouco: entre os comandos
     *  "UauGo" e a frase do alerta/destino o microfone não cai e volta
     *  (o Bluetooth leva ~1 s para reconectar e a fala se perdia). */
    private val helmetOff = Runnable { helmetMicNow(false) }

    private fun helmetMic(on: Boolean): Boolean {
        main.removeCallbacks(helmetOff)
        if (!on) {
            if (helmetOn) main.postDelayed(helmetOff, 2000)
            return false
        }
        return helmetMicNow(true)
    }

    /** O microfone do comunicador já é a entrada (Bluetooth conectado). */
    private fun helmetActive(): Boolean {
        val am = app.getSystemService(android.content.Context.AUDIO_SERVICE)
            as android.media.AudioManager
        return try {
            if (Build.VERSION.SDK_INT >= 31) {
                val t = am.communicationDevice?.type
                t == android.media.AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                    t == android.media.AudioDeviceInfo.TYPE_BLE_HEADSET
            } else {
                @Suppress("DEPRECATION")
                am.isBluetoothScoOn
            }
        } catch (_: Exception) { false }
    }

    /**
     * Liga o comunicador e só depois chama [then] (começar a ouvir): antes a
     * escuta começava na hora, ainda no microfone do celular (no bolso), e
     * o piloto falava no capacete sem ser ouvido. Espera até 3 s.
     */
    private fun withHelmet(on: Boolean, then: () -> Unit) {
        if (!on || !helmetMic(true)) { then(); return }
        val t0 = android.os.SystemClock.uptimeMillis()
        val check = object : Runnable {
            override fun run() {
                val waited = android.os.SystemClock.uptimeMillis() - t0
                if (helmetActive() || waited > 3000) {
                    android.util.Log.i("UauGoVoz", "comunicador pronto=${helmetActive()} em $waited ms")
                    // Um respiro para o áudio do Bluetooth estabilizar.
                    main.postDelayed({ then() }, if (waited > 3000) 0L else 300L)
                } else {
                    main.postDelayed(this, 100)
                }
            }
        }
        main.post(check)
    }

    private fun helmetMicNow(on: Boolean): Boolean {
        val am = app.getSystemService(android.content.Context.AUDIO_SERVICE)
            as android.media.AudioManager
        try {
            if (on) {
                if (helmetOn && helmetActive()) return true
                if (Build.VERSION.SDK_INT >= 31) {
                    val dev = am.availableCommunicationDevices.firstOrNull {
                        it.type == android.media.AudioDeviceInfo.TYPE_BLUETOOTH_SCO ||
                            it.type == android.media.AudioDeviceInfo.TYPE_BLE_HEADSET
                    } ?: return false
                    am.mode = android.media.AudioManager.MODE_IN_COMMUNICATION
                    helmetOn = am.setCommunicationDevice(dev)
                } else {
                    if (!am.isBluetoothScoAvailableOffCall) return false
                    am.mode = android.media.AudioManager.MODE_IN_COMMUNICATION
                    @Suppress("DEPRECATION")
                    am.startBluetoothSco()
                    @Suppress("DEPRECATION")
                    am.isBluetoothScoOn = true
                    helmetOn = true
                }
                android.util.Log.i("UauGoVoz", "microfone do comunicador: $helmetOn")
                return helmetOn
            } else if (helmetOn) {
                if (Build.VERSION.SDK_INT >= 31) {
                    am.clearCommunicationDevice()
                } else {
                    @Suppress("DEPRECATION")
                    am.isBluetoothScoOn = false
                    @Suppress("DEPRECATION")
                    am.stopBluetoothSco()
                }
                am.mode = android.media.AudioManager.MODE_NORMAL
                helmetOn = false
            }
        } catch (e: Exception) {
            android.util.Log.w("UauGoVoz", "comunicador: ${e.message}")
        }
        return false
    }

    fun shutdown() {
        finishDestination(null)
        stop()
        VoiceMicService.stop(app)
        model?.close()
        model = null
    }

    // ---- RecognitionListener (já roda na thread principal)
    override fun onResult(hypothesis: String) { events?.success(hypothesis) }
    override fun onFinalResult(hypothesis: String) { events?.success(hypothesis) }
    override fun onPartialResult(hypothesis: String) {}
    override fun onError(e: Exception) { events?.error("voice", e.message, null) }
    override fun onTimeout() {}

    // ---- EventChannel
    override fun onListen(arguments: Any?, sink: EventChannel.EventSink?) { events = sink }
    override fun onCancel(arguments: Any?) { events = null }

    // ---- "UauGo, ir para": o destino (frase livre)

    /**
     * Ouve o destino com o SpeechRecognizer do Android, dentro do app (sem
     * abrir a janela do Google): no próprio aparelho quando há (rápido, sem
     * internet, o áudio não sai do celular); se não houver ou faltar o
     * português, usa o do Google (internet). Bipe ao começar; o texto parcial
     * vai para o Dart ("destPartial") e o final volta em [result].
     */
    private fun listenDestination(language: String, helmet: Boolean, car: Boolean, result: MethodChannel.Result) {
        destResult?.success(null)
        destResult = result
        // Comunicador do capacete (23/11): a frase livre (destino, alerta)
        // também é ouvida pelo microfone dele, sem apertar nada. Vai na fila
        // da thread principal, depois do "desligar" do Vosk.
        destHelmet = helmet
        destCar = car
        val onDevice = Build.VERSION.SDK_INT >= 31 &&
            SpeechRecognizer.isOnDeviceRecognitionAvailable(app)
        main.post {
            withHelmet(helmet) {
                // Cancelado enquanto esperava o comunicador.
                if (destResult === result) startDestination(language, onDevice)
            }
        }
    }

    private fun startDestination(language: String, onDevice: Boolean, phoneMic: Boolean = false) {
        dest?.destroy()
        dest = null
        stopCarMic()
        if (!onDevice && !SpeechRecognizer.isRecognitionAvailable(app)) {
            finishDestination(null)
            return
        }
        val r = if (onDevice && Build.VERSION.SDK_INT >= 31) {
            SpeechRecognizer.createOnDeviceSpeechRecognizer(app)
        } else {
            SpeechRecognizer.createSpeechRecognizer(app)
        }
        dest = r
        // 08/12 (Ricardo): no Android Auto com o Spotify tocando o
        // comunicador não ouvia nada (gravava pelo microfone do celular, com
        // a música alta no carro). Agora pausa/abaixa a música e, no Android
        // 13+, ouve pelo microfone do carro; se o reconhecedor não aceitar
        // esse áudio, tenta de novo pelo microfone do celular.
        if (CarState.connected) carFocus(true)
        val carMic = if (!phoneMic && !destHelmet && destCar && !carMicDeaf) openCarMic() else null
        val usingCarMic = carMic != null
        val startedAt = android.os.SystemClock.elapsedRealtime()
        var partial: String? = null
        var partialAt = startedAt
        // 31/12: pelo áudio do carro o reconhecedor não percebe sozinho que a
        // pessoa terminou (ou nem falou) e ficava ouvindo para sempre.
        if (usingCarMic) main.postDelayed(object : Runnable {
            override fun run() {
                if (dest !== r) return
                val now = android.os.SystemClock.elapsedRealtime()
                val done = if (partial != null) now - partialAt > 1800 || now - startedAt > 15000
                    else now - startedAt > 8000
                if (!done) {
                    main.postDelayed(this, 300)
                    return
                }
                android.util.Log.i("UauGoVoz", "microfone do carro: fim (nível $carMicPeak, ouviu=${partial != null})")
                if (partial == null) carMicDeaf = true
                stopCarMic()
                runCatching { r.stopListening() }
                main.postDelayed({ if (dest === r) finishDestination(partial) }, 2000)
            }
        }, 300)
        r.setRecognitionListener(object : android.speech.RecognitionListener {
            override fun onReadyForSpeech(params: Bundle?) {
                beep()
                channel.invokeMethod("destListening", if (onDevice) "device" else "cloud")
            }
            override fun onPartialResults(b: Bundle?) {
                first(b)?.takeIf { it.isNotBlank() }?.let {
                    if (it != partial) {
                        partial = it
                        partialAt = android.os.SystemClock.elapsedRealtime()
                    }
                    channel.invokeMethod("destPartial", it)
                }
            }
            override fun onResults(b: Bundle?) = finishDestination(first(b)?.takeIf { it.isNotBlank() } ?: partial)
            override fun onError(error: Int) {
                // Sem fala ou sem entender: termina. Outro erro no aparelho
                // (ex.: português não baixado): tenta o do Google uma vez.
                val noSpeech = error == SpeechRecognizer.ERROR_SPEECH_TIMEOUT ||
                    error == SpeechRecognizer.ERROR_NO_MATCH
                android.util.Log.i("UauGoVoz", "frase livre erro=$error carro=$usingCarMic")
                if (usingCarMic && !noSpeech) startDestination(language, onDevice, phoneMic = true)
                else if (onDevice && !noSpeech) startDestination(language, false, phoneMic)
                else {
                    // O do celular também não ouviu: a próxima tenta o do carro.
                    if (!usingCarMic) carMicDeaf = false
                    finishDestination(partial)
                }
            }
            override fun onBeginningOfSpeech() {}
            override fun onRmsChanged(rmsdB: Float) {}
            override fun onBufferReceived(buffer: ByteArray?) {}
            override fun onEndOfSpeech() {}
            override fun onEvent(eventType: Int, params: Bundle?) {}
        })
        r.startListening(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, language)
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
            putExtra(RecognizerIntent.EXTRA_SPEECH_INPUT_COMPLETE_SILENCE_LENGTH_MILLIS, 1500L)
            if (carMic != null && Build.VERSION.SDK_INT >= 33) {
                putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE, carMic)
                putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_CHANNEL_COUNT, 1)
                putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_ENCODING, android.media.AudioFormat.ENCODING_PCM_16BIT)
                putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_SAMPLING_RATE,
                    androidx.car.app.media.CarAudioRecord.AUDIO_CONTENT_SAMPLING_RATE)
            }
        })
        android.util.Log.i("UauGoVoz", "frase livre: microfone ${if (usingCarMic) "do carro" else "do celular"}")
    }

    // ---- Microfone do carro (Android Auto)

    private var carRecord: androidx.car.app.media.CarAudioRecord? = null
    @Volatile private var carMicOn = false
    private var focusReq: android.media.AudioFocusRequest? = null

    /**
     * Abre o microfone do carro e devolve o lado de leitura de um "cano"
     * por onde o áudio (PCM 16 bits, mono, 16 kHz) vai para o reconhecedor.
     * null = sem carro, Android < 13, carro sem a API 5 ou falhou.
     */
    private fun openCarMic(): android.os.ParcelFileDescriptor? {
        if (Build.VERSION.SDK_INT < 33) return null
        val ctx = CarState.carContext ?: return null
        if (!CarState.connected) return null
        return try {
            if (ctx.carAppApiLevel < 5) return null
            val rec = androidx.car.app.media.CarAudioRecord.create(ctx)
            val pipe = android.os.ParcelFileDescriptor.createPipe()
            rec.startRecording()
            carRecord = rec
            carMicOn = true
            carMicPeak = 0
            val out = android.os.ParcelFileDescriptor.AutoCloseOutputStream(pipe[1])
            Thread({
                val buf = ByteArray(androidx.car.app.media.CarAudioRecord.AUDIO_CONTENT_BUFFER_SIZE)
                try {
                    while (carMicOn) {
                        val n = rec.read(buf, 0, buf.size)
                        if (n < 0) break
                        for (i in 0 until n - 1 step 2) {
                            val v = kotlin.math.abs((buf[i + 1].toInt() shl 8) or (buf[i].toInt() and 0xFF))
                            if (v > carMicPeak) carMicPeak = v
                        }
                        if (n > 0) out.write(buf, 0, n)
                    }
                } catch (_: Exception) {
                } finally {
                    runCatching { out.close() }
                }
            }, "uaugo-carmic").start()
            pipe[0]
        } catch (e: Exception) {
            android.util.Log.w("UauGoVoz", "microfone do carro indisponível: ${e.message}")
            stopCarMic()
            null
        }
    }

    private fun stopCarMic() {
        carMicOn = false
        val rec = carRecord ?: return
        carRecord = null
        runCatching { rec.stopRecording() }
    }

    /** Pede o áudio só para a fala (o Spotify pausa ou abaixa) e devolve depois. */
    private fun carFocus(on: Boolean) {
        if (Build.VERSION.SDK_INT < 26) return
        val am = app.getSystemService(Context.AUDIO_SERVICE) as AudioManager
        try {
            if (on) {
                if (focusReq != null) return
                val req = android.media.AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_EXCLUSIVE)
                    .setAudioAttributes(android.media.AudioAttributes.Builder()
                        .setUsage(android.media.AudioAttributes.USAGE_ASSISTANT)
                        .setContentType(android.media.AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build())
                    .setOnAudioFocusChangeListener { }
                    .build()
                focusReq = req
                am.requestAudioFocus(req)
            } else {
                focusReq?.let { am.abandonAudioFocusRequest(it) }
                focusReq = null
            }
        } catch (_: Exception) {}
    }

    private fun first(b: Bundle?): String? =
        b?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull()
            ?.takeIf { it.isNotBlank() }

    private fun finishDestination(text: String?) {
        dest?.destroy()
        dest = null
        stopCarMic()
        carFocus(false)
        if (destHelmet) {
            destHelmet = false
            main.post { helmetMic(false) }
        }
        destResult?.success(text)
        destResult = null
    }

    /** Bipe curto: "pode falar o destino". */
    private fun beep() {
        try {
            val tone = ToneGenerator(AudioManager.STREAM_MUSIC, 80)
            tone.startTone(ToneGenerator.TONE_PROP_BEEP, 150)
            main.postDelayed({ tone.release() }, 400)
        } catch (_: Exception) {}
    }
}
