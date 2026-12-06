"use strict";
const {test} = require("node:test");
const assert = require("node:assert/strict");
const {blindDateHoldBlocksPartner} = require("../lib/blindDateMatchSafety.js");

test("a previous partner retains first claim until the hold expires", () => {
  const start = 1_000_000;
  const hold = 3 * 24 * 60 * 60 * 1000;
  assert.equal(blindDateHoldBlocksPartner("old", "old", start, start), false);
  assert.equal(blindDateHoldBlocksPartner("old", "new", start, start + hold - 1), true);
  assert.equal(blindDateHoldBlocksPartner("old", "new", start, start + hold), false);
  assert.equal(blindDateHoldBlocksPartner("old", "new", undefined, start), true);
  assert.equal(blindDateHoldBlocksPartner(undefined, "new", undefined, start), false);
});
