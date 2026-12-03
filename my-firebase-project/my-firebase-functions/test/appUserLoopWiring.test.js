const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const {describe, it} = require("node:test");

const read = (relative) =>
  fs.readFileSync(path.join(__dirname, relative), "utf8");

const sliceBetween = (source, startMarker, endMarker) => {
  const start = source.indexOf(startMarker);
  assert.ok(start >= 0, `missing marker: ${startMarker}`);
  const end = source.indexOf(endMarker, start);
  assert.ok(end > start, `missing end marker: ${endMarker}`);
  return source.slice(start, end);
};

describe("App User receive-route loop wiring", () => {
  const index = read("../src/index.ts");

  it("lists only receive routes inside the payout scope", () => {
    const listing = sliceBetween(
      index,
      "export const getRecipientPayoutMethods",
      "export const setDefaultPaymentMethod");
    assert.match(
      listing,
      /publicMethod && isAppUserReceiveRouteInPayoutScope\(publicMethod\)/);

    const helper = sliceBetween(
      index,
      "const isAppUserReceiveRouteInPayoutScope",
      "export const getRecipientPayoutMethods");
    assert.match(helper, /assertTransferDestinationCorridor/);
    assert.match(helper, /assertAfriexMobileMoneyPayoutProductionScope/);
    assert.match(helper, /assertAfriexBankSwiftProductionScope/);
  });

  it("accepts OTP-proven ownership during an Afriex route-check outage", () => {
    const send = sliceBetween(
      index,
      "const assertReadyAppUserReceiveRoute",
      "const assertAppUserTransferAllowed");
    assert.match(
      send,
      /allowOutageCustomerConfirmation: params\.methodData\.phoneOwnershipVerified === true/);
    // NG/GH still require a live name enquiry at send time.
    assert.match(
      send,
      /allowUpstreamOutageFallback: !afriexMobileMoneySupportsNameEnquiry/);

    const save = sliceBetween(
      index,
      "const receiveInstitution = await resolveCurrentAfriexMobileMoneyInstitution",
      "const enteredName = asNonEmptyString(payload.registeredName)");
    assert.match(save, /allowOutageCustomerConfirmation: true/);
    assert.match(save, /allowNameLookupCustomerConfirmation: true/);
  });

  it("lets provider activation complete an outage-pending route", () => {
    const legacy = read("../src/legacyDeployedFunctions/index.ts");
    const block = sliceBetween(
      legacy,
      "A route saved while Afriex resolve was down",
      "const countryCode = getAfriexCountryIso2(country);");
    assert.match(block, /PENDING_PROVIDER_VERIFICATION/);
    assert.match(block, /phoneOwnershipVerified !== true/);
  });
});
