/**
 * Compartilhar a viagem (29/12, Android Auto, CarPlay e celular).
 *
 * - ACOMPANHANTES: pessoas com o UauGo que aceitaram o convite de alguém e
 *   recebem um aviso quando ele compartilha a viagem. Ninguém entra sem
 *   aceitar, e qualquer um dos dois desfaz quando quiser.
 *     companionInvites/{código}          convite de uso único, 7 dias
 *     companions/{dono}/people/{uid}     quem o dono avisa
 *     companions/{uid}/following/{dono}  o espelho, para quem recebe
 *   Tudo isso só pelo servidor (sem regra para o app).
 * - LINK AO VIVO: liveTrips/{token} é gravado pelo app (firestore.rules) e
 *   lido aqui, só por quem tem o token (função tripLive).
 *
 * Funções (chamadas pelo app com httpsCallable):
 * - companionInvite: { name }        -> { code, expiresAt }
 * - companionAccept: { code, name }  -> { uid, name }
 * - companionList:   {}              -> { people, following }
 * - companionRemove: { uid }         -> { ok }
 * - shareTripNotify: { kind: 'live'|'join', id, to? } -> { sent, failed }
 */

const { HttpsError } = require("firebase-functions/v2/https");
const { getFirestore, FieldValue, Timestamp } = require("firebase-admin/firestore");
const { randomCode, normalize, checkTries, countFailedTry } = require("./clubs");

const INVITE_DAYS = 7;
const MAX_PEOPLE = 20;
const MAX_INVITES_PER_DAY = 20;
const MAX_NOTIFY_PER_HOUR = 10;
const SITE = "https://helpaitechcomboio.web.app";

const clean = (v, max) => (typeof v === "string" ? v.trim().slice(0, max) : "");
const person = (owner, uid) => getFirestore().doc(`companions/${owner}/people/${uid}`);
const mirror = (owner, uid) => getFirestore().doc(`companions/${uid}/following/${owner}`);

/** Até [max] usos de [key] em [ms]; passou disso, recusa. */
async function limit(uid, key, max, ms, msg) {
  const ref = getFirestore().doc(`usage/${uid}/share/${key}`);
  await getFirestore().runTransaction(async (tx) => {
    const now = Date.now();
    const recent = ((await tx.get(ref)).data()?.times || []).filter((t) => now - t < ms);
    if (recent.length >= max) throw new HttpsError("resource-exhausted", msg);
    tx.set(ref, { times: [...recent, now] });
  });
}

async function companionInvite(uid, data) {
  const name = clean(data?.name, 60);
  if (!name) throw new HttpsError("invalid-argument", "Informe seu nome.");
  await limit(uid, "invite", MAX_INVITES_PER_DAY, 24 * 3600e3, "Limite de convites de hoje atingido.");
  const db = getFirestore();
  let code = randomCode(8);
  while ((await db.doc(`companionInvites/${code}`).get()).exists) code = randomCode(8);
  const expiresAt = Timestamp.fromMillis(Date.now() + INVITE_DAYS * 24 * 3600e3);
  await db.doc(`companionInvites/${code}`).set({
    owner: uid, name, usedBy: null, createdAt: FieldValue.serverTimestamp(), expiresAt,
  });
  return { code, expiresAt: expiresAt.toMillis() };
}

async function companionAccept(uid, data) {
  const code = normalize(data?.code);
  const name = clean(data?.name, 60);
  if (!name) throw new HttpsError("invalid-argument", "Informe seu nome.");
  await checkTries(uid);
  const db = getFirestore();
  const r = code.length !== 8 ? { error: "Convite inválido." } : await db.runTransaction(async (tx) => {
    const ref = db.doc(`companionInvites/${code}`);
    const i = (await tx.get(ref)).data();
    if (!i) return { error: "Convite inválido." };
    if (i.owner === uid) return { error: "Este convite é seu: mande para quem vai acompanhar você." };
    if (i.usedBy === uid) return { uid: i.owner, name: i.name };
    if (i.usedBy) return { error: "Este convite já foi usado. Peça outro." };
    if (i.expiresAt.toMillis() < Date.now()) return { error: "Convite vencido. Peça outro." };
    const people = await tx.get(db.collection(`companions/${i.owner}/people`));
    if (people.size >= MAX_PEOPLE) return { error: "Essa pessoa já tem o máximo de acompanhantes." };
    tx.set(person(i.owner, uid), { name, at: FieldValue.serverTimestamp() });
    tx.set(mirror(i.owner, uid), { name: i.name, at: FieldValue.serverTimestamp() });
    tx.update(ref, { usedBy: uid });
    return { uid: i.owner, name: i.name };
  });
  if (r.error) {
    await countFailedTry(uid);
    throw new HttpsError("not-found", r.error);
  }
  return r;
}

async function companionList(uid) {
  const db = getFirestore();
  const read = async (c) => (await db.collection(`companions/${uid}/${c}`).get()).docs
    .map((d) => ({ uid: d.id, name: d.data().name || "" }))
    .sort((a, b) => a.name.localeCompare(b.name, "pt-BR"));
  const [people, following] = await Promise.all([read("people"), read("following")]);
  return { people, following };
}

/** Desfaz nos dois sentidos: ninguém avisa nem é avisado. */
async function companionRemove(uid, data) {
  const other = clean(data?.uid, 128);
  if (!other || other.includes("/")) throw new HttpsError("invalid-argument", "Dados inválidos.");
  const batch = getFirestore().batch();
  for (const [a, b] of [[uid, other], [other, uid]]) {
    batch.delete(person(a, b));
    batch.delete(mirror(a, b));
  }
  await batch.commit();
  return { ok: true };
}

/**
 * Avisa os acompanhantes. [send] envia o push (index.js). Só vale para o
 * link ao vivo da própria pessoa ou para um comboio de que ela participa.
 */
async function shareTripNotify(uid, data, send) {
  const db = getFirestore();
  const kind = data?.kind;
  const id = typeof data?.id === "string" ? data.id : "";
  let name = "", dest = "";
  if (kind === "live" && /^[0-9a-f]{32}$/.test(id)) {
    const t = (await db.doc(`liveTrips/${id}`).get()).data();
    if (!t || t.uid !== uid || t.active !== true) throw new HttpsError("not-found", "Viagem não encontrada.");
    name = t.name;
    dest = t.dest || "";
  } else if (kind === "join" && /^[A-Z0-9]{6,8}$/.test(id)) {
    const m = (await db.doc(`expeditions/${id}/members/${uid}`).get()).data();
    if (!m) throw new HttpsError("not-found", "Viagem não encontrada.");
    name = m.name || "";
  } else {
    throw new HttpsError("invalid-argument", "Dados inválidos.");
  }
  const only = Array.isArray(data?.to) ? new Set(data.to.filter((x) => typeof x === "string")) : null;
  const people = (await db.collection(`companions/${uid}/people`).get()).docs
    .filter((d) => !only || only.has(d.id));
  if (!people.length) return { sent: [], failed: [] };
  await limit(uid, "notify", MAX_NOTIFY_PER_HOUR, 3600e3, "Limite de avisos por hora atingido. Tente mais tarde.");

  const who = name || "Um amigo";
  const live = kind === "live";
  const sent = [], failed = [];
  await Promise.all(people.map(async (p) => {
    const label = p.data().name || "";
    try {
      const token = (await db.doc(`users/${p.id}`).get()).data()?.fcmToken;
      if (!token) throw new Error("sem aparelho");
      await send({
        token,
        notification: live ? {
          title: `🚗 ${who} está compartilhando a viagem`,
          body: dest ? `Indo para ${dest}. Toque para acompanhar no mapa.` : "Toque para acompanhar no mapa.",
        } : {
          title: `👥 ${who} chamou você para viajar junto`,
          body: `Código da viagem: ${id}. Toque para entrar.`,
        },
        // "from" é reservado pelo FCM.
        data: live ? { type: "trip_live", url: `${SITE}/viagem?t=${id}`, name: who }
          : { type: "trip_join", code: id, name: who },
        android: { priority: "high", notification: { sound: "default" } },
        apns: { headers: { "apns-priority": "10" }, payload: { aps: { sound: "default" } } },
      });
      sent.push(label);
    } catch (e) {
      console.log(`Compartilhar viagem: aviso não enviado (${e.message})`);
      failed.push(label);
    }
  }));
  return { sent, failed };
}

/** O que a página do link mostra; null = link inválido ou vencido. */
async function readLiveTrip(token) {
  if (!/^[0-9a-f]{32}$/.test(token)) return null;
  const d = (await getFirestore().doc(`liveTrips/${token}`).get()).data();
  // Vencido: não mostra mais nada, mesmo antes de o TTL apagar.
  if (!d || d.expiresAt.toMillis() < Date.now()) return null;
  // Encerrada: diz que acabou, sem revelar onde a pessoa está.
  // Sem notícia há 2 h (app fechado pelo celular): conta como encerrada.
  const stale = Date.now() - d.updatedAt.toMillis() > 2 * 3600e3;
  if (d.active !== true || stale) return { name: d.name, active: false, arrived: d.arrived === true };
  return {
    name: d.name, active: true, lat: d.lat, lng: d.lng, dest: d.dest || "",
    destLat: d.destLat ?? null, destLng: d.destLng ?? null,
    eta: d.eta ? d.eta.toMillis() : null, updatedAt: d.updatedAt.toMillis(),
  };
}

/** Exclusão de dados (LGPD): vínculos, convites e links da pessoa. */
async function deleteShareData(uid) {
  const db = getFirestore();
  const { people, following } = await companionList(uid);
  await Promise.all([
    ...people.map((p) => mirror(uid, p.uid).delete()),
    ...following.map((o) => person(o.uid, uid).delete()),
  ]);
  await db.recursiveDelete(db.doc(`companions/${uid}`));
  await db.recursiveDelete(db.collection(`usage/${uid}/share`));
  for (const [c, f] of [["companionInvites", "owner"], ["liveTrips", "uid"]]) {
    const s = await db.collection(c).where(f, "==", uid).get();
    await Promise.all(s.docs.map((d) => d.ref.delete()));
  }
}

module.exports = {
  companionInvite, companionAccept, companionList, companionRemove,
  shareTripNotify, readLiveTrip, deleteShareData,
};
