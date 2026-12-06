"use strict";
const {test} = require("node:test");
const assert = require("node:assert/strict");
const {marketplaceOpenListingCount} = require("../lib/marketplaceListingSafety.js");

test("listing cap counts active listings and excludes sold or deleted listings", () => {
  assert.equal(marketplaceOpenListingCount([
    {status: "AVAILABLE"}, {status: "active"}, {status: " OPEN "},
    {status: "SOLD"}, {status: "AVAILABLE", isDeleted: true}, {status: "DELETED"},
  ]), 3);
  assert.equal(marketplaceOpenListingCount([{}, {status: null}]), 2);
});
