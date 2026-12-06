"use strict";

const {describe, it} = require("node:test");
const assert = require("node:assert/strict");
const {isStripeCardDestinationInScope} = require("../lib/stripeRemittanceScope.js");

describe("card-funded destination scope", () => {
  const mobileCountries = new Set(["UG", "GH", "KE"]);

  it("limits mobile money delivery to the configured countries", () => {
    assert.equal(isStripeCardDestinationInScope("MOBILE_MONEY", "ug", mobileCountries), true);
    assert.equal(isStripeCardDestinationInScope("MOBILE_MONEY", "US", mobileCountries), false);
    assert.equal(isStripeCardDestinationInScope("MOBILE_MONEY", "UG", new Set()), false);
  });

  it("does not apply mobile money countries to local bank or SWIFT", () => {
    assert.equal(isStripeCardDestinationInScope("BANK", "US", mobileCountries), true);
    assert.equal(isStripeCardDestinationInScope("BANK", "NG", mobileCountries), true);
    assert.equal(isStripeCardDestinationInScope("SWIFT", "SE", mobileCountries), true);
  });

  it("requires a resolved supported rail and a valid destination country", () => {
    assert.equal(isStripeCardDestinationInScope("APP_USER", "US", mobileCountries), false);
    assert.equal(isStripeCardDestinationInScope("CARD", "US", mobileCountries), false);
    assert.equal(isStripeCardDestinationInScope("BANK", "", mobileCountries), false);
  });
});
