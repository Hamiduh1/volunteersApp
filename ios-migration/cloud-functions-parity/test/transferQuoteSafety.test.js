"use strict";

const {describe, it} = require("node:test");
const assert = require("node:assert/strict");
const {transferQuoteRatesMatch} = require("../lib/transferQuoteSafety.js");

describe("transferQuoteRatesMatch", () => {
  it("accepts unchanged positive rates including floating-point noise", () => {
    assert.equal(transferQuoteRatesMatch(3496.5, 3496.5), true);
    assert.equal(transferQuoteRatesMatch(1, 1 + 1e-10), true);
  });

  it("rejects changed, missing, and invalid rates", () => {
    for (const [quoted, current] of [
      [3496.5, 3497], [undefined, 1], [1, undefined], ["1", 1],
      [0, 1], [1, -1], [NaN, 1], [1, Infinity],
    ]) {
      assert.equal(transferQuoteRatesMatch(quoted, current), false);
    }
  });
});
