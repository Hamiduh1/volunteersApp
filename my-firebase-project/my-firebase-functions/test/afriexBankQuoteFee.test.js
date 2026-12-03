"use strict";

const {describe, it} = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const {
  buildAfriexBankQuoteParams,
  parseAfriexQuoteFeeUsd,
} = require("../lib/afriexBankQuoteFee.js");

describe("Afriex bank quote fee lookup", () => {
  it("builds the documented indicative bank quote request", () => {
    assert.deepEqual(buildAfriexBankQuoteParams({
      amountUsd: 100,
      destinationCurrency: "ugx",
      countryIso2: "ug",
    }), {
      sourceCurrency: "USD",
      sourceAmount: "100.00",
      destinationCurrency: "UGX",
      destinationChannel: "BANK_ACCOUNT",
      destinationCountry: "UG",
    });
  });

  it("reads the fee from the data envelope", () => {
    assert.equal(parseAfriexQuoteFeeUsd(
      {data: {sourceCurrency: "USD", fee: "1.5"}}, 100), 1.5);
    assert.equal(parseAfriexQuoteFeeUsd(
      {data: {sourceCurrency: "usd", fee: 0.256}}, 100), 0.26);
  });

  it("treats an omitted fee as no fee, as Afriex documents", () => {
    assert.equal(parseAfriexQuoteFeeUsd(
      {data: {sourceCurrency: "USD"}}, 100), 0);
    assert.equal(parseAfriexQuoteFeeUsd(
      {data: {sourceCurrency: "USD", fee: ""}}, 100), 0);
  });

  it("fails closed on untrusted responses", () => {
    for (const body of [
      null,
      "text",
      {data: {fee: "1"}},
      {data: {sourceCurrency: "NGN", fee: "50"}},
      {data: {sourceCurrency: "USD", fee: "-1"}},
      {data: {sourceCurrency: "USD", fee: "abc"}},
      {data: {sourceCurrency: "USD", fee: "101"}},
    ]) {
      assert.equal(parseAfriexQuoteFeeUsd(body, 100), null);
    }
  });

  it("is wired only for bank routes and keeps mobile money fail-closed", () => {
    const source = fs.readFileSync(
      path.join(__dirname, "../src/index.ts"), "utf8");
    const start = source.indexOf("let afriexQuotedProviderFeeUsd");
    const end = source.indexOf("const providerFeeUsd = destinationRoute", start);
    assert.ok(start >= 0 && end > start);
    const block = source.slice(start, end);
    assert.match(block, /destinationRoute !== "BANK"/);
    assert.match(block, /AFRIEX_BANK_QUOTE_FEE_LOOKUP_DISABLED/);
    assert.match(block, /throw new functions\.https\.HttpsError/);
    assert.match(block, /fetchAfriexBankQuoteProviderFeeUsd/);
  });
});
