"use strict";

const {describe, it} = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

describe("bank and SWIFT send-loop wiring", () => {
  const source = fs.readFileSync(path.join(__dirname, "../src/index.ts"), "utf8");
  const rules = fs.readFileSync(
    path.join(__dirname, "../../firestore.rules"),
    "utf8"
  );

  it("applies production payout caps to SWIFT as well as local bank", () => {
    assert.match(
      source,
      /route === "BANK" \|\| route === "SWIFT"/
    );
    assert.match(
      source,
      /providerDestinationRoute === "BANK" \|\| providerDestinationRoute === "SWIFT"/
    );
    assert.match(
      source,
      /providerDeliveryRoute === "BANK" \|\| providerDeliveryRoute === "SWIFT"/
    );
  });

  it("fails closed when Nigeria or Ghana bank name lookup is unavailable", () => {
    const resolver = source.slice(
      source.indexOf("Nigeria and Ghana support account-name enquiry"),
      source.indexOf("const verifyAfriexSwiftInstitution")
    );
    assert.match(resolver, /AFRIEX_NAME_LOOKUP_UNAVAILABLE/);
    assert.match(resolver, /could not confirm the account-holder name/);
    assert.match(resolver, /throw new functions.https.HttpsError/);
  });

  it("requires a checksum-valid IBAN on euro local-bank routes", () => {
    assert.match(source, /assertEurLocalBankIbanIfRequired/);
    assert.match(source, /isValidIban\(accountNumber\)/);
  });

  it("blocks China local bank before quote or save", () => {
    assert.match(source, /destinationRoute === "BANK" && resolved\.iso2 === "CN"/);
    assert.doesNotMatch(
      source.slice(
        source.indexOf("const AFRIEX_BANK_PAYOUT_LIVE"),
        source.indexOf("const AFRIEX_BANK_PAYOUT_CURRENCY_BY_ISO2")
      ),
      /"CN"/
    );
  });

  it("keeps beneficiary create and update server-owned", () => {
    assert.match(rules, /match \/beneficiaries\/\{phone\}/);
    assert.match(rules, /allow create, update: if false;/);
    assert.match(source, /Add this bank recipient again through recipient verification/);
  });
});
