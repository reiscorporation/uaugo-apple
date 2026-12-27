package helpaitech.comboio;

import com.valhalla.valhalla.ValhallaActor;

/**
 * Motor de rotas (Valhalla) dentro do celular, 27/12. Em Java porque a classe
 * de texto cru da biblioteca é "internal" para o Kotlin; assim o app recebe o
 * mesmo JSON do servidor, sem os modelos dela. Sem cliente de internet (null):
 * só lê os quadros baixados.
 */
final class OfflineActor {
    private final ValhallaActor actor;

    OfflineActor(String configPath) {
        actor = new ValhallaActor(configPath, null);
    }

    String route(String request) {
        return actor.route(request);
    }

    void close() {
        actor.close();
    }
}
