"use strict";
const {test} = require("node:test");
const assert = require("node:assert/strict");
const {sellerCapabilitiesToRequest} = require("../lib/stripeConnectCapabilities.js");

test("seller setup requests card payments and transfers together", () => {
  const pair = {card_payments: {requested: true}, transfers: {requested: true}};
  for (const capabilities of [undefined, {}, {card_payments: "inactive", transfers: "active"},
    {card_payments: "active", transfers: "inactive"}, {card_payments: "inactive", transfers: "inactive"}]) {
    assert.deepEqual(sellerCapabilitiesToRequest(capabilities), pair);
  }
  assert.equal(sellerCapabilitiesToRequest({card_payments: "pending", transfers: "active"}), null);
});
