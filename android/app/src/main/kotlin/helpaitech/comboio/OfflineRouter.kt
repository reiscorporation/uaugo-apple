package helpaitech.comboio

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * Canal "uaugo/offline_route": rota calculada no celular, SÓ sem internet
 * (quem decide é o Dart: services/offline_route_service.dart).
 *   route {config, request} -> JSON do Valhalla;  close -> solta os quadros.
 * Um motor por processo (celular e carro usam o mesmo), numa linha própria.
 */
class OfflineRouter(messenger: BinaryMessenger) {
    companion object {
        private val worker = Executors.newSingleThreadExecutor()
        private var actor: OfflineActor? = null
        private var actorConfig: String? = null
    }

    private val main = Handler(Looper.getMainLooper())

    init {
        MethodChannel(messenger, "uaugo/offline_route").setMethodCallHandler { call, result ->
            val config = call.argument<String>("config")
            val request = call.argument<String>("request")
            when (call.method) {
                "route" -> if (config == null || request == null) {
                    result.error("args", "config/request", null)
                } else run(result) {
                    if (actorConfig != config) {
                        actor?.close(); actor = null
                        actor = OfflineActor(config); actorConfig = config
                    }
                    actor!!.route(request)
                }
                "close" -> run(result) { actor?.close(); actor = null; actorConfig = null; null }
                else -> result.notImplemented()
            }
        }
    }

    // Throwable: aparelho sem a biblioteca do processador dá UnsatisfiedLinkError.
    private fun run(result: MethodChannel.Result, work: () -> String?) = worker.execute {
        try {
            val r = work()
            main.post { result.success(r) }
        } catch (e: Throwable) {
            main.post { result.error("motor", e.toString(), null) }
        }
    }
}
