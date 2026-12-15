# Plano: motor de rotas próprio (sair dos serviços pagos do Google)

Decisão do Ricardo (24/10/2026): criar o motor próprio, com cuidado para traçar sempre a melhor rota.

## Por quê
- O mapa exibido no app é grátis; o que custa é **calcular rotas** e **buscar lugares** no Google.
- Motor próprio: **Valhalla** (código aberto) + mapa do **OpenStreetMap**. Tem perfil de **moto**, "evitar área"
  (rodízio), evitar pedágio/rodovias/balsas e manobras em português. Não tem trânsito em tempo real.

## Etapas
| Etapa | O que | Situação |
|---|---|---|
| 1 | Medir o gasto atual com rota/busca | pendente |
| 2 | Montar o Valhalla com o mapa do Brasil (no PC; o servidor só serve) | **feito 25/10** (`E:\UauGo-motor`) |
| 3 | Servidor: Valhalla na VPS (8 GB), app pede ao nosso servidor e cai no Google se falhar | em andamento (02/11): `/opt/helpaitech/motor`, Caddy com chave em `motor.200-141-16-177.sslip.io` |
| 4 | Moto (Marginais) + rodízio (exclude_polygons) no motor próprio | pendente (ver teste) |
| 5 | Busca com Photon, Google como reserva | pendente |
| 6 | Mapa offline (opcional) | pendente |

## Primeiro teste (25/10/2026) — `E:\UauGo-motor\comparacao.txt`
- Distâncias iguais às do Google (±1 km) em Ribeirão→SP, →Campinas, →Pirassununga e Guarulhos→Pinheiros.
- Tempos 10–20% maiores (velocidades padrão, sem trânsito): **calibrar velocidades** antes de usar.
- Moto x carro na Marginal Tietê: inconclusivo; conferir `motorcycle=no` das expressas no OSM.

## Trânsito (decisão 28/10/2026)
- O motor não tem trânsito. Fonte final: **os próprios usuários** (velocidade real de quem está com o app
  aberto em cada trecho, anônima) + **horário típico** aprendido com o tempo (ex.: avenida lenta às 18h).
- **No começo, o Google informa o trânsito** até haver usuários suficientes em cada região: o motor traça o
  caminho e o Google só diz se há lentidão (e, se houver, oferece a rota dele). Menos chamadas que hoje.

## Motor na próxima versão (decisão 02/11/2026)
- O motor traça as rotas e o Google fica com o trânsito: `routeTraffic` a cada 5 min dá cores, tempo real e atraso. Com atraso grande, viagem sozinho pede uma rota ao Google (no máximo a cada 15 min).
- Ainda pelo Google: evitar pedágio, áreas de risco e queda do motor.
- Medição no PC limitado a 2 CPUs (mistura de cidade, estrada e longas, 30% com alternativas): 38 rotas/s com 2 simultâneas, mediana 42 ms, p95 109 ms; com 8 simultâneas, 30 rotas/s e p95 494 ms. Memória 462 MiB depois do teste.
- Medição na VPS (2 vCPU, motor limitado a 1,5 CPU e 2,5 GB, 02/11): 20 a 23 rotas/s; mediana 78 ms com 2 simultâneas e 330 ms com 8 (p95 551 ms), sem erros; 549 MiB de memória; SP→Salvador 164 ms. Teste de 30 s por nível, ainda sem carga longa.

## Calibragem dos desvios (02/11/2026) — `E:/UauGo-motor/calibrar.py`
- 37 viagens contra o Google. `use_tolls` e pedágio não mudam nada; a causa é o peso do tempo. `use_distance` 0,25: moto de 9 para 2 desvios acima de 5%, carro de 9 para 3; caminho igual 72% para 76% (moto), 74% para 77% (carro).
- Terra e ruas menores não aumentam (`terra.py`, 9.700 km: 1,9 km de terra; ruas menores 35 para 38 km).
- Sobram RP→São Carlos (+10 km), RP→Uberaba (+10 km) e, no carro, Guarulhos→Pinheiros (+9 km); cidades ainda têm caminhos diferentes do Google. Tempo: fator fixo 0,82 no app; o certo é calibrar `default_speeds.json` e remontar o mapa.

## Teste no Galaxy + comparação ampla (28/10/2026) — `E:/UauGo-motor/comparacao-2026-10-28.md`
- Galaxy (versão de teste, Wi-Fi de casa) traçou rotas pelo motor. Limite de distância removido
  (`service_limits.*.max_distance` = 100.000 km no `valhalla.json`; moto vinha com 500 km e recusava a Bahia).
- Comparação automática: `python E:/UauGo-motor/comparar.py` (41 viagens: estrada, longas, cidade, sem pedágio).
  - Estrada: distância +3% e tempo +14% em média; erros a corrigir: RP→São Carlos (+24 km),
    RP→Poços de Caldas (+27 km), RP→Franca (+17 km), RP→BH (+27 km).
  - Cidade de Ribeirão: o motor escolhe caminhos piores (USP→Ribeirão Shopping +6 km).
  - Campinas: tempo 70–100% maior (velocidades urbanas baixas demais).
  - **Evitar pedágio não funciona**: no Brasil o OSM marca a rodovia inteira como pedágio (`toll=yes`, ex.:
    SP-330), mas só se paga na praça. `exclude_tolls` dá 561 km (Google: 418 km sem pedágio) e
    `toll_booth_penalty` usa praças do OSM que não batem com as do Google. Caminho: evitar as **nossas praças**
    (tabela de pedágios do app) com `exclude_locations`, sem penalizar a rodovia.
  - A coluna "caminho igual" desta rodada usou o resumo do traçado do Google (corta curvas); o script já usa o
    traçado detalhado nas próximas rodadas.

## Como montar de novo
- Mapa: `https://download.geofabrik.de/south-america/brazil-latest.osm.pbf` em `E:\UauGo-motor\dados`.
- Docker: `ghcr.io/valhalla/valhalla-scripted:latest`, porta 8002, `server_threads=4`
  (com 16 tarefas estourou a memória de 8 GB do Docker). Leva ~6 h neste PC.

## Plano para o motor ficar bom (30/11/2026)
Objetivo do Ricardo: **melhor rota** (sem modo cênico) e **desviar de verdade das áreas de risco**. Quando estiver
bom, o motor vira o padrão (rota, tempo e voz), o que também tira o app das regras do Google que hoje pesam
(voz lendo o texto do Google, rota do Google sobre as nossas ruas no 3D).

| Etapa | O que | Situação |
|---|---|---|
| 1 | **Régua**: ~140 viagens fixas (estrada, longas, cidades sorteadas com semente fixa, trechos que cruzam áreas de risco), nota 0–10 e "aprovada" por viagem. `python E:/UauGo-motor/regua.py <rótulo>` → `E:/UauGo-motor/regua/` | em andamento |
| 2 | **Rotas boas**: velocidades reais por tipo de via (tirar o × 0,82), penalidade de conversões e ruas pequenas na cidade, corrigir os casos feios (classificação de via no OSM), mapa semanal | pendente |
| 3 | **Risco como custo**: na montagem semanal, ruas dentro das áreas de risco ganham velocidade artificial baixa (desvia quando há alternativa razoável, sem limite de 300 áreas); críticas continuam proibidas; 3 alternativas e escolher a mais segura; depois risco dia × noite | pendente |
| 4 | **Pedágio**: evitar as nossas praças (`exclude_locations`), não a rodovia inteira | pendente |
| 5 | **Teste e troca**: UauGo2 no Galaxy → testadores (Google de reserva) → Play quando ≥ 90% aprovadas, nenhuma rota por área de risco evitável e tempo ±10% | pendente |

Aprovada = km até +5% (ou +2 km), tempo ±10% e não cruza mais áreas de risco que a alternativa mais segura do Google.
Termos do Google: resultados do Google na régua ficam no máximo 30 dias (cache e relatórios .md apagados sozinhos);
o `.json` guarda só números do motor. Uso interno. O antigo `E:/UauGo-motor/google_cache.json` (02/11) vence em 02/12.

## 08/12/2026 — Escolha por pontuação (/rota) e faixas

Regras do Ricardo, no serviço `motor-escolha` da VPS (fonte: vps-helpaitech/motor/escolha; protótipo e régua em E:/UauGo-motor/escolha.py, `ESCOLHA=1 python regua.py`):
- **Mais rápida:** candidatas = rota + 2 alternativas, variante "avenidas" (maneuver_penalty 30), variante sem risco e até 3 desvios só das áreas que a rota cruza. Entram as que ficam até 90 s acima da mais rápida (as que desviam de risco: até 8 min / 25%). Ganha a de menor custo extra: 15 s por semáforo (exceto vias em onda_verde.json), 20 s por km fora de avenida principal, 120 s por área de risco, 4 s por manobra e 0,5 s por segundo a mais.
- **Mais curta:** shortest; cada área de risco vale 250 m a mais; só troca por outra até 300 m / 3% mais longa se ganhar 3 min.
- **Risco vira custo**, não proibição (o /route antigo fica de reserva no app).
- **Tempo:** +6 s por semáforo (régua: 69 → 76 de 141 dentro de ±10%).
- **Conversões:** valem as proibições do mapa e as nossas (restricoes.osc). Avenidas com canteiro são duas pistas, então o retorno e a volta no quarteirão já entram no caminho.
- **Faixas:** o /rota põe `lanes` na manobra quando o mapa tem faixas (dado raro no Brasil). O app fala "Fique na faixa da ..." no aviso de longe; sem o dado, usa o lado da manobra.
- **Régua:** 56 → 63/141 aprovadas. SP: km +19% → −0,4%, riscos 46 → 205 (o Google cruza 141). Trechos de risco: 11 → 30 áreas (Google 58), km +37% → +21%. BH: km +18% → +7,5%.
- **08/12, risco em SP:** peso de risco 120 → 180 s por área, folga das rotas que desviam do risco até 9 min / 30%, 5 rodadas de desvio pontual. SP: 205 → 153 áreas (Google 141), km +2,9% e tempo +7% contra o Google. Estrada: 16 → 17 aprovadas. Resposta do /rota até 1,1 s nas viagens pesadas de SP. Com peso 240 o ganho é mínimo (134 × 136 no teste só de SP).
- **08/12, tempo RP/Campinas:** a média alta vinha de poucas viagens (medianas: RP +5%, Campinas +9%). Causas: (1) vias de serviço sem subtipo (marginais, acessos longos) a ~14 km/h no motor, real ~35 → tempo mostrado usa fator 0,4 nesses trechos (tempo dentro de ±10%: 73 → 77); a correção NÃO entra na disputa (com ela, as marginais viravam atalho e o km subia +10% em Campinas/BH); (2) falha no mapa OSM: falta ligação perto de (-21.19368, -47.76453), Ribeirão Preto leste (motor 14,5 km × 8,6 do Google mesmo no "mais curta"), e perto de (-23.43188, -46.70672), SP norte (12,9 × 7,9). Corrigir no OSM. Fator único por tipo de via piorou na validação cruzada (69 → 63), não usar. Régua: 67/141 (RP 8 de 12).
- **08/12, tempo no Rio:** o motor dava −16% × Google nas avenidas do Rio (as viagens por via expressa já batiam). Semáforos mal mapeados não explicam: RP tem poucos e sai +14%. Agora o tempo mostrado multiplica as avenidas (primary/secondary/trunk/tertiary) por 1,25 quando saída e chegada estão na região do Rio (REGIOES em escolha.py). Média −15% → −4%, pior erro 30% → 17%, aprovadas 4 → 4. Em BH, SP, Curitiba, Campinas e RP qualquer fator piora: não estender sem medir. Correção de verdade = trânsito ao vivo.

## 13/12 — Rodovia entre cidades e evitar bairros

- Viagem para outra cidade (mais de 25 km em linha reta): entra a rota "rodovia", que pega logo a rodovia, com folga de 4% do tempo (no máximo 5 min). Não entra se o usuário pediu para evitar rodovias.
- Rua de bairro (residencial, de lazer, serviço, sem classificação em área urbana) no meio do caminho custa 60 s/km. Os primeiros e os últimos 800 m não contam. Novas rotas candidatas: "circulavel" e "arterial" (rua local só até 1,2 km das pontas; `hierarchy_limits.allow_modification` ligado no valhalla.json, com cópia em valhalla.json.bak-antes-hierarquia-1212).
- Rota mais curta: cada km de bairro conta 0,15 km a mais.
- Régua: km de bairro no meio da rota caiu (estrada 3,5→2,0; Curitiba 1,8→0,2; Campinas 14,1→12,2; RP 13,0→11,2; SP 11,1→9,8). Tempo igual, km +<1%. Aprovadas 67→64/141, porque o Google às vezes corta pelo bairro.
- Desligar: REGRAS_1212=0 no serviço motor-escolha.

## 14/12 — Bloqueio de manobras proibidas (Av. 13 de Maio, RP)

- Relato do Ricardo: a rota mandou cruzar direto a Av. 13 de Maio, onde só se cruza pelo retorno.
- Causa: no OpenStreetMap, 7 ruas cruzam o canteiro central da avenida (Cesário Motta, Laguna, Itapura, Iguape, Guarujá, Cravinhos, Itapira). O motor usava esses trechos para cruzar direto.
- Correção: o serviço /rota passou a ler `bloqueios.json`. Cada ponto da lista entra como `exclude_locations` em todo pedido ao motor. Se a saída ou a chegada cair em cima de um bloqueio, o pedido segue sem bloqueio. Ao relatar um caso novo, basta acrescentar um ponto à lista e refazer o contêiner.
- Teste no /rota: cruzar pela Cesário Motta passou de 64 m direto para 2,4 km com retorno. A avenida em si continua liberada.
- Falta corrigir o OSM na fonte. O bloqueio local vale até a próxima atualização do mapa.
- 14/12 (pedido da sessão Versão 2): o /route também passa pelo motor-escolha, com os bloqueios aplicados. O app usa o /route de reserva e na linha "à frente". O Caddy manda para `motor-escolha:8003 valhalla:8002` com `lb_policy first` e `request_buffers`. Se o motor-escolha cair, o pedido vai direto ao motor (testado: 0,3 s). Backup: motor.caddy.bak-antes-route-1214.
