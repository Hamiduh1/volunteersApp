"use strict";

const {describe, it} = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const {formatAfriexMobileMoneyPhone} = require("../lib/afriexMobileMoneyPhone.js");

describe("Afriex mobile money payment-method phone", () => {
  it("keeps Uganda customer phone in E.164 and sends digits for accountNumber", () => {
    assert.deepEqual(formatAfriexMobileMoneyPhone("+256 700 123456"), {
      e164: "+256700123456", accountNumber: "256700123456",
    });
  });

  it("formats Kenya and already-normalized international numbers", () => {
    assert.deepEqual(formatAfriexMobileMoneyPhone("+254 712 345 678"), {
      e164: "+254712345678", accountNumber: "254712345678",
    });
    assert.equal(formatAfriexMobileMoneyPhone("256701799998").e164, "+256701799998");
  });

  it("rejects malformed, short, long, and non-international-format values", () => {
    for (const value of ["", "+", "abc+256701799998", "++256701799998", "+012345678", "+123", "+1234567890123456"]) {
      assert.throws(() => formatAfriexMobileMoneyPhone(value), /valid international/);
    }
  });

  it("wires the distinct formats into the live payment-method request", () => {
    const source = fs.readFileSync(path.join(__dirname, "../src/index.ts"), "utf8");
    const start = source.indexOf("const submitAfriexTransaction = async");
    const end = source.indexOf("const paymentMethodData =", start);
    assert.ok(start >= 0 && end > start);
    const submission = source.slice(start, end);
    assert.match(submission, /phone: formattedRecipientPhone\.e164/);
    assert.match(submission, /accountNumber: formattedRecipientPhone\.accountNumber/);
    assert.match(submission, /recipientPhone: formattedRecipientPhone\.e164/);
  });
});
