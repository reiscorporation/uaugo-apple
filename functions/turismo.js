/**
 * "Na rota": atrações turísticas e postos famosos entre motociclistas, por
 * estado, a partir do OpenStreetMap (ODbL) via Overpass. Preços de
 * combustível por posto da pesquisa semanal da ANP (dados abertos).
 *
 * Saída, por estado:
 *   public/turismo/<UF>.json.gz = { v, uf, a, f }
 *     a = atrações: [lat*1e5, lng*1e5, tipo, nome, extras]
 *         tipo: museum, attraction, viewpoint, zoo, theme_park, gallery,
 *               aquarium, waterfall, cave, beach, peak, historic, park
 *         extras (só o que existir): w = artigo da Wikipédia ("pt:Título"),
 *               q = Wikidata (Q123), i = foto (URL ou "File:..."),
 *               s = site, h = horário, d = descrição, c = cidade
 *     f = postos: [lat*1e5, lng*1e5, rede, nome, extras]
 *         rede = parada famosa entre motociclistas (Graal, Frango Assado...)
 *               ou "" para posto de bandeira comum
 *         extras: b = bandeira, r = rua, n = número, c = cidade, x = 1 se tem
 *               restaurante/lanchonete no OSM
 *   public/combustivel/<UF>.json.gz = { v, uf, semana, p, c }
 *     p = postos da ANP: [nome, rua, número, bairro, cidade, bandeira,
 *         { produto: preço }, data, cnpj]
 *     c = cadastro de todos os postos autorizados pela ANP (dados abertos,
 *         03/12): [razão social, cnpj, rua, número, bairro, cep, cidade,
 *         bandeira (distribuidora), autorização, autorizado desde]
 */

const zlib = require("zlib");
const rotaBiker = require("./rota_biker");

const UFS = ["AC", "AL", "AM", "AP", "BA", "CE", "DF", "ES", "GO", "MA", "MG",
  "MS", "MT", "PA", "PB", "PE", "PI", "PR", "RJ", "RN", "RO", "RR", "RS", "SC",
  "SE", "SP", "TO"];

/**
 * 10/12: demais países da América do Sul, um arquivo por país
 * ("pais_AR"...). O prefixo evita choque com as UFs (PE = Pernambuco e Peru).
 * O app escolhe o arquivo pelo bbox, como faz com os estados.
 */
const PAISES = {
  AR: '["ISO3166-1"="AR"][admin_level=2]', BO: '["ISO3166-1"="BO"][admin_level=2]',
  CL: '["ISO3166-1"="CL"][admin_level=2]', CO: '["ISO3166-1"="CO"][admin_level=2]',
  EC: '["ISO3166-1"="EC"][admin_level=2]', GY: '["ISO3166-1"="GY"][admin_level=2]',
  PE: '["ISO3166-1"="PE"][admin_level=2]', PY: '["ISO3166-1"="PY"][admin_level=2]',
  SR: '["ISO3166-1"="SR"][admin_level=2]', UY: '["ISO3166-1"="UY"][admin_level=2]',
  VE: '["ISO3166-1"="VE"][admin_level=2]', GF: '["ISO3166-2"="FR-973"]',
};
const REGIOES = [...UFS, ...Object.keys(PAISES).map((c) => `pais_${c}`)];

/** Filtro Overpass da área: estado do Brasil ou país vizinho. */
function areaDe(uf) {
  return uf.startsWith("pais_") ? PAISES[uf.slice(5)] : `["ISO3166-2"="BR-${uf}"][admin_level=4]`;
}

const OVERPASS = [
  "https://overpass-api.de/api/interpreter",
  "https://overpass.kumi.systems/api/interpreter",
];

/**
 * Redes e pontos de parada conhecidos de quem viaja de moto. O primeiro item
 * é o nome mostrado no app; o segundo, como aparece no nome/marca do OSM.
 */
const REDES = [
  ["Graal", /graal/i],
  ["Frango Assado", /frango assado/i],
  ["Rodoserv", /rodoserv/i],
  ["Sinuelo", /sinuelo/i],
  ["Buffon", /buffon/i],
  ["Arco-Íris", /arco[- ]?[íi]ris/i],
  ["Petrobras Premmia", /premmia/i],
  ["Ponto do motociclista", /moto ?(point|clube|ponto)|motociclista|bikers?\b/i],
];

function query(uf) {
  return `[out:json][timeout:900];
area${areaDe(uf)}->.a;
(
  nwr["tourism"~"^(attraction|museum|viewpoint|zoo|theme_park|gallery|aquarium)$"]["name"](area.a);
  nwr["natural"~"^(waterfall|cave_entrance|peak)$"]["name"](area.a);
  nwr["natural"="beach"]["name"](area.a);
  nwr["historic"]["name"]["wikidata"](area.a);
  nwr["leisure"~"^(park|nature_reserve)$"]["name"]["wikidata"](area.a);
  nwr["boundary"="protected_area"]["name"]["wikidata"](area.a);
  nwr["amenity"="fuel"](area.a);
);
out center tags;`;
}

async function fetchUf(uf) {
  let last;
  for (let round = 0; round < 3; round++) {
    if (round > 0) await new Promise((r) => setTimeout(r, 20000 * round));
    for (const url of OVERPASS) {
      try {
        const res = await fetch(url, {
          method: "POST",
          headers: {
            "content-type": "application/x-www-form-urlencoded",
            "user-agent": "UauGo/1.0 (app de viagens; contato HelpAITech)",
          },
          body: "data=" + encodeURIComponent(query(uf)),
          signal: AbortSignal.timeout(1000000),
        });
        if (!res.ok) throw new Error(`HTTP ${res.status}`);
        return (await res.json()).elements || [];
      } catch (e) {
        last = e;
      }
    }
  }
  throw last;
}

/** Tipo da atração (null = não é atração). */
function kindOf(t) {
  if (t.tourism && /^(attraction|museum|viewpoint|zoo|theme_park|gallery|aquarium)$/.test(t.tourism)) {
    return t.tourism;
  }
  if (t.natural === "waterfall") return "waterfall";
  if (t.natural === "cave_entrance") return "cave";
  if (t.natural === "beach") return "beach";
  if (t.natural === "peak") return t.wikidata || t.tourism ? "peak" : null;
  if (t.historic && t.wikidata) return "historic";
  if ((t.leisure || t.boundary) && t.wikidata) return "park";
  return null;
}

/** Rede famosa do posto (null = posto comum, fica de fora). */
function redeOf(t) {
  const txt = `${t.name || ""} ${t.brand || ""} ${t.operator || ""} ${t["name:pt"] || ""}`;
  for (const [nome, re] of REDES) if (re.test(txt)) return nome;
  return null;
}

/** Junta as atrações e os postos famosos de um estado. */
function compact(elements) {
  const a = [], f = [];
  const seen = new Set();
  for (const e of elements) {
    const t = e.tags || {};
    const lat = e.lat ?? e.center?.lat, lng = e.lon ?? e.center?.lon;
    if (!isFinite(lat) || !isFinite(lng)) continue;
    const name = (t["name:pt"] || t.name || t["name:es"] || "").trim();
    const p = [Math.round(lat * 1e5), Math.round(lng * 1e5)];
    if (t.amenity === "fuel") {
      // Famosos primeiro no app; os demais só se têm bandeira ou nome.
      const rede = redeOf(t) || "";
      if (!rede && !t.brand && !t.name) continue;
      const x = {};
      if (t.brand) x.b = t.brand;
      if (t["addr:street"]) x.r = t["addr:street"];
      if (t["addr:housenumber"]) x.n = t["addr:housenumber"];
      if (t["addr:city"]) x.c = t["addr:city"];
      if (/restaurant|fast_food|cafe/.test(`${t.amenity} ${t.shop || ""} ${t["fuel:services"] || ""}`) ||
        t.restaurant === "yes" || t.food === "yes") x.x = 1;
      f.push([...p, rede, name || rede || t.brand, x]);
      continue;
    }
    const kind = kindOf(t);
    if (!kind || !name) continue;
    // Mesmo lugar marcado como ponto e como área: fica um só.
    const key = `${name.toLowerCase()}|${Math.round(lat * 200)}|${Math.round(lng * 200)}`;
    if (seen.has(key)) continue;
    seen.add(key);
    const x = {};
    if (t.wikipedia) x.w = t.wikipedia;
    if (t.wikidata) x.q = t.wikidata;
    if (t.image || t.wikimedia_commons) x.i = t.image || t.wikimedia_commons;
    if (t.website || t["contact:website"]) x.s = t.website || t["contact:website"];
    if (t.opening_hours) x.h = t.opening_hours;
    if (t.description || t["description:pt"]) x.d = (t["description:pt"] || t.description).slice(0, 300);
    if (t["addr:city"]) x.c = t["addr:city"];
    a.push([...p, kind, name, x]);
  }
  a.sort((m, n) => m[0] - n[0] || m[1] - n[1]);
  f.sort((m, n) => m[0] - n[0] || m[1] - n[1]);
  const box = [Infinity, Infinity, -Infinity, -Infinity];
  for (const [la, ln] of [...a, ...f]) {
    box[0] = Math.min(box[0], la / 1e5); box[1] = Math.min(box[1], ln / 1e5);
    box[2] = Math.max(box[2], la / 1e5); box[3] = Math.max(box[3], ln / 1e5);
  }
  return { a, f, bbox: a.length || f.length ? box.map((v) => +v.toFixed(2)) : null };
}

/** Atualiza os estados mais antigos (mais de 25 dias) até acabar o tempo. */
async function buildTurismo({ previous = {}, save, budgetMs = 1500000, log = console.log }) {
  const ufs = { ...(previous.ufs || {}) };
  const start = Date.now();
  const old = 25 * 24 * 3600 * 1000;
  const due = REGIOES
    .filter((uf) => !ufs[uf] || Date.now() - (ufs[uf].version || 0) > old)
    .sort((x, y) => (ufs[x]?.version || 0) - (ufs[y]?.version || 0));
  let changed = 0;
  // 09/12: monumentos da Rota Biker vêm do site oficial (o OpenStreetMap só
  // tem parte deles); os do OSM saem para não repetir.
  const biker = due.length ? await rotaBiker.monumentos(log) : [];
  for (const uf of due) {
    if (Date.now() - start > budgetMs) break;
    try {
      const osm = (await fetchUf(uf)).filter((e) => !rotaBiker.ehMonumentoOsm(e));
      const { a, f, bbox } = compact([...osm, ...rotaBiker.elementosDoEstado(biker, uf)]);
      const gz = zlib.gzipSync(JSON.stringify({ v: 1, uf, a, f }), { level: 9 });
      await save("turismo", uf, gz);
      ufs[uf] = { ...(ufs[uf] || {}), bbox, atracoes: a.length, postos: f.length, version: Date.now(), bytes: gz.length };
      changed++;
      log(`Turismo ${uf}: ${a.length} atrações, ${f.length} postos, ` +
        `${f.filter((x) => x[2]).length} famosos (${(gz.length / 1024).toFixed(0)} KB)`);
    } catch (e) {
      log(`Turismo ${uf}: falhou (${e.message})`);
    }
    await new Promise((r) => setTimeout(r, 5000)); // respeita o Overpass
  }
  return { ufs, changed };
}

/* ------------------------- Preços da ANP ------------------------- */

// 03/12: a ANP mudou a página de ".../precos/" para ".../arquivos-precos/"
// (a antiga dá 404). Tenta a nova e, se sumir, a antiga.
const ANP_PAGES = [
  "https://www.gov.br/anp/pt-br/assuntos/precos-e-defesa-da-concorrencia/arquivos-precos/" +
    "levantamento-de-precos-de-combustiveis-ultimas-semanas-pesquisadas",
  "https://www.gov.br/anp/pt-br/assuntos/precos-e-defesa-da-concorrencia/precos/" +
    "levantamento-de-precos-de-combustiveis-ultimas-semanas-pesquisadas",
];

const UF_NOME = {
  "ACRE": "AC", "ALAGOAS": "AL", "AMAZONAS": "AM", "AMAPA": "AP", "BAHIA": "BA",
  "CEARA": "CE", "DISTRITO FEDERAL": "DF", "ESPIRITO SANTO": "ES", "GOIAS": "GO",
  "MARANHAO": "MA", "MINAS GERAIS": "MG", "MATO GROSSO DO SUL": "MS",
  "MATO GROSSO": "MT", "PARA": "PA", "PARAIBA": "PB", "PERNAMBUCO": "PE",
  "PIAUI": "PI", "PARANA": "PR", "RIO DE JANEIRO": "RJ",
  "RIO GRANDE DO NORTE": "RN", "RONDONIA": "RO", "RORAIMA": "RR",
  "RIO GRANDE DO SUL": "RS", "SANTA CATARINA": "SC", "SERGIPE": "SE",
  "SAO PAULO": "SP", "TOCANTINS": "TO",
};

/** Código curto de cada produto (o app mostra gasolina primeiro). */
const PRODUTO = {
  "GASOLINA COMUM": "g", "GASOLINA ADITIVADA": "ga", "ETANOL": "e",
  "DIESEL": "d", "DIESEL S10": "d10", "GNV": "gnv",
};

const semAcento = (s) => s.normalize("NFD").replace(/[̀-ͯ]/g, "").toUpperCase().trim();

/** Lê um .xlsx (zip) sem biblioteca: devolve as linhas da 1ª planilha. */
function readXlsx(buf) {
  // Diretório central do zip.
  let eocd = buf.length - 22;
  while (eocd >= 0 && buf.readUInt32LE(eocd) !== 0x06054b50) eocd--;
  if (eocd < 0) throw new Error("xlsx inválido");
  const count = buf.readUInt16LE(eocd + 10);
  let p = buf.readUInt32LE(eocd + 16);
  const files = {};
  for (let i = 0; i < count; i++) {
    const method = buf.readUInt16LE(p + 10);
    const csize = buf.readUInt32LE(p + 20);
    const nlen = buf.readUInt16LE(p + 28), xlen = buf.readUInt16LE(p + 30), clen = buf.readUInt16LE(p + 32);
    const local = buf.readUInt32LE(p + 42);
    const name = buf.toString("utf8", p + 46, p + 46 + nlen);
    const lnlen = buf.readUInt16LE(local + 26), lxlen = buf.readUInt16LE(local + 28);
    const data = buf.subarray(local + 30 + lnlen + lxlen, local + 30 + lnlen + lxlen + csize);
    files[name] = () => (method === 8 ? zlib.inflateRawSync(data) : data).toString("utf8");
    p += 46 + nlen + xlen + clen;
  }
  const unxml = (s) => s.replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, "\"")
    .replace(/&apos;/g, "'").replace(/&amp;/g, "&");
  const strings = [];
  const ss = files["xl/sharedStrings.xml"] ? files["xl/sharedStrings.xml"]() : "";
  for (const si of ss.matchAll(/<si>([\s\S]*?)<\/si>/g)) {
    strings.push(unxml([...si[1].matchAll(/<t[^>]*>([\s\S]*?)<\/t>/g)].map((m) => m[1]).join("")));
  }
  const sheet = files["xl/worksheets/sheet1.xml"]();
  const col = (ref) => {
    let n = 0;
    for (const ch of ref.replace(/\d+/g, "")) n = n * 26 + ch.charCodeAt(0) - 64;
    return n - 1;
  };
  const rows = [];
  for (const r of sheet.matchAll(/<row[^>]*>([\s\S]*?)<\/row>/g)) {
    const row = [];
    for (const c of r[1].matchAll(/<c r="([A-Z]+\d+)"([^>]*?)(?:\/>|>([\s\S]*?)<\/c>)/g)) {
      const v = (c[3] || "").match(/<v>([\s\S]*?)<\/v>/)?.[1];
      const inline = (c[3] || "").match(/<t[^>]*>([\s\S]*?)<\/t>/)?.[1];
      let val = v ?? (inline != null ? unxml(inline) : "");
      if (/t="s"/.test(c[2]) && v != null) val = strings[+v] ?? "";
      row[col(c[1])] = val;
    }
    rows.push(row);
  }
  return rows;
}

/** Cadastro dos revendedores varejistas (todos os postos autorizados). */
const ANP_CADASTRO = "https://www.gov.br/anp/pt-br/centrais-de-conteudo/dados-abertos/arquivos/" +
  "arquivos-dados-cadastrais-dos-revendedores-varejistas-de-combustiveis-automotivos/" +
  "dados-cadastrais-revendedores-varejistas-combustiveis-automoveis.csv";

/** "AVENIDA JOSE RUI LINO,  500" -> ["AVENIDA JOSE RUI LINO", "500"]. */
function splitEndereco(e) {
  const m = String(e || "").match(/^(.*?),\s*([^,]*)$/);
  return m ? [m[1].trim(), m[2].trim()] : [String(e || "").trim(), ""];
}

/** CSV do cadastro (separado por ";") -> postos por estado. */
function parseCadastro(text) {
  const lines = text.split(/\r?\n/).filter((l) => l.trim());
  const h = lines[0].replace(/^\uFEFF/, "").split(";").map((x) => semAcento(x));
  const ix = (n) => h.indexOf(n);
  const I = {
    aut: ix("AUTORIZACAO"), desde: ix("DATAPUBLICACAO"), razao: ix("RAZAOSOCIAL"), cnpj: ix("CNPJ"),
    end: ix("ENDERECO"), bairro: ix("BAIRRO"), cep: ix("CEP"), uf: ix("UF"), mun: ix("MUNICIPIO"),
    band: ix("BANDEIRA"),
  };
  if (I.cnpj < 0 || I.uf < 0) throw new Error("cabeçalho do cadastro da ANP não encontrado");
  const byUf = {};
  for (const l of lines.slice(1)) {
    const r = l.split(";");
    const uf = String(r[I.uf] || "").trim().toUpperCase();
    if (!UFS.includes(uf) || !r[I.cnpj]) continue;
    const [rua, num] = splitEndereco(r[I.end]);
    (byUf[uf] ||= []).push([String(r[I.razao] || "").trim(), String(r[I.cnpj]).trim(), rua, num,
      String(r[I.bairro] || "").trim(), String(r[I.cep] || "").trim(), String(r[I.mun] || "").trim(),
      String(r[I.band] || "").trim(), String(r[I.aut] || "").trim(), String(r[I.desde] || "").trim()]);
  }
  return byUf;
}

/** Endereço da planilha semanal mais recente de preços por posto. */
async function latestAnpUrl() {
  for (const page of ANP_PAGES) {
    try {
      const res = await fetch(page, {
        headers: { "user-agent": "Mozilla/5.0 (UauGo; contato HelpAITech)" },
        signal: AbortSignal.timeout(60000),
      });
      if (!res.ok) continue;
      const html = await res.text();
      const links = [...html.matchAll(/href="([^"]*revendas_lpc_[^"]*\.xlsx)"/gi)].map((m) => m[1]);
      if (links.length) return links[0];
    } catch (_) {
      // tenta a próxima
    }
  }
  throw new Error("planilha da ANP não encontrada");
}

/** Planilha da ANP → postos por estado (com os preços de cada produto). */
function parseAnp(rows) {
  const head = rows.findIndex((r) => r && r.includes("CNPJ") && r.includes("PRODUTO"));
  if (head < 0) throw new Error("cabeçalho da ANP não encontrado");
  const h = rows[head].map((x) => semAcento(String(x || "")));
  const ix = (name) => h.indexOf(name);
  const I = {
    cnpj: ix("CNPJ"), razao: ix("RAZAO"), fantasia: ix("FANTASIA"), rua: ix("ENDERECO"),
    num: ix("NUMERO"), bairro: ix("BAIRRO"), mun: ix("MUNICIPIO"), uf: ix("ESTADO"),
    band: ix("BANDEIRA"), prod: ix("PRODUTO"), preco: ix("PRECO DE REVENDA"), data: ix("DATA DA COLETA"),
  };
  const semana = rows.slice(0, head).flat().find((x) => /PER[IÍ]ODO/i.test(String(x || ""))) || "";
  const byUf = {};
  const st = new Map();
  for (const r of rows.slice(head + 1)) {
    if (!r || !r[I.cnpj]) continue;
    const prod = PRODUTO[semAcento(String(r[I.prod] || ""))];
    if (!prod) continue; // GLP e outros: fora
    const uf = UF_NOME[semAcento(String(r[I.uf] || ""))];
    const preco = parseFloat(String(r[I.preco]).replace(",", "."));
    if (!uf || !(preco > 0)) continue;
    let s = st.get(r[I.cnpj]);
    if (!s) {
      // Data do Excel (dias desde 1899-12-30) → "AAAA-MM-DD".
      const d = parseFloat(r[I.data]);
      const data = d > 30000 ? new Date(Date.UTC(1899, 11, 30) + d * 86400000).toISOString().slice(0, 10) : String(r[I.data] || "");
      s = [String(r[I.fantasia] || r[I.razao] || "").trim(), String(r[I.rua] || "").trim(),
        String(r[I.num] || "").trim(), String(r[I.bairro] || "").trim(), String(r[I.mun] || "").trim(),
        String(r[I.band] || "").trim(), {}, data, String(r[I.cnpj]).replace(/\D/g, "")];
      st.set(r[I.cnpj], s);
      (byUf[uf] ||= []).push(s);
    }
    s[6][prod] = Math.round(preco * 100) / 100;
  }
  return { semana: String(semana).replace(/^.*?:\s*/, ""), byUf };
}

/**
 * Baixa a semana mais recente da ANP e o cadastro dos postos e grava um
 * arquivo por estado. Só grava quando a semana ou o cadastro mudou.
 */
async function buildCombustivel({ previousUrl, previousCadHash, save, log = console.log }) {
  const ua = { "user-agent": "Mozilla/5.0 (UauGo; contato HelpAITech)" };
  const url = await latestAnpUrl();
  // Cadastro: se falhar, segue só com os preços (como antes).
  let cad = null, cadHash = previousCadHash || null;
  try {
    const rc = await fetch(ANP_CADASTRO, { headers: ua, signal: AbortSignal.timeout(120000) });
    if (!rc.ok) throw new Error(`HTTP ${rc.status}`);
    const text = Buffer.from(await rc.arrayBuffer()).toString("utf8");
    const hash = require("crypto").createHash("sha1").update(text).digest("hex");
    if (hash !== previousCadHash || url !== previousUrl) cad = parseCadastro(text);
    cadHash = hash;
  } catch (e) {
    log(`Cadastro da ANP indisponível (${e.message})`);
  }
  if (url === previousUrl && !cad) return { url, cadHash, changed: 0 };
  const res = await fetch(url, { headers: ua, signal: AbortSignal.timeout(120000) });
  if (!res.ok) throw new Error(`ANP HTTP ${res.status}`);
  const { semana, byUf } = parseAnp(readXlsx(Buffer.from(await res.arrayBuffer())));
  const ufs = {};
  for (const uf of new Set([...Object.keys(byUf), ...Object.keys(cad || {})])) {
    const p = byUf[uf] || [], c = cad?.[uf] || [];
    const gz = zlib.gzipSync(JSON.stringify({ v: 2, uf, semana, p, c }), { level: 9 });
    await save("combustivel", uf, gz);
    ufs[uf] = { postos: p.length, cadastro: c.length, bytes: gz.length, version: Date.now() };
  }
  const n = (o) => Object.values(o || {}).reduce((t, l) => t + l.length, 0);
  log(`ANP ${semana}: ${n(byUf)} postos com preço, ${n(cad)} no cadastro, ${Object.keys(ufs).length} estados`);
  return { url, cadHash, semana, ufs, changed: Object.keys(ufs).length };
}

module.exports = { buildTurismo, buildCombustivel, compact, parseAnp, parseCadastro, splitEndereco, readXlsx, redeOf, kindOf, query, fetchUf, REDES };
