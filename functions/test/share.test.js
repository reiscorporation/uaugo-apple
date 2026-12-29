// Testes de compartilhar a viagem (functions/share.js) no emulador.
//   firebase emulators:exec --only firestore --project demo-comboio "node --test functions/test/share.test.js"
const test = require("node:test");
const assert = require("node:assert");
const { initializeApp } = require("firebase-admin/app");
const { getFirestore, Timestamp } = require("firebase-admin/firestore");

initializeApp({ projectId: "demo-comboio" });
const db = getFirestore();
const share = require("../share");
const T = "ab".repeat(16);
const rejects = (p, re) => assert.rejects(p, (e) => re.test(e.message));
const live = (x = {}) => db.doc(`liveTrips/${T}`).set({
  uid: "ana", name: "Ana", lat: -23.5, lng: -46.6, dest: "Santos", active: true,
  updatedAt: Timestamp.now(), expiresAt: Timestamp.fromMillis(Date.now() + 3600e3), ...x });
const pair = async (who, name) => {
  const { code } = await share.companionInvite("ana", { name: "Ana" });
  return share.companionAccept(who, { code, name });
};

test.beforeEach(async () => {
  for (const c of ["companions", "companionInvites", "liveTrips", "usage", "users", "expeditions"]) {
    await db.recursiveDelete(db.collection(c));
  }
});

test("convite: aceito uma vez só, nunca por quem convidou", async () => {
  const { code } = await share.companionInvite("ana", { name: "Ana" });
  await rejects(share.companionAccept("ana", { code, name: "Ana" }), /seu/);
  assert.deepEqual(await share.companionAccept("bia", { code: code.toLowerCase(), name: "Bia" }), { uid: "ana", name: "Ana" });
  await rejects(share.companionAccept("caio", { code, name: "Caio" }), /já foi usado/);
  assert.deepEqual((await share.companionList("ana")).people, [{ uid: "bia", name: "Bia" }]);
  assert.deepEqual((await share.companionList("bia")).following, [{ uid: "ana", name: "Ana" }]);
});

test("convite vencido ou inventado é recusado", async () => {
  const { code } = await share.companionInvite("ana", { name: "Ana" });
  await db.doc(`companionInvites/${code}`).update({ expiresAt: Timestamp.fromMillis(Date.now() - 1) });
  await rejects(share.companionAccept("bia", { code, name: "Bia" }), /vencido/);
  await rejects(share.companionAccept("bia", { code: "ZZZZZZZZ", name: "Bia" }), /inválido/);
});

test("aviso ao vivo: vai para todos, ou só para o escolhido, e conta quem falhou", async () => {
  await pair("bia", "Bia");
  await pair("caio", "Caio");
  await db.doc("users/bia").set({ fcmToken: "tk-bia" });
  await live();
  const msgs = [];
  const send = async (m) => msgs.push(m);
  assert.deepEqual(await share.shareTripNotify("ana", { kind: "live", id: T }, send), { sent: ["Bia"], failed: ["Caio"] });
  assert.equal(msgs[0].token, "tk-bia");
  assert.match(msgs[0].data.url, new RegExp(`/viagem\\?t=${T}$`));
  assert.match(msgs[0].notification.body, /Santos/);
  assert.deepEqual(await share.shareTripNotify("ana", { kind: "live", id: T, to: ["bia"] }, send), { sent: ["Bia"], failed: [] });
});

test("não avisa com a viagem de outra pessoa, encerrada, ou comboio alheio", async () => {
  await pair("bia", "Bia");
  const send = async () => assert.fail("não devia enviar");
  await live({ uid: "outra" });
  await rejects(share.shareTripNotify("ana", { kind: "live", id: T }, send), /não encontrada/);
  await live({ active: false });
  await rejects(share.shareTripNotify("ana", { kind: "live", id: T }, send), /não encontrada/);
  await rejects(share.shareTripNotify("ana", { kind: "join", id: "ABCD2345" }, send), /não encontrada/);
});

test("viajar junto manda o código; limite por hora", async () => {
  await pair("bia", "Bia");
  await db.doc("users/bia").set({ fcmToken: "x" });
  await db.doc("expeditions/ABCD2345/members/ana").set({ name: "Ana" });
  const msgs = [];
  for (let i = 0; i < 10; i++) await share.shareTripNotify("ana", { kind: "join", id: "ABCD2345" }, async (m) => msgs.push(m));
  assert.equal(msgs[0].data.code, "ABCD2345");
  await rejects(share.shareTripNotify("ana", { kind: "join", id: "ABCD2345" }, async () => {}), /Limite/);
});

test("quem recebe também desfaz, e os dois lados somem", async () => {
  await pair("bia", "Bia");
  await share.companionRemove("bia", { uid: "ana" });
  assert.deepEqual(await share.companionList("ana"), { people: [], following: [] });
  assert.deepEqual(await share.companionList("bia"), { people: [], following: [] });
});

test("link: ao vivo mostra; encerrado não revela a posição; vencido não abre", async () => {
  await live();
  assert.equal((await share.readLiveTrip(T)).lat, -23.5);
  assert.equal((await share.readLiveTrip(T)).uid, undefined);
  await live({ active: false, arrived: true });
  assert.deepEqual(await share.readLiveTrip(T), { name: "Ana", active: false, arrived: true });
  await live({ updatedAt: Timestamp.fromMillis(Date.now() - 3 * 3600e3) });
  assert.equal((await share.readLiveTrip(T)).lat, undefined);
  await live({ expiresAt: Timestamp.fromMillis(Date.now() - 1) });
  assert.equal(await share.readLiveTrip(T), null);
  assert.equal(await share.readLiveTrip("../users/ana"), null);
});

test("excluir dados apaga vínculos, convites e links", async () => {
  await pair("bia", "Bia");
  await live();
  await share.deleteShareData("ana");
  assert.deepEqual((await share.companionList("bia")).following, []);
  assert.equal((await db.doc(`liveTrips/${T}`).get()).exists, false);
  assert.equal((await db.collection("companionInvites").get()).size, 0);
});
