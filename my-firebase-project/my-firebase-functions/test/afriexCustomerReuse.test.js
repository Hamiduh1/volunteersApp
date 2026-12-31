"use strict";

const {describe, it} = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const {duplicatePhoneCustomerId, resolveAfriexPayoutCustomer} = require("../lib/afriexCustomerReuse.js");

const conflict = (code = "PHONE_NUMBER_ALREADY_EXISTS", customerId = "customer_123", status = 409) => ({
  response: {status, data: {code, details: {data: {customerId}}}},
});
const identity = {customerId: "customer_123", name: "Jane Doe", phone: "+256701799998", countryCode: "UG"};
const params = (overrides = {}) => ({
  expectedName: " Jane  Doe ", expectedPhone: "+256 701 799 998", expectedCountry: "ug",
  create: async () => { throw conflict(); },
  fetchExisting: async () => identity,
  ...overrides,
});

describe("Afriex payout customer reuse", () => {
  it("uses a new customer without an extra lookup", async () => {
    const id = await resolveAfriexPayoutCustomer(params({
      create: async () => ({customerId: "new_customer"}),
      fetchExisting: async () => { throw new Error("unexpected lookup"); },
    }));
    assert.equal(id, "new_customer");
  });

  it("matches a Uganda national number to the same international customer", async () => {
    const id = await resolveAfriexPayoutCustomer(params({
      expectedPhone: "+256701799998",
      fetchExisting: async () => ({...identity, phone: "0701799998"}),
    }));
    assert.equal(id, "customer_123");
  });

  it("reuses a duplicate-phone customer only after matching identity", async () => {
    let lookedUp = "";
    const id = await resolveAfriexPayoutCustomer(params({
      fetchExisting: async (customerId) => { lookedUp = customerId; return identity; },
    }));
    assert.equal(id, "customer_123");
    assert.equal(lookedUp, id);
  });

  it("rejects each identity mismatch", async () => {
    for (const changed of [
      {customerId: "different"}, {name: "Another Person"},
      {phone: "+256700000000"}, {phone: "+256999701799998"}, {countryCode: "GH"}, {name: ""},
    ]) {
      await assert.rejects(resolveAfriexPayoutCustomer(params({
        fetchExisting: async () => ({...identity, ...changed}),
      })), /could not be matched/);
    }
  });

  it("does not reuse email conflicts, invalid IDs, or unrelated errors", async () => {
    for (const error of [conflict("EMAIL_ALREADY_EXISTS"), conflict(undefined, "../invalid"), conflict(undefined, "x", 500)]) {
      assert.equal(duplicatePhoneCustomerId(error), null);
      await assert.rejects(resolveAfriexPayoutCustomer(params({create: async () => { throw error; }})));
    }
  });

  it("stops if the customer ID is absent or the identity lookup fails", async () => {
    await assert.rejects(resolveAfriexPayoutCustomer(params({create: async () => ({})})), /did not return customerId/);
    await assert.rejects(resolveAfriexPayoutCustomer(params({
      fetchExisting: async () => { throw new Error("lookup failed"); },
    })), /lookup failed/);
  });

  it("passes the resolved ID into the payment-method request", () => {
    const source = fs.readFileSync(path.join(__dirname, "../src/index.ts"), "utf8");
    const start = source.indexOf("const submitAfriexTransaction = async");
    const end = source.indexOf("const paymentMethodResponse = await axios.post", start);
    assert.ok(start >= 0 && end > start);
    const body = source.slice(start, end);
    // Deposits resolve a collection customer; sends use the sender's linked
    // Afriex customer. Both must feed the same customerId variable.
    assert.match(body, /let customerId: string;/);
    assert.match(body, /customerId = await resolveAfriexPayoutCustomer\(/);
    assert.match(body, /customerId = senderCustomer\.customerId;/);
    assert.match(source.slice(end, end + 800), /\bcustomerId,/);
  });
});
