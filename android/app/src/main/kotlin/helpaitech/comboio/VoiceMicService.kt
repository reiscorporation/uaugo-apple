// ============================================================================
// VoiceMicService.kt — Microfone com o celular bloqueado (23/12)
//
// O que faz: Mantém o microfone valendo para o "UauGo, ..." com a tela
//   apagada (Android Auto, celular no bolso). O Android 11+ corta o microfone
//   de quem não está na tela, a não ser que haja um serviço de primeiro plano
//   do tipo "microphone", com aviso fixo. Este serviço é só esse aviso: quem
//   ouve é o VoiceCommands.kt, e o áudio não é gravado nem enviado.
//   Só roda com os comandos de voz ligados pelo piloto e a escuta ativa.
// Limite do Android 14+: só pode ser LIGADO com o app na tela. Ligado antes de
//   bloquear, continua valendo; por isso a MainActivity tenta de novo ao abrir.
// Quem usa: VoiceCommands.kt (liga/desliga), MainActivity.kt (onResume).
// ============================================================================

package helpaitech.comboio

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.util.Log

class VoiceMicService : Service() {

    companion object {
        private const val CHANNEL = "uaugo_mic"
        private const val ID = 4712

        /** O aviso está no ar: o microfone vale com a tela apagada. */
        @Volatile var active = false
            private set

        /** Deveria estar ligado (a escuta contínua está ativa). */
        @Volatile private var wanted = false

        /**
         * Liga (ou tenta de novo). startService, e não startForegroundService:
         * se o Android recusar o microfone (app fora da tela), o segundo
         * derrubaria o app; este só deixa a escuta como era antes.
         */
        fun start(ctx: Context) {
            wanted = true
            if (active) return
            try {
                ctx.startService(Intent(ctx, VoiceMicService::class.java))
            } catch (e: Exception) {
                Log.w("UauGoVoz", "microfone em 2º plano não ligou: ${e.message}")
            }
        }

        /** App voltou para a tela: liga se antes o Android não deixou. */
        fun retry(ctx: Context) { if (wanted && !active) start(ctx) }

        fun stop(ctx: Context) {
            wanted = false
            runCatching { ctx.stopService(Intent(ctx, VoiceMicService::class.java)) }
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (!wanted) { stopSelf(); return START_NOT_STICKY }
        try {
            if (Build.VERSION.SDK_INT >= 30) {
                startForeground(ID, notification(), ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
            } else {
                startForeground(ID, notification())
            }
            active = true
            Log.i("UauGoVoz", "microfone em 2º plano ligado")
        } catch (e: Exception) {
            Log.w("UauGoVoz", "microfone em 2º plano recusado: ${e.message}")
            stopSelf()
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        active = false
        super.onDestroy()
    }

    /** App arrastado para fora sem o carro: não fica ouvindo sozinho. */
    override fun onTaskRemoved(rootIntent: Intent?) {
        if (!CarState.connected) stop(this)
    }

    private fun notification(): Notification {
        val lang = resources.configuration.locales[0].language
        fun tx(en: String, pt: String, es: String) = when (lang) { "pt" -> pt; "es" -> es; else -> en }
        val b = if (Build.VERSION.SDK_INT >= 26) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(CHANNEL, tx("Voice commands", "Comandos de voz", "Comandos de voz"),
                    NotificationManager.IMPORTANCE_LOW))
            Notification.Builder(this, CHANNEL)
        } else {
            @Suppress("DEPRECATION") Notification.Builder(this)
        }
        val open = packageManager.getLaunchIntentForPackage(packageName)?.let {
            PendingIntent.getActivity(this, 0, it, PendingIntent.FLAG_IMMUTABLE)
        }
        return b.setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setContentTitle(tx("Listening for \"UauGo\"", "Ouvindo \"UauGo\"", "Escuchando \"UauGo\""))
            .setContentText(tx("Voice commands are on. Audio is not recorded.",
                "Comandos de voz ligados. O áudio não é gravado.",
                "Comandos de voz activados. El audio no se graba."))
            .setContentIntent(open)
            .setOngoing(true)
            .build()
    }
}
