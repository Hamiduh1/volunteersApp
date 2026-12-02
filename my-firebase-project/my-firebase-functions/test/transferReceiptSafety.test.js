"use strict";

const {describe, it} = require("node:test");
const assert = require("node:assert/strict");
const {isDirectMobileMoneyTransferCollection, transferCollectionReceiptView, transferReceiptStatus} =
  require("../lib/transferReceiptSafety.js");

describe("transfer collection receipt projection", () => {
  const collection = {
    type: "CASH_IN",
    fundingSource: "EXTERNAL_MOBILE_MONEY",
    status: "COMPLETED",
    phone: "sender-phone",
    transferIntent: {mode: "MM_TO_MM", recipientPhone: "recipient-phone"},
  };

  it("does not use a completed collection as proof of delivery", () => {
    const result = transferCollectionReceiptView(collection, null);
    assert.equal(result.status, "COMPLETED");
    assert.equal(result.deliveryProviderStatus, null);
    assert.equal(transferReceiptStatus(result), "PROCESSING_PROVIDER");
    assert.equal(transferReceiptStatus({...result, status: "SUCCESS"}), "PROCESSING_PROVIDER");
    assert.equal(result.transferIntent.recipientPhone, "recipient-phone");
  });

  it("projects linked delivery status without replacing reviewed details", () => {
    const result = transferCollectionReceiptView(collection, {status: "FAILED", phone: "other"});
    assert.equal(result.status, "FAILED");
    assert.equal(result.phone, "sender-phone");
    assert.equal(result.transferIntent.recipientPhone, "recipient-phone");
    assert.equal(transferCollectionReceiptView(collection, {status: "COMPLETED"}).deliveryProviderStatus, "COMPLETED");
    assert.equal(transferReceiptStatus(transferCollectionReceiptView(collection, {status: "COMPLETED"})), "COMPLETED");
  });

  it("recognizes both supported lanes and leaves other requests unchanged", () => {
    assert.equal(isDirectMobileMoneyTransferCollection({...collection, transferIntent: {mode: "APP_USER_MOBILE_MONEY"}}), true);
    const unrelated = {...collection, transferIntent: {mode: "OTHER"}};
    assert.equal(isDirectMobileMoneyTransferCollection(unrelated), false);
    assert.equal(transferCollectionReceiptView(unrelated, {status: "FAILED"}), unrelated);
  });
});
