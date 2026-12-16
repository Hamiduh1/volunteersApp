"use strict";

const {describe, it} = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const {omitUndefinedDeep} = require("../lib/firestoreSanitize.js");

describe("omitUndefinedDeep", () => {
  it("drops empty SWIFT recipient fields that Firestore rejects", () => {
    const sanitized = omitUndefinedDeep({
      id: "ben-1",
      name: "Shabirat Hussein",
      accountNumber: "123",
      country: "Uganda",
      bankName: "EQUITY BANK UGANDA LTD",
      swiftCode: "EQBLUGKA",
      routingCode: undefined,
      recipientEmail: undefined,
      recipientAddress: "Kampala",
      bankAddress: undefined,
    });

    assert.equal(Object.prototype.hasOwnProperty.call(sanitized, "routingCode"), false);
    assert.equal(Object.prototype.hasOwnProperty.call(sanitized, "recipientEmail"), false);
    assert.equal(Object.prototype.hasOwnProperty.call(sanitized, "bankAddress"), false);
    assert.equal(sanitized.recipientAddress, "Kampala");
    assert.equal(sanitized.swiftCode, "EQBLUGKA");
  });

  it("keeps null values and nested timestamps", () => {
    const createdAt = new Date("2026-12-14T14:02:33.000Z");
    const sanitized = omitUndefinedDeep({
      fundingPaymentIntentId: null,
      recipientInfo: {
        routingCode: undefined,
        name: "Ada",
      },
      createdAt,
    });

    assert.equal(sanitized.fundingPaymentIntentId, null);
    assert.equal(Object.prototype.hasOwnProperty.call(sanitized.recipientInfo, "routingCode"), false);
    assert.equal(sanitized.createdAt, createdAt);
  });
});

describe("bank SWIFT payout writes", () => {
  const source = fs.readFileSync(
    path.join(__dirname, "../src/index.ts"),
    "utf8"
  );

  it("sanitizes saved bank recipients before they are written to payouts", () => {
    const loader = source.slice(
      source.indexOf("const loadVerifiedBankSwiftBeneficiary"),
      source.indexOf("const loadVerifiedMobileMoneyBeneficiaryRecord")
    );
    assert.match(loader, /return omitUndefinedDeep\(beneficiary\);/);
  });

  it("sanitizes bank SWIFT reconciliation and success payout writes", () => {
    const bankSend = source.slice(
      source.indexOf("const initiateAfriexBankSwiftTransfer"),
      source.indexOf("const initiateTransferHandlerWithQuoteHold")
    );
    assert.match(bankSend, /transaction\.set\(payoutRef, omitUndefinedDeep\(\{/);
    assert.equal(
      (bankSend.match(/transaction\.set\(payoutRef, omitUndefinedDeep\(\{/g) || []).length,
      2
    );
  });
});
