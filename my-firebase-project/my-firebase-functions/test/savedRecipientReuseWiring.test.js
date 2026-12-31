"use strict";

const {describe, it} = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

describe("saved mobile money verification reuse wiring", () => {
  const source = fs.readFileSync(
    path.join(__dirname, "../src/index.ts"),
    "utf8"
  );

  it("loads the stored recipient proof for transfer-time reuse", () => {
    const loader = source.slice(
      source.indexOf("const loadVerifiedMobileMoneyBeneficiaryRecord"),
      source.indexOf("const resolveAfriexBankSwiftInstitution")
    );
    assert.match(loader, /stored,/);
    assert.match(loader, /hasServerIssuedBeneficiaryProof\(stored\)/);
  });

  it("reuses saved proof from the stored recipient at send time", () => {
    const create = source.slice(
      source.indexOf("export const createBeneficiaryVerification"),
      source.indexOf("export const applyApprovedBeneficiaryVerification")
    );
    assert.match(
      create,
      /savedMobileMoneyRecord = savedBeneficiary\?\.stored/
    );
    assert.match(
      create,
      /canReuseSavedMobileMoneyVerification\(savedMobileMoneyRecord\)/
    );
    assert.doesNotMatch(
      create,
      /canReuseSavedMobileMoneyVerification\(beneficiary/
    );
    assert.doesNotMatch(
      create,
      /savedMobileMoneyOmitsProviderNameCheck/
    );
  });
});
