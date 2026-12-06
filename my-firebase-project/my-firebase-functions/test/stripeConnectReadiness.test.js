"use strict";

const {describe, it} = require("node:test");
const assert = require("node:assert/strict");
const {hasActiveStripeTransferCapability} = require("../lib/stripeConnectReadiness.js");

describe("Stripe seller transfer readiness", () => {
  it("requires an active transfer capability, not merely card payments", () => {
    assert.equal(hasActiveStripeTransferCapability({transfers: "active"}), true);
    assert.equal(hasActiveStripeTransferCapability({transfers: "active", card_payments: "inactive"}), false);
    assert.equal(hasActiveStripeTransferCapability({transfers: "active", card_payments: "active"}), true);
    assert.equal(hasActiveStripeTransferCapability({transfers: "pending", card_payments: "active"}), false);
    assert.equal(hasActiveStripeTransferCapability({transfers: "inactive"}), false);
    assert.equal(hasActiveStripeTransferCapability({}), false);
    assert.equal(hasActiveStripeTransferCapability(null), false);
  });

  it("accepts Stripe legacy accounts while their legacy capability is active", () => {
    assert.equal(hasActiveStripeTransferCapability({legacy_payments: "active", transfers: "inactive"}), true);
    assert.equal(hasActiveStripeTransferCapability({legacy_payments: "inactive"}), false);
  });
});
