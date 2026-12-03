// Sentido dos radares pela via (functions/radars.js). Sem emulador:
//   node --test functions/test/radars-sentido.test.js
const test = require("node:test");
const assert = require("node:assert");
const { applyRoadDirections, mergeDuplicates } = require("../radars");

test("radar sem sentido ganha o da via de mão única; com sentido fica", () => {
  const items = [[-23.47465, -46.74556, 0, 120, -1], [-23.4, -46.7, 0, 80, 90], [-22, -47, 0, 60, -1]];
  const n = applyRoadDirections(items, { "-23.47465,-46.74556": 299, "-23.4,-46.7": 10 });
  assert.strictEqual(n, 1);
  assert.deepStrictEqual(items.map((r) => r[4]), [299, 90, -1]);
});

test("radares das duas pistas (37 m) não viram um só depois do sentido", () => {
  const pair = () => [[-23.40035, -46.76805, 0, 120, -1], [-23.40033, -46.76768, 0, 120, -1]];
  assert.strictEqual(mergeDuplicates(pair(), [false, false]).length, 1); // antes
  const items = pair();
  applyRoadDirections(items, { "-23.40035,-46.76805": 176, "-23.40033,-46.76768": 357 });
  assert.strictEqual(mergeDuplicates(items, [false, false]).length, 2);
});
