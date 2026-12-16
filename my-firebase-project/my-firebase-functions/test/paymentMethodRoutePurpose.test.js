"use strict";

const {describe, it} = require("node:test");
const assert = require("node:assert/strict");
const {
  REMITTANCE_FUNDING_ROUTE,
  APP_USER_RECEIVE_ROUTE,
  effectiveMobileMoneyRoutePurpose,
  isDuplicateMobileMoneyRoute,
  mobileMoneyPaymentMethodDedupeKey,
  normalizePaymentMethodRoutePurpose,
  shouldActivateAppUserReceiveOnSync,
} = require("../lib/paymentMethodRoutePurpose.js");

const toSafeKeyPart = (value) => {
  const safe = String(value || "").replace(/[^a-z0-9_-]/g, "");
  return safe || "na";
};

describe("mobile money route purpose", () => {
  it("treats missing labels as remittance funding", () => {
    assert.equal(normalizePaymentMethodRoutePurpose(""), "");
    assert.equal(effectiveMobileMoneyRoutePurpose(undefined), REMITTANCE_FUNDING_ROUTE);
    assert.equal(effectiveMobileMoneyRoutePurpose("app-user-receive"), APP_USER_RECEIVE_ROUTE);
  });

  it("lets an older remittance number save again as App User receive", () => {
    const olderRemittance = {
      phoneNumber: "256700000001",
      network: "MTN",
    };
    const appUserSave = {
      phoneNumber: "256700000001",
      network: "MTN",
      routePurpose: APP_USER_RECEIVE_ROUTE,
    };
    assert.equal(isDuplicateMobileMoneyRoute(olderRemittance, appUserSave), false);
  });

  it("keeps the same number on the same route as already saved", () => {
    const savedAppUser = {
      phoneNumber: "256700000001",
      network: "MTN",
      routePurpose: APP_USER_RECEIVE_ROUTE,
    };
    const secondAppUserSave = {
      phoneNumber: "256700000001",
      network: "MTN",
      routePurpose: APP_USER_RECEIVE_ROUTE,
    };
    const savedRemittance = {
      phoneNumber: "256700000001",
      network: "MTN",
      routePurpose: REMITTANCE_FUNDING_ROUTE,
    };
    const secondRemittanceSave = {
      phoneNumber: "+256 700 000 001",
      network: "mtn",
    };
    assert.equal(isDuplicateMobileMoneyRoute(savedAppUser, secondAppUserSave), true);
    assert.equal(isDuplicateMobileMoneyRoute(savedRemittance, secondRemittanceSave), true);
  });

  it("builds separate duplicate keys for funding and receive", () => {
    const fundingKey = mobileMoneyPaymentMethodDedupeKey(
      "mtn",
      "256700000001",
      REMITTANCE_FUNDING_ROUTE,
      toSafeKeyPart
    );
    const receiveKey = mobileMoneyPaymentMethodDedupeKey(
      "mtn",
      "256700000001",
      APP_USER_RECEIVE_ROUTE,
      toSafeKeyPart
    );
    const legacyKey = mobileMoneyPaymentMethodDedupeKey(
      "mtn",
      "256700000001",
      undefined,
      toSafeKeyPart
    );
    assert.equal(fundingKey, "mobile_mtn_256700000001_remittance_funding");
    assert.equal(receiveKey, "mobile_mtn_256700000001_app_user_receive");
    assert.equal(legacyKey, fundingKey);
  });

  it("keeps explicit remittance saves off the App User receive sync path", () => {
    assert.equal(shouldActivateAppUserReceiveOnSync("REMITTANCE_FUNDING"), false);
    assert.equal(shouldActivateAppUserReceiveOnSync("APP_USER_RECEIVE"), true);
    assert.equal(shouldActivateAppUserReceiveOnSync(undefined), true);
  });
});
