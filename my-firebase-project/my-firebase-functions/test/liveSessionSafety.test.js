"use strict";
const {test} = require("node:test");
const assert = require("node:assert/strict");
const {isActiveLiveSessionStatus} = require("../lib/liveSessionSafety.js");

test("only explicit active live states can obtain live access", () => {
  for (const status of ["live", "ACTIVE", " Started "]) assert.equal(isActiveLiveSessionStatus(status), true);
  for (const status of ["INACTIVE", "NOT_LIVE", "ENDED_LIVE", "UNSTARTED", "ENDED", ""]) {
    assert.equal(isActiveLiveSessionStatus(status), false, status);
  }
});
