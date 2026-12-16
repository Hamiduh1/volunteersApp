"use strict";

const {describe, it} = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

describe("saved mobile money institution rematch", () => {
  it("falls back to the saved provider name when an older institution code is gone", () => {
    const source = fs.readFileSync(
      path.join(__dirname, "../src/index.ts"),
      "utf8"
    );
    const matcher = source.slice(
      source.indexOf("const findCurrentAfriexInstitution"),
      source.indexOf("const resolveCurrentAfriexMobileMoneyInstitution")
    );
    assert.match(matcher, /if \(codeMatch\) return codeMatch;/);
    assert.match(matcher, /normalizeAfriexToken\(institution\.institutionName\) === normalizedName/);
    assert.doesNotMatch(
      matcher,
      /if \(normalizedCode\) \{\s*return institutions\.find/
    );
  });
});
