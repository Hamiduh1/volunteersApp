"use strict";
const {test} = require("node:test");
const assert = require("node:assert/strict");
const {isValidOptionalCountryList} = require("../lib/transferCountryPolicy.js");
test("rejects malformed configured card collection country lists", () => {
  assert.equal(isValidOptionalCountryList(""), true);
  assert.equal(isValidOptionalCountryList("UG, KE"), true);
  assert.equal(isValidOptionalCountryList("STRIPE"), false);
  assert.equal(isValidOptionalCountryList("UG,STRIPE"), false);
  assert.equal(isValidOptionalCountryList("UG,"), false);
});
