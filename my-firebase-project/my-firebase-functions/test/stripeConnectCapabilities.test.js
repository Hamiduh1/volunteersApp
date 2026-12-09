"use strict";
const {test} = require("node:test");
const assert = require("node:assert/strict");
const {
  isStripeTransfersWithoutCardPaymentsError,
  sellerCapabilitiesToRequest,
  sellerCapabilityPair,
} = require("../lib/stripeConnectCapabilities.js");

test("seller setup requests card payments and transfers together", () => {
  const pair = sellerCapabilityPair();
  for (const capabilities of [
    undefined,
    {},
    {card_payments: "inactive", transfers: "active"},
    {card_payments: "active", transfers: "inactive"},
    {card_payments: "inactive", transfers: "inactive"},
    {card_payments: "unrequested", transfers: "unrequested"},
    {card_payments: {status: "inactive"}, transfers: {status: "inactive"}},
  ]) {
    assert.deepEqual(sellerCapabilitiesToRequest(capabilities), pair);
  }
  assert.equal(
    sellerCapabilitiesToRequest({card_payments: "pending", transfers: "active"}),
    null
  );
  assert.equal(
    sellerCapabilitiesToRequest({
      card_payments: {status: "active"},
      transfers: {status: "pending"},
    }),
    null
  );
});

test("detects Stripe transfers-without-card_payments controller error", () => {
  assert.equal(
    isStripeTransfersWithoutCardPaymentsError(
      "You cannot request the transfers capability without card_payments capability for account when controller[dashboard] type = full which includes start accounts"
    ),
    true
  );
  assert.equal(
    isStripeTransfersWithoutCardPaymentsError("No such account"),
    false
  );
});
