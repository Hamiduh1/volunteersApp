"use strict";
const {test} = require("node:test");
const assert = require("node:assert/strict");
const {isSafeSponsoredAdTarget, sponsoredAdMediaWithinLimit} = require("../lib/sponsoredAdSafety.js");

test("ad links require HTTPS and cannot contain credentials", () => {
  assert.equal(isSafeSponsoredAdTarget("https://example.org/ad"), true);
  assert.equal(isSafeSponsoredAdTarget(""), true);
  for (const url of ["http://example.org", "javascript:alert(1)", "https://user:pass@example.org", "https://"]) {
    assert.equal(isSafeSponsoredAdTarget(url), false, url);
  }
});

test("media limit counts unique uploads across both fields", () => {
  const urls = Array.from({length: 8}, (_, index) => `upload-${index}`);
  assert.equal(sponsoredAdMediaWithinLimit(urls, [urls[0]]), true);
  assert.equal(sponsoredAdMediaWithinLimit(urls, ["another-upload"]), false);
});
