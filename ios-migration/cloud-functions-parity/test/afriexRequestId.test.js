"use strict";

const {describe, it} = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const {AxiosHeaders} = require("axios");
const {afriexRequestIdFromError} = require("../lib/afriexRequestId.js");

describe("Afriex request ID diagnostics", () => {
  it("extracts a request ID from plain and Axios headers", () => {
    assert.equal(afriexRequestIdFromError({response: {
      headers: {"x-request-id": "req-123_ABC"},
    }}), "req-123_ABC");
    assert.equal(afriexRequestIdFromError({response: {
      headers: new AxiosHeaders({"X-Request-Id": "req-456"}),
    }}), "req-456");
  });

  it("does not return missing, malformed, or unsafe values", () => {
    for (const error of [null, {}, {response: {}}, {response: {
      headers: {"x-request-id": "bad\nsecret"},
    }}, {response: {headers: {"x-request-id": "x".repeat(129)}}}]) {
      assert.equal(afriexRequestIdFromError(error), null);
    }
  });

  it("logs the request ID without the raw provider error message", () => {
    const source = fs.readFileSync(path.join(__dirname, "../src/index.ts"), "utf8");
    const start = source.indexOf('functions.logger.warn("Afriex recipient resolution rejected"');
    const end = source.indexOf("});", start);
    assert.ok(start >= 0 && end > start);
    const log = source.slice(start, end);
    assert.match(log, /providerRequestId: afriexRequestIdFromError\(error\)/);
    assert.doesNotMatch(log, /providerMessage/);
  });
});
