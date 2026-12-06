"use strict";
const {test} = require("node:test");
const assert = require("node:assert/strict");
const {duplicatePhoneCustomerId, resolveAfriexPayoutCustomer} = require("../lib/afriexCustomerReuse.js");

const conflict = (code = "PHONE_NUMBER_ALREADY_EXISTS", customerId = "customer-123", status = 409) => ({
  response: {status, data: {code, details: {data: {customerId}}}},
});
const expected = {expectedName: "Jane Doe", expectedPhone: "+256700123456", expectedCountry: "UG"};
const matching = {customerId: "customer-123", phone: "+256 700 123456", name: " JANE   DOE ", countryCode: "ug"};

test("new customer creation uses its returned identifier without a lookup", async () => {
  assert.equal(await resolveAfriexPayoutCustomer({...expected, create: async () => ({id: "new-customer"}),
    fetchExisting: async () => { throw Error("unexpected lookup"); }}), "new-customer");
});

test("duplicate phone reuses the verified Afriex customer", async () => {
  const id = await resolveAfriexPayoutCustomer({...expected, create: async () => { throw conflict(); },
    fetchExisting: async (requested) => { assert.equal(requested, "customer-123"); return matching; }});
  assert.equal(id, "customer-123");
});

test("rejects mismatched or incomplete existing customer details", async () => {
  for (const changed of [
    {customerId: "other"}, {phone: "+256700999999"}, {name: "Another Person"},
    {countryCode: "KE"}, {phone: ""}, {name: ""}, {countryCode: ""},
  ]) {
    await assert.rejects(resolveAfriexPayoutCustomer({...expected, create: async () => { throw conflict(); },
      fetchExisting: async () => ({...matching, ...changed})}), /could not be verified/);
  }
});

test("does not reuse email conflicts, malformed ids, or unrelated errors", async () => {
  for (const error of [
    conflict("EMAIL_ALREADY_EXISTS"), conflict(undefined, "../bad"),
    conflict(undefined, "customer-123", 500), new Error("timeout"),
  ]) {
    assert.equal(duplicatePhoneCustomerId(error), null);
    await assert.rejects(resolveAfriexPayoutCustomer({...expected, create: async () => { throw error; },
      fetchExisting: async () => { throw Error("unexpected lookup"); }}), (actual) => actual === error);
  }
});

test("does not proceed when lookup fails or a new customer has no id", async () => {
  await assert.rejects(resolveAfriexPayoutCustomer({...expected, create: async () => { throw conflict(); },
    fetchExisting: async () => { throw Error("provider unavailable"); }}), /provider unavailable/);
  await assert.rejects(resolveAfriexPayoutCustomer({...expected, create: async () => ({}),
    fetchExisting: async () => matching}), /did not return customerId/);
});
