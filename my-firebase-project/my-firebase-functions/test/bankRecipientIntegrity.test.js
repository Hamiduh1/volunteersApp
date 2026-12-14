"use strict";

const {describe, it} = require("node:test");
const assert = require("node:assert/strict");
const {
  bankRecipientQuoteFingerprint,
  fundingMethodQuoteFingerprint,
  isValidAbaRouting,
  isValidIban,
} = require("../lib/bankRecipientIntegrity.js");

describe("quote fingerprints", () => {
  it("changes when recipient payout fields change", () => {
    const base = bankRecipientQuoteFingerprint("q1", "BANK", {
      id: "b1",
      name: "Ada",
      country: "UG",
      accountNumber: "123",
      bankCode: "EQUITY",
    });
    const changed = bankRecipientQuoteFingerprint("q1", "BANK", {
      id: "b1",
      name: "Ada",
      country: "UG",
      accountNumber: "999",
      bankCode: "EQUITY",
    });
    assert.notEqual(base, changed);
  });

  it("binds funding method identity fields", () => {
    const a = fundingMethodQuoteFingerprint("q1", "EXTERNAL_MOBILE_MONEY", {
      phoneNumber: "+256700000000",
      network: "MTN",
      institutionCode: "MTN_UG",
      country: "UG",
    });
    const b = fundingMethodQuoteFingerprint("q1", "EXTERNAL_MOBILE_MONEY", {
      phoneNumber: "+256700000000",
      network: "AIRTEL",
      institutionCode: "AIRTEL_UG",
      country: "UG",
    });
    assert.notEqual(a, b);
  });
});

describe("routing validators", () => {
  it("accepts a valid ABA checksum", () => {
    assert.equal(isValidAbaRouting("021000021"), true);
  });

  it("rejects malformed IBAN values", () => {
    assert.equal(isValidIban("US12"), false);
  });
});
