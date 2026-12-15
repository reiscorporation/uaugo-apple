# Segurança das rotas do UauGo: manobras proibidas, contramão e cruzamentos

Criado em 14/12/2026, depois do relato do Ricardo na Av. 13 de Maio (Ribeirão Preto): a rota mandou cruzar o canteiro central onde só se passa pelo retorno.

## O problema

O motor (Valhalla) só obedece ao mapa (OpenStreetMap). O mapa erra de três jeitos:
1. **Canteiro central:** avenida de pista dupla vira duas vias de mão única. A rua transversal ganha um trecho curto por cima do canteiro, e o mapa deixa cruzar onde na rua não dá.
2. **Conversão proibida sem cadastro:** a placa existe na rua, mas a proibição não está no mapa.
3. **Contramão:** rua de mão única marcada como mão dupla, ou sentido trocado pela prefeitura e ainda não atualizado no mapa.

Corrigir caso a caso não escala. A solução é ter 4 camadas que valem para o mapa inteiro.

## As 4 camadas

| # | Camada | Onde | Pega | Estado |
|---|---|---|---|---|
| 1 | Regra automática em cada rota | motor-escolha (`escolha.py`, `travessias()`) | Canteiro (1) e cruzamento de avenida sem semáforo, no mapa todo, na hora | **No ar, 14/12** |
| 2 | Proibições geradas no próprio mapa | `motor/gerar_canteiros.py` + `reconstruir.sh` (mensal) | Canteiro (1) na América do Sul inteira, também no `/route` | Varredura pronta; reconstrução mensal agendada |
| 3 | Motoristas como sensores | `POST /relato` (`relatos.py`) + app | (1), (2) e (3), inclusive mudanças recentes | Servidor no ar; app com a sessão Versão 2 |
| 4 | Placas fotografadas | `motor/mapillary_conferir.py` | (3) contramão, comparando a placa com o sentido do mapa | Script pronto; falta o token do Mapillary |

Além das camadas há o `bloqueios.json` (manual, imediato). Ele é aplicado em todo `/rota` e `/route`.

### Camada 1: regra automática (vale na hora, no mapa todo)
- Para cada rota candidata, o `trace_attributes` informa o tipo de via, se a via cruzada é de mão única e se há semáforo em cada nó.
- **Travessia de canteiro:** um trecho de até 40 m de via menor ligando duas pistas de mão única de avenida (trunk, primary ou secondary), sem semáforo em nenhuma das pontas. Custa 600 s na disputa, e o motor refaz a rota excluindo o ponto (até 4 rodadas, `desvio_travessia`).
- **Cruzamento sem semáforo:** seguir reto atravessando avenida de mão dupla sem semáforo custa 45 s.
- **Rota mais curta:** cada travessia de canteiro conta como 1,5 km a mais.
- Régua de 14/12: 2 de 141 rotas desviaram (+1,3 min e +2,5 min; a do Rio passou a bater com o Google). Aprovadas 64 → 65. O tempo de processamento não mudou.
- Para desligar: `TRAVESSIA=0` no contêiner motor-escolha.

### Camada 2: proibições no mapa (estrutural)
- `gerar_canteiros.py` varre o `.pbf` da América do Sul e cria `no_straight_on` (de transversal, via o trecho do canteiro, para a outra transversal) em toda travessia de canteiro sem semáforo. O resultado vai para `motor/canteiros/canteiros.osc` e `canteiros.csv`.
- Em Ribeirão Preto encontrou 94 travessias, incluindo 6 das 7 da 13 de Maio. A da Rua Laguna tem semáforo no OSM, então foi mantida liberada.
- `reconstruir.sh` (cron na primeira segunda-feira do mês, 00:30) baixa o OSM novo, gera as proibições automáticas, junta com o `restricoes.osc` manual, reconstrói o mapa, testa (`testar_motor.py`) e só então troca. Se os testes falharem, volta o mapa anterior.
- 14/12: os testes de tempo estavam apertados demais (o mapa de 07/12 foi descartado por sair 1 minuto mais rápido). A folga foi corrigida e entrou o teste da Cesário Motta.

### Camada 3: relatos dos motoristas
- `POST /relato {lat, lon, tipo: proibida|desvio, rumo?, aparelho?}` com a chave do motor.
- Por célula de ~30 m, nos últimos 60 dias: 2 aparelhos diferentes com "proibida", ou 5 com "desvio", geram bloqueio automático (`relatos/bloqueios_auto.json`), que passa a valer no `/rota` e no `/route` na hora.
- Revisão: `GET /relato/resumo`, só pela rede interna. Cada célula deve ser conferida e corrigida no OpenStreetMap.
- App: botão "Manobra proibida aqui" e envio automático de "desvio" quando o motorista sai da rota a até 60 m de uma manobra. Pedido feito à sessão Versão 2 em 14/12.

### Camada 4: placas do Mapillary
- `mapillary_conferir.py <cidade> saida.csv`: busca placas de "proibido entrar" com a direção para onde olham e pergunta ao motor (`/locate`) se o mapa deixa andar no sentido proibido. Os casos suspeitos de contramão vão para a lista, com o link da foto.
- Precisa de um token gratuito (mapillary.com/dashboard/developers), gravado pelo Ricardo em `/opt/helpaitech/motor/mapillary.token`.
- Roda dentro da rede do motor: `docker run --rm --network proxy -e VALHALLA=http://valhalla:8002 -v /opt/helpaitech/motor:/w python:3.12-slim python /w/mapillary_conferir.py sao-paulo /w/placas-sp.csv`.

## Rotina
1. **Todo mês (automático):** mapa novo com as proibições automáticas.
2. **Toda semana (manual, ~30 min):** revisar `/relato/resumo` e as listas do Mapillary; corrigir no OSM o que for erro do mapa. O que for urgente entra no `bloqueios.json`.
3. **Caso relatado:** confirmar no mapa, colocar no `bloqueios.json` no mesmo dia e acrescentar um teste em `testar_motor.py`.
