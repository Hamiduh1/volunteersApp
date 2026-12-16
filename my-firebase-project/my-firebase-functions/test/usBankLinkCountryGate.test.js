"use strict";

const {describe, it} = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

describe("US bank linking country gate", () => {
  const source = fs.readFileSync(
    path.join(__dirname, "../src/index.ts"),
    "utf8"
  );

  it("rejects US bank setup and save unless the profile country is the United States", () => {
    const helper = source.slice(
      source.indexOf("const assertRegisteredUsProfileForUsBankLink"),
      source.indexOf("const assertFundingMatchesSenderLocale")
    );
    assert.match(helper, /senderIso !== "US"/);
    assert.match(helper, /US bank linking is only available when your profile country is the United States/);

    const setupIntent = source.slice(
      source.indexOf("export const createUsBankAccountSetupIntent"),
      source.indexOf("export const addUsBankAccountFromFinancialConnections")
    );
    assert.match(setupIntent, /assertRegisteredUsProfileForUsBankLink\(userData\);/);

    const saveLinkedBank = source.slice(
      source.indexOf("export const addUsBankAccountFromFinancialConnections"),
      source.indexOf("export const attachExternalAccount")
    );
    assert.match(saveLinkedBank, /assertRegisteredUsProfileForUsBankLink\(userData\);/);
  });
});
