// Sentido das lombadas (functions/pois.js). Sem emulador:
//   node --test functions/test/pois.test.js
const test = require("node:test");
const assert = require("node:assert");
const { compact } = require("../pois");

const bump = { type: "node", id: 1, lat: -21, lon: -47, tags: { traffic_calming: "bump" } };
const way = (oneway) => ({
  type: "way", nodes: [1, 2], tags: { oneway },
  geometry: [{ lat: -21, lon: -47 }, { lat: -20.99, lon: -47 }],
});

test("lombada em via de mão única guarda o sentido da via", () => {
  assert.deepStrictEqual(compact([bump, way("yes")]).bh, [0]);
  assert.deepStrictEqual(compact([bump, way("-1")]).bh, [180]);
});

test("mão dupla ou sem via: vale para os dois lados", () => {
  assert.deepStrictEqual(compact([bump, way("no")]).bh, [-1]);
  assert.deepStrictEqual(compact([bump]).bh, [-1]);
});

test("pedágio só em alça de acesso vai para a lista à parte (03/12)", () => {
  const booth = (id, lat) => ({ type: "node", id, lat, lon: -46.76, tags: { barrier: "toll_booth" } });
  const ramp = { type: "way", id: 9, nodes: [10, 11], tags: { highway: "motorway_link" } };
  const main = { type: "way", id: 8, nodes: [20, 21], tags: { highway: "motorway" } };
  const both = { type: "way", id: 7, nodes: [11], tags: { highway: "primary" } };
  const c = compact([booth(10, -23.4), booth(11, -23.41), booth(20, -23.42), ramp, main, both]);
  assert.deepStrictEqual(c.tl, [-2340000, -4676000, 3]); // só o nó 10
  assert.strictEqual(c.d.length, 6); // 11 (também na via principal) e 20
  assert.strictEqual(c.tolls, 3);
  assert.strictEqual(c.linkTolls, 1);
});
