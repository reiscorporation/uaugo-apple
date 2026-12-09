// ============================================================================
// rota_biker.js — Monumentos da Rota Biker (site oficial monumentobikers.com.br)
//
// O que faz: Lê a página de monumentos do site (número, local, cidade, UF e se
//   ainda está em construção) e o mapa oficial do Google Meu Mapas que o site
//   mostra (coordenadas). Junta os dois pelo número do monumento.
// Por quê: No OpenStreetMap só ~35 dos quase 50 monumentos estão cadastrados,
//   e a maioria como "obra de arte", que o "Na rota" não mostra (09/12).
// Reserva: se o site ou o mapa falharem, usa rota_biker.json (última lista
//   boa, gravada com o código).
// Onde mexer: Mudou o endereço do mapa? Atualize MAPA_KML.
// ============================================================================

const fs = require("fs");
const path = require("path");

const PAGINA = "https://monumentobikers.com.br/monumentos/";
const MAPA_KML = "https://www.google.com/maps/d/kml?mid=1ZHPck3Yykbhc8M1GYPrCcKf5pajiTvk&forcekml=1";
const RESERVA = path.join(__dirname, "rota_biker.json");

const UFS = new Set(("AC AL AM AP BA CE DF ES GO MA MG MS MT PA PB PE PI PR RJ RN RO RR RS SC SE SP TO").split(" "));

function limpa(s) {
  return String(s || "")
    .replace(/<!\[CDATA\[|\]\]>/g, "")
    .replace(/&amp;/g, "&").replace(/&#0?39;|&#8217;/g, "'").replace(/&quot;/g, '"')
    .replace(/&#8211;|&ndash;/g, "–").replace(/&nbsp;/g, " ")
    .replace(/&#(\d+);/g, (_, n) => String.fromCharCode(+n))
    .replace(/\s+/g, " ").trim();
}

/** Texto visível da página, uma linha por bloco. */
function linhas(html) {
  return html
    .replace(/<(script|style)[^>]*>[\s\S]*?<\/\1>/gi, " ")
    .replace(/<[^>]+>/g, "\n")
    .split("\n").map(limpa).filter(Boolean);
}

/**
 * Página de monumentos -> { n: { local, cidade, uf, obra } }. Cada monumento
 * vem em duas linhas: "13. Rota 513" e "Ponta Grossa – PR" (às vezes com
 * "- Em construção" no fim).
 */
function lerPagina(html) {
  const ls = linhas(html);
  const out = {};
  for (let i = 0; i < ls.length - 1; i++) {
    const m = /^(\d{1,3})\s*[.\-–]\s*(.+)$/.exec(ls[i]);
    if (!m) continue;
    const n = +m[1];
    let lugar = ls[i + 1];
    const obra = /em constru/i.test(lugar) || /em constru/i.test(m[2]);
    lugar = lugar.replace(/\s*[-–]?\s*em constru[cç][aã]o\s*$/i, "").trim();
    // "Cidade – UF", "Cidade - UF", "Cidade SP", "Katueté – Paraguai"
    const u = /^(.*?)[\s\-–]+([A-Z]{2}|Paraguai)\s*$/i.exec(lugar);
    if (!u) continue;
    const uf = /paraguai/i.test(u[2]) ? "PY" : u[2].toUpperCase();
    if (uf !== "PY" && !UFS.has(uf)) continue;
    let cidade = u[1].replace(/[\s\-–]+$/, "").trim();
    // "Passeio Subterrâneo - Ametista do Sul": a cidade é o último pedaço.
    if (/ [-–] /.test(cidade)) cidade = cidade.split(/ [-–] /).pop().trim();
    out[n] = { local: limpa(m[2]).replace(/\s*[-–]\s*em constru[cç][aã]o\s*$/i, ""), cidade, uf, obra };
    i++;
  }
  return out;
}

/** Mapa (KML) -> { n: { nome, lat, lng } }. */
function lerMapa(kml) {
  const out = {};
  for (const pm of kml.match(/<Placemark>[\s\S]*?<\/Placemark>/g) || []) {
    const nome = limpa((/<name>([\s\S]*?)<\/name>/.exec(pm) || [])[1]);
    const c = /<coordinates>\s*([-\d.]+),([-\d.]+)/.exec(pm);
    const m = /^(\d{1,3})\s*[-–.]\s*(.+)$/.exec(nome);
    if (!m || !c) continue;
    out[+m[1]] = { nome: m[2].trim(), lat: +c[2], lng: +c[1] };
  }
  return out;
}

/** Cidade escrita errada no site (a coordenada do mapa é que vale). */
const CIDADE_CERTA = { 36: "Abadiânia" };

/** "MAR & SOL PRAIA HOTEL" -> "Mar & Sol Praia Hotel" (só se tudo maiúsculo). */
function titulo(s) {
  if (s !== s.toUpperCase()) return s;
  return s.toLowerCase().replace(/(^|[\s\-–(])(\p{L})/gu, (_, a, b) => a + b.toUpperCase())
    .replace(/ (De|Da|Do|Das|Dos|E|Com) /g, (x) => x.toLowerCase());
}

/** Junta página e mapa: só os que têm coordenada e cidade/UF. */
function juntar(pagina, mapa) {
  const lista = [];
  for (const k of Object.keys(mapa)) {
    const n = +k, p = pagina[n], m = mapa[n];
    if (!p || !isFinite(m.lat) || !isFinite(m.lng)) continue;
    lista.push({ n, local: titulo(p.local || m.nome), cidade: CIDADE_CERTA[n] || p.cidade, uf: p.uf,
      obra: p.obra, lat: m.lat, lng: m.lng });
  }
  return lista.sort((a, b) => a.n - b.n);
}

async function baixar(url) {
  const r = await fetch(url, { headers: { "User-Agent": "Mozilla/5.0 (UauGo turismo)" } });
  if (!r.ok) throw new Error(`${url}: HTTP ${r.status}`);
  return r.text();
}

/** Lista atual do site; se falhar (ou vier pequena demais), a reserva. */
async function monumentos(log = console.log) {
  try {
    const [html, kml] = await Promise.all([baixar(PAGINA), baixar(MAPA_KML)]);
    const lista = juntar(lerPagina(html), lerMapa(kml));
    if (lista.length >= 30) {
      log(`Rota Biker: ${lista.length} monumentos do site`);
      return lista;
    }
    log(`Rota Biker: só ${lista.length} no site, usando a reserva`);
  } catch (e) {
    log(`Rota Biker: site falhou (${e.message}), usando a reserva`);
  }
  return JSON.parse(fs.readFileSync(RESERVA, "utf8"));
}

/**
 * Monumentos do estado como elementos no formato do Overpass (entram no
 * mesmo compact() das atrações). O do Paraguai vai junto do PR (fronteira).
 */
function elementosDoEstado(lista, uf) {
  return lista
    .filter((m) => m.uf === uf || (uf === "PR" && m.uf === "PY"))
    .map((m) => ({
      type: "node",
      lat: m.lat,
      lon: m.lng,
      tags: {
        tourism: "attraction",
        name: `Monumento Rota Biker ${m.n} – ${m.local}`,
        "addr:city": m.cidade,
        website: PAGINA,
        description: m.obra
          ? `Monumento n.${m.n} da Rota Biker (em construção, ainda sem carimbo), junto de ${m.local}, ${m.cidade}/${m.uf}.`
          : `Monumento n.${m.n} da Rota Biker, junto de ${m.local}, em ${m.cidade}/${m.uf}. Tem carimbo do passaporte.`,
      },
    }));
}

/** Monumentos da Rota Biker que o OpenStreetMap já tem (ficam os do site). */
function ehMonumentoOsm(e) {
  const t = e.tags || {};
  return /^monumento (da rota )?biker\b/i.test(t.name || "") || /rota biker/i.test(t.description || "");
}

module.exports = { monumentos, elementosDoEstado, ehMonumentoOsm, lerPagina, lerMapa, juntar };
