"use strict";

const {describe, it} = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const {resolveAfriexActivationCustomer, isMissingAfriexBusinessCustomer} =
  require("../lib/afriexActivationCustomer.js");
const {matchesAfriexUserCustomer} = require("../lib/afriexUserCustomer.js");

const missing = {response: {status: 404, data: {code: "BUSINESS_CUSTOMER_NOT_FOUND"}}};
const opts = (overrides = {}) => ({
  storedCustomerId: "live_customer",
  fetchCustomer: async (id) => ({customerId: id}),
  recoverCustomer: async () => { throw new Error("unexpected recovery"); },
  persistCustomer: async () => {},
  assertCustomer: () => {},
  ...overrides,
});

describe("Afriex saved-method customer selection", () => {
  it("checks and persists the canonical link before use", async () => {
    const events = [];
    const id = await resolveAfriexActivationCustomer(opts({
      fetchCustomer: async (id) => { events.push(`get:${id}`); return {customerId: id}; },
      persistCustomer: async (customer, expected) => events.push(`save:${customer.customerId}:${expected}`),
    }));
    assert.equal(id, "live_customer");
    assert.deepEqual(events, ["get:live_customer", "save:live_customer:live_customer"]);
  });

  it("recovers only a confirmed missing customer or absent link", async () => {
    for (const storedCustomerId of ["stale", null]) {
      const events = [];
      const id = await resolveAfriexActivationCustomer(opts({
        storedCustomerId,
        fetchCustomer: async () => { throw missing; },
        recoverCustomer: async () => { events.push("recover"); return {customerId: "new_live"}; },
        persistCustomer: async (customer, expected) => events.push(`save:${customer.customerId}:${expected}`),
      }));
      assert.equal(id, "new_live");
      assert.deepEqual(events, ["recover", `save:new_live:${storedCustomerId}`]);
    }
  });

  it("does not recover from auth, outage, or an unrelated 404", async () => {
    for (const error of [
      {response: {status: 401, data: {code: "AUTHENTICATION_ERROR"}}},
      {response: {status: 503, data: {code: "UNAVAILABLE"}}},
      {response: {status: 404, data: {code: "OTHER"}}},
      new Error("network timeout"),
    ]) {
      let recovered = false;
      await assert.rejects(resolveAfriexActivationCustomer(opts({
        fetchCustomer: async () => { throw error; },
        recoverCustomer: async () => { recovered = true; return {customerId: "unexpected"}; },
      })));
      assert.equal(recovered, false);
      assert.equal(isMissingAfriexBusinessCustomer(error), false);
    }
  });

  it("rejects malformed, mismatched, or unpersisted customer IDs", async () => {
    await assert.rejects(resolveAfriexActivationCustomer(opts({storedCustomerId: "../bad"})));
    await assert.rejects(resolveAfriexActivationCustomer(opts({fetchCustomer: async () => ({customerId: "other"})})));
    await assert.rejects(resolveAfriexActivationCustomer(opts({persistCustomer: async () => { throw new Error("write failed"); }})));
  });

  it("does not reuse a live customer whose email or phone belongs to someone else", async () => {
    const expected = {fullName: "Example User", email: "member@example.com", phone: "+256701799998", countryCode: "UG"};
    await assert.rejects(resolveAfriexActivationCustomer(opts({
      fetchCustomer: async (id) => ({
        customerId: id, email: "other@example.com", phone: expected.phone, countryCode: "UG",
      }),
      assertCustomer: (customer) => {
        if (!matchesAfriexUserCustomer(customer, expected, {allowCountryMismatch: true})) {
          throw new Error("customer mismatch");
        }
      },
    })), /customer mismatch/);
  });

  it("requires both profile email and phone before adopting a recovered customer", () => {
    const expected = {fullName: "Example User", email: "member@example.com", phone: "+256701799998", countryCode: "UG"};
    const customer = {customerId: "live_customer", email: expected.email, phone: expected.phone, countryCode: "UG"};
    assert.equal(matchesAfriexUserCustomer(customer, expected, {allowCountryMismatch: true}), true);
    assert.equal(matchesAfriexUserCustomer({...customer, email: "other@example.com"}, expected, {allowCountryMismatch: true}), false);
    assert.equal(matchesAfriexUserCustomer({...customer, phone: "+256700000000"}, expected, {allowCountryMismatch: true}), false);
  });

  it("wires activation to the canonical link and private transactional persistence", () => {
    const source = fs.readFileSync(path.join(__dirname, "../src/legacyDeployedFunctions/index.ts"), "utf8");
    const start = source.indexOf("const ensureAfriexCustomerForSavedPayoutMethod = async");
    const end = source.indexOf("const ensureAfriexCustomerForSavedBankPayoutMethod = async", start);
    assert.ok(start >= 0 && end > start);
    const body = source.slice(start, end);
    assert.match(body, /collection\("private"\)\.doc\("afriex_customer"\)/);
    assert.match(body, /resolveAfriexActivationCustomer\(/);
    assert.match(body, /matchesAfriexUserCustomer\(result\.customer, expected/);
    assert.match(body, /transaction\.get\(canonicalRef\)/);
    assert.match(body, /latestId !== expectedStoredId && latestId !== customerId/);
    assert.match(body, /transaction\.set\(canonicalRef/);
    assert.match(body, /transaction\.set\(userPrivateRef\(params\.userId\)/);
    assert.doesNotMatch(body, /params\.methodData\.providerCustomerId|params\.userData\.afriexCustomerId/);
    const syncStart = source.indexOf("const syncAfriexPayoutDestinationForSavedMethod = async", end);
    const syncEnd = source.indexOf("export const syncAfriexPayoutMethods", syncStart);
    assert.ok(syncStart >= 0 && syncEnd > syncStart);
    const sync = source.slice(syncStart, syncEnd);
    assert.match(sync, /const customerId = await ensureAfriexCustomerForSavedPayoutMethod\(/);
    assert.match(sync, /const customerId = await ensureAfriexCustomerForSavedBankPayoutMethod\(/);
    const bankStart = source.indexOf("const ensureAfriexCustomerForSavedBankPayoutMethod = async");
    const bankEnd = source.indexOf("const syncAfriexPayoutDestinationForSavedMethod", bankStart);
    const bank = source.slice(bankStart, bankEnd);
    assert.match(bank, /ensureAfriexCustomerForSavedPayoutMethod\(params\)/);
    assert.doesNotMatch(bank, /params\.methodData\.providerCustomerId|params\.userData\.afriexCustomerId/);
    assert.ok(sync.indexOf("await ensureAfriexCustomerForSavedPayoutMethod(") <
      sync.indexOf("await createAfriexPaymentMethod("));
    assert.ok(sync.indexOf("await ensureAfriexCustomerForSavedPayoutMethod(") <
      sync.indexOf("Provider payout destination is already active."));
    assert.match(sync, /existingDestinationId && storedMethodCustomerId === customerId/);
    assert.ok(sync.indexOf("await ensureAfriexCustomerForSavedBankPayoutMethod(") <
      sync.lastIndexOf("await createAfriexPaymentMethod("));

    const sendSource = fs.readFileSync(path.join(__dirname, "../src/index.ts"), "utf8");
    const ensureStart = sendSource.indexOf("const ensureAfriexCustomerForUser = async");
    const ensureEnd = sendSource.indexOf("export const ensureAfriexCustomer", ensureStart);
    const ensure = sendSource.slice(ensureStart, ensureEnd);
    assert.match(ensure, /resolveAfriexActivationCustomer\(/);
    assert.match(ensure, /assertCustomer:/);
    assert.match(ensure, /matchesAfriexUserCustomer\(customer, expected/);
    assert.match(ensure, /matchesAfriexUserCustomer\(result\.customer, expected/);
    assert.doesNotMatch(ensure, /if \(storedCustomerId\) \{\s*return \{/);
    const payoutStart = sendSource.indexOf("const processPendingAfriexBankSwiftPayout");
    const payoutEnd = sendSource.indexOf("const fetchAfriexBusinessTransactionStatus", payoutStart);
    const payout = sendSource.slice(payoutStart, payoutEnd);
    assert.match(payout, /const ensuredCustomer = await ensureAfriexCustomerForUser\(senderId\)/);
    assert.match(payout, /!previousCustomerId \|\| previousCustomerId !== providerCustomerId/);
    assert.match(payout, /providerTransactionSubmitStartedAtMs/);
    assert.doesNotMatch(payout, /storedCustomerCountry === customerCountry/);

    const mmDestStart = source.indexOf("const ensureAfriexPayoutDestination = async");
    const mmDestEnd = source.indexOf("const ensureAfriexSenderCustomerForSwiftPayout", mmDestStart);
    const mmDest = source.slice(mmDestStart, mmDestEnd);
    assert.match(mmDest, /resolveLiveAfriexSenderCustomerId\(senderId\)/);
    assert.match(mmDest, /!customerId \|\| customerId !== liveSenderCustomerId/);
    const bankDestStart = source.indexOf("const ensureAfriexBankPayoutDestination = async");
    const bankDestEnd = source.indexOf("const submitAfriexPayout", bankDestStart);
    const bankDest = source.slice(bankDestStart, bankDestEnd);
    assert.match(bankDest, /ensureAfriexSenderCustomerForSwiftPayout\(/);
    assert.match(bankDest, /!previousCustomerId \|\| previousCustomerId !== customerId/);
  });
});
