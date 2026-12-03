// Sentido dos radares que a base não informa (03/12: testador ouviu, na
// Bandeirantes sentido São Paulo, radar da pista contrária).
//
// Encaixa cada radar sem sentido (Pardal, OpenStreetMap e listas das
// prefeituras) na via, pelo motor do UauGo (Valhalla, /locate). Se a via ali
// for de mão única (pista de rodovia duplicada, avenida de mão única), o
// radar ganha o sentido dela. Em mão dupla ou no canteiro entre as pistas,
// fica sem sentido (vale para os dois).
//
// Saída: functions/data/radares-sentido.json ({"lat,lng": graus}), lida pela
// montagem diária (functions/radars.js). Rodar de novo de vez em quando
// (radares novos ficam sem sentido até lá).
//
// Uso (na raiz do projeto, com um motor rodando, ex. o de teste local):
//   MOTOR_URL=http://localhost:8002 node scripts/radares-sentido.js
// Motor da VPS: MOTOR_URL e MOTOR_KEY (cabeçalho X-Motor-Key).

const fs = require("fs");
const path = require("path");
const { loadFixedRadars, loadOsmRadars } = require("../functions/radars");

const URL = (process.env.MOTOR_URL || "http://localhost:8002").replace(/\/$/, "");
const KEY = process.env.MOTOR_KEY || "";
const OUT = path.join(__dirname, "../functions/data/radares-sentido.json");
const BATCH = 20; // service_limits do /locate
const MAX_SNAP = 20; // m: radar mais longe que isso da via não ganha sentido

const angle = (a, b) => Math.abs(((a - b + 540) % 360) - 180);

/** Sentido da via de mão única no ponto, ou null (mão dupla / longe / dúvida). */
function oneWayHeading(loc) {
  const edges = (loc?.edges || []).filter((e) =>
    e.edge?.access?.car !== false && isFinite(e.heading) && isFinite(e.distance));
  if (!edges.length) return null;
  const min = Math.min(...edges.map((e) => e.distance));
  if (min > MAX_SNAP) return null;
  // Arestas tão perto quanto a mais próxima (mão dupla = as duas direções da
  // mesma via; canteiro = as duas pistas).
  const close = edges.filter((e) => e.distance <= min + 3);
  const h = close[0].heading;
  if (close.some((e) => angle(e.heading, h) > 30)) return null;
  return Math.round(h) % 360;
}

async function locate(points) {
  const res = await fetch(`${URL}/locate`, {
    method: "POST",
    headers: { "content-type": "application/json", ...(KEY ? { "X-Motor-Key": KEY } : {}) },
    body: JSON.stringify({
      verbose: true, costing: "auto",
      locations: points.map(([lat, lon]) => ({ lat, lon })),
    }),
  });
  if (!res.ok) throw new Error(`motor HTTP ${res.status}`);
  return res.json();
}

function cityItems() {
  try {
    const j = require("../functions/data/radares-prefeituras.json");
    return j.cidades.flatMap((c) => c.radares.map((r) => r.slice(0, 5)));
  } catch (_) {
    return [];
  }
}

(async () => {
  const items = [...(await loadFixedRadars()).items];
  try {
    items.push(...(await loadOsmRadars()));
  } catch (e) {
    console.log(`OpenStreetMap indisponível (${e.message}); segue com o resto`);
  }
  items.push(...cityItems());
  const keys = new Map();
  for (const r of items) if (r[4] < 0) keys.set(`${r[0]},${r[1]}`, [r[0], r[1]]);
  const pts = [...keys.values()];
  console.log(`${items.length} radares, ${pts.length} posições sem sentido`);
  const out = {};
  let done = 0;
  for (let i = 0; i < pts.length; i += BATCH) {
    const part = pts.slice(i, i + BATCH);
    let res;
    for (let t = 0; t < 3 && !res; t++) {
      try { res = await locate(part); } catch (e) { if (t === 2) throw e; }
    }
    res.forEach((loc, k) => {
      const h = oneWayHeading(loc);
      if (h != null) out[`${part[k][0]},${part[k][1]}`] = h;
    });
    done += part.length;
    if (done % 2000 < BATCH) console.log(`${done}/${pts.length}...`);
  }
  fs.writeFileSync(OUT, JSON.stringify(out));
  console.log(`${Object.keys(out).length} radares ganharam sentido -> ${OUT}`);
})();
