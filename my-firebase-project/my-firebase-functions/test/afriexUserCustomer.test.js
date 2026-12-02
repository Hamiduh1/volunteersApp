"use strict";

const {describe, it} = require("node:test");
const assert = require("node:assert/strict");
const {
  afriexPhonesMatch,
  createOrMatchAfriexUserCustomer,
  duplicateAfriexUserCustomerId,
  hasMatchingAfriexBvn,
  matchesAfriexUserCustomer,
} = require("../lib/afriexUserCustomer.js");

const expected = {
  fullName: "Jane Smith", email: "jane@example.com",
  phone: "+2348192837465", countryCode: "NG",
};
const customer = {
  customerId: "customer123", name: "Jane Smith", email: "jane@example.com",
  phone: "+2348192837465", countryCode: "NG", reference: "afx123",
};
const conflict = (code, status = 409, id = "customer123") => ({
  response: {status, data: {code, details: {data: {customerId: id}}}},
});
const options = (overrides = {}) => ({
  expected, create: async () => customer,
  fetchExisting: async () => { throw new Error("unexpected lookup"); },
  ...overrides,
});

describe("Afriex signed-in customer creation", () => {
  it("accepts a matching created customer and preserves its response", async () => {
    const result = await createOrMatchAfriexUserCustomer(options());
    assert.equal(result.customer.reference, "afx123");
    assert.equal(result.reused, false);
  });

  it("fetches and matches either documented duplicate conflict", async () => {
    for (const code of ["EMAIL_ALREADY_EXISTS", "PHONE_NUMBER_ALREADY_EXISTS"]) {
      let requested;
      const result = await createOrMatchAfriexUserCustomer(options({
        create: async () => { throw conflict(code); },
        fetchExisting: async (id) => { requested = id; return customer; },
      }));
      assert.equal(requested, "customer123");
      assert.equal(result.reused, true);
    }
  });

  it("adopts a 409 conflict when country was kept from reactivation", async () => {
    const result = await createOrMatchAfriexUserCustomer(options({
      create: async () => { throw conflict("EMAIL_ALREADY_EXISTS"); },
      fetchExisting: async () => ({...customer, countryCode: "UG"}),
    }));
    assert.equal(result.reused, true);
    assert.equal(result.customer.countryCode, "UG");
  });

  it("compares phones by digits so formatting drift does not fail create", async () => {
    const result = await createOrMatchAfriexUserCustomer(options({
      create: async () => ({...customer, phone: "2348192837465"}),
    }));
    assert.equal(result.reused, false);
  });

  it("rejects hard identity mismatches even on a successful create", async () => {
    for (const changed of [
      {phone: "+2348192837000"},
      {email: "different@example.com"},
      {customerId: "../invalid"},
    ]) {
      await assert.rejects(createOrMatchAfriexUserCustomer(options({
        create: async () => ({...customer, ...changed}),
      })), /could not be matched/);
    }
  });

  it("adopts successful create when Afriex kept a prior countryCode", async () => {
    const result = await createOrMatchAfriexUserCustomer(options({
      create: async () => ({...customer, countryCode: "GH"}),
    }));
    assert.equal(result.reused, false);
    assert.equal(result.customer.countryCode, "GH");
  });

  it("adopts email conflict even when Afriex phone differs", async () => {
    const result = await createOrMatchAfriexUserCustomer(options({
      create: async () => { throw conflict("EMAIL_ALREADY_EXISTS"); },
      fetchExisting: async () => ({
        ...customer,
        phone: "+256700000000",
        name: "Other Name",
      }),
    }));
    assert.equal(result.reused, true);
    assert.equal(result.customer.phone, "+256700000000");
  });

  it("adopts phone conflict even when Afriex email differs", async () => {
    const result = await createOrMatchAfriexUserCustomer(options({
      create: async () => { throw conflict("PHONE_NUMBER_ALREADY_EXISTS"); },
      fetchExisting: async () => ({
        ...customer,
        email: "other@example.com",
      }),
    }));
    assert.equal(result.reused, true);
    assert.equal(result.customer.email, "other@example.com");
  });

  it("matches national and E.164 phone digit forms", () => {
    assert.equal(afriexPhonesMatch("+15551234567", "5551234567"), true);
    assert.equal(afriexPhonesMatch("+2348192837465", "8192837465"), true);
    assert.equal(afriexPhonesMatch("+2348192837465", "+2348192837000"), false);
  });

  it("rejects mismatched conflict IDs and propagates lookup failures", async () => {
    await assert.rejects(createOrMatchAfriexUserCustomer(options({
      create: async () => { throw conflict("EMAIL_ALREADY_EXISTS"); },
      fetchExisting: async () => ({...customer, customerId: "other"}),
    })), /could not be matched/);
    await assert.rejects(createOrMatchAfriexUserCustomer(options({
      create: async () => { throw conflict("PHONE_NUMBER_ALREADY_EXISTS"); },
      fetchExisting: async () => { throw new Error("lookup failed"); },
    })), /lookup failed/);
  });

  it("does not adopt IDs from other errors or malformed IDs", () => {
    for (const error of [conflict("OTHER"), conflict("EMAIL_ALREADY_EXISTS", 500),
      conflict("EMAIL_ALREADY_EXISTS", 409, "../bad"), {}]) {
      assert.equal(duplicateAfriexUserCustomerId(error), null);
    }
  });

  it("adopts conflict IDs from HTTP 400 with documented codes", () => {
    assert.equal(
      duplicateAfriexUserCustomerId(conflict("PHONE_NUMBER_ALREADY_EXISTS", 400)),
      "customer123"
    );
  });

  it("allows country mismatch when opted in; rejects otherwise", () => {
    assert.equal(
      matchesAfriexUserCustomer(
        {...customer, countryCode: "UG"},
        expected,
        {allowCountryMismatch: true}
      ),
      true
    );
    assert.equal(
      matchesAfriexUserCustomer({...customer, countryCode: "UG"}, expected),
      false
    );
  });
});

describe("Afriex BVN response evidence", () => {
  it("accepts only the matching documented KYC response", () => {
    const bvn = "22222222222";
    assert.equal(hasMatchingAfriexBvn({meta: {kyc: {data: {BVN: bvn}}}}, bvn), true);
    assert.equal(hasMatchingAfriexBvn({meta: {kyc: {data: {BVN: "33333333333"}}}}, bvn), false);
    assert.equal(hasMatchingAfriexBvn({meta: {kyc: {data: {}}}}, bvn), false);
    assert.equal(hasMatchingAfriexBvn({}, bvn), false);
  });
});
