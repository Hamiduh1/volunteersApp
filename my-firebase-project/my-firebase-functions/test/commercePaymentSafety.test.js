"use strict";
const {test} = require("node:test");
const assert = require("node:assert/strict");
const {isPendingStripeCommerceStatus} = require("../lib/commercePaymentSafety.js");

test("another payment rail stays blocked while Stripe checkout or payment is processing", () => {
  for (const status of ["CHECKOUT_CREATING", "CHECKOUT_READY", "PENDING_CHECKOUT", "payment_processing", "RECONCILIATION_REQUIRED"]) {
    assert.equal(isPendingStripeCommerceStatus(status), true, status);
  }
  for (const status of ["PAID", "FULFILLED", "FAILED", "EXPIRED", ""]) {
    assert.equal(isPendingStripeCommerceStatus(status), false, status);
  }
});
