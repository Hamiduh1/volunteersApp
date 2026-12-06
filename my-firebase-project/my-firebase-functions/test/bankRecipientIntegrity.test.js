"use strict";
const {test} = require("node:test");
const assert = require("node:assert/strict");
const {bankRecipientQuoteFingerprint, fundingMethodQuoteFingerprint, isOwnedAchSetup, isValidAbaRouting, isValidIban} = require("../lib/bankRecipientIntegrity.js");

test("quote binding changes for account and SWIFT intermediary changes", () => {
  const recipient = {id: "recipient", country: "GB", accountNumber: "12345678", bankCode: "BANKGB2L", correspondentBankName: "Bank A"};
  const original = bankRecipientQuoteFingerprint("quote", "SWIFT", recipient);
  assert.notEqual(original, bankRecipientQuoteFingerprint("quote", "SWIFT", {...recipient, accountNumber: "87654321"}));
  assert.notEqual(original, bankRecipientQuoteFingerprint("quote", "SWIFT", {...recipient, correspondentBankName: "Bank B"}));
  assert.notEqual(original, bankRecipientQuoteFingerprint("quote2", "SWIFT", recipient));
});

test("mobile recipient edits invalidate the reviewed quote", () => {
  const recipient = {id: "recipient", name: "Alice", country: "Uganda", mobileNumber: "+256700000001", bankCode: "MTN"};
  const original = bankRecipientQuoteFingerprint("quote", "MOBILE_MONEY", recipient);
  assert.notEqual(original, bankRecipientQuoteFingerprint("quote", "MOBILE_MONEY", {...recipient, mobileNumber: "+256700000002"}));
  assert.notEqual(original, bankRecipientQuoteFingerprint("quote", "MOBILE_MONEY", {...recipient, name: "Bob"}));
});

test("quote binding changes when a card or mobile funding route is replaced", () => {
  const card = {chargePaymentMethodId: "pm_old", chargeCustomerId: "cus_1"};
  assert.notEqual(fundingMethodQuoteFingerprint("quote", "EXTERNAL_CARD", card),
    fundingMethodQuoteFingerprint("quote", "EXTERNAL_CARD", {...card, chargePaymentMethodId: "pm_new"}));
  const mobile = {phoneNumber: "+256700000001", network: "A"};
  assert.notEqual(fundingMethodQuoteFingerprint("quote", "EXTERNAL_MOBILE_MONEY", mobile),
    fundingMethodQuoteFingerprint("quote", "EXTERNAL_MOBILE_MONEY", {...mobile, phoneNumber: "+256700000002"}));
});

test("ACH confirmation requires the matching customer, method, owner and flow", () => {
  const setup = {actualCustomer: "cus_1", expectedCustomer: "cus_1", actualMethod: "pm_1", expectedMethod: "pm_1", actualUser: "u1", expectedUser: "u1", flow: "wallet_us_bank_link"};
  assert.equal(isOwnedAchSetup(setup), true);
  for (const change of [{actualCustomer: "cus_2"}, {actualMethod: "pm_2"}, {actualUser: "u2"}, {flow: "other"}, {actualUser: null}]) {
    assert.equal(isOwnedAchSetup({...setup, ...change}), false);
  }
});

test("checks routing and IBAN checksums", () => {
  assert.equal(isValidAbaRouting("021000021"), true);
  assert.equal(isValidAbaRouting("021000022"), false);
  assert.equal(isValidAbaRouting("000000000"), false);
  assert.equal(isValidIban("GB82 WEST 1234 5698 7654 32"), true);
  assert.equal(isValidIban("GB83 WEST 1234 5698 7654 32"), false);
});
