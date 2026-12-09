"use strict";

const {describe, it} = require("node:test");
const assert = require("node:assert/strict");
const {
  transferQuoteRatesMatch,
  transferQuoteMoneyMatch,
} = require("../lib/transferQuoteSafety.js");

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

describe("transferQuoteMoneyMatch", () => {
  it("accepts equal fees including zero and one-cent noise", () => {
    assert.equal(transferQuoteMoneyMatch(0, 0), true);
    assert.equal(transferQuoteMoneyMatch(0.75, 0.75), true);
    assert.equal(transferQuoteMoneyMatch(1.23, 1.239), true);
  });

  it("rejects fee drift and invalid amounts", () => {
    for (const [quoted, current] of [
      [0.75, 0.80], [undefined, 0], [0, undefined], ["0", 0],
      [-0.01, 0], [0, -0.01], [NaN, 0], [0, Infinity],
    ]) {
      assert.equal(transferQuoteMoneyMatch(quoted, current), false);
    }
  });
});
