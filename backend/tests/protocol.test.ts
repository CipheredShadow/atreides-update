import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { KINDS, type Op } from "../src/protocol.ts";
import { checkOp } from "../src/validation.ts";

// The app's tests read the same file, so neither side can change the format alone
const { ops } = JSON.parse(readFileSync(new URL("fixtures/protocol.json", import.meta.url), "utf8")) as { ops: Op[] };
const ana = "11111111-1111-4111-8111-111111111111";

test("every kind of change the app sends is taken whole", () => {
  for (const op of ops) assert.deepEqual(JSON.parse(JSON.stringify(checkOp(op, ana))), op);
  assert.deepEqual(new Set(ops.map((op) => op.kind)), new Set(KINDS));
});
