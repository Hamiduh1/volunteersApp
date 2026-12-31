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

  it("accepts no-name corridor resolve and fail-closes send-time outages", () => {
    const send = sliceBetween(
      index,
      "const assertReadyAppUserReceiveRoute",
      "const assertAppUserTransferAllowed");
    // Uganda and the other corridors without name enquiry must keep the
    // documented name-lookup-unavailable response as a live route check.
    assert.match(send, /allowNameLookupCustomerConfirmation: true/);
    // Quote/send still require a live Afriex resolve. OTP ownership is not
    // proof that the destination is valid during an outage.
    assert.match(send, /allowUpstreamOutageFallback: false/);
    assert.match(send, /allowOutageCustomerConfirmation: false/);
    assert.doesNotMatch(
      send,
      /allowOutageCustomerConfirmation: params\.methodData\.phoneOwnershipVerified === true/);

    const save = sliceBetween(
      index,
      "const receiveInstitution = await resolveCurrentAfriexMobileMoneyInstitution",
      "const enteredName = asNonEmptyString(payload.registeredName)");
    assert.match(save, /allowOutageCustomerConfirmation: false/);
    assert.match(save, /allowNameLookupCustomerConfirmation: true/);
  });

  it("keeps saved-recipient refresh pending during a resolve outage", () => {
    const refresh = sliceBetween(
      index,
      "export const refreshSavedBeneficiaryVerification",
      "const fetchAfriexInstitutions");
    assert.match(refresh, /allowOutageCustomerConfirmation: false/);
    assert.match(refresh, /allowNameLookupCustomerConfirmation: true/);
    assert.match(
      index,
      /const confirmed = fallback === "CUSTOMER_CONFIRMATION"/);
  });

  it("lets provider activation complete an outage-pending route", () => {
    const legacy = read("../src/legacyDeployedFunctions/index.ts");
    const block = sliceBetween(
      legacy,
      "A route saved while Afriex resolve was down",
      "const countryCode = getAfriexCountryIso2(country);");
    assert.match(block, /PENDING_PROVIDER_VERIFICATION/);
    assert.match(block, /phoneOwnershipVerified !== true/);
    const activation = sliceBetween(
      legacy,
      "const syncAfriexPayoutDestinationForSavedMethod",
      "export const syncAfriexPayoutMethods");
    assert.match(activation, /resolveAfriexMobileMoneyPaymentMethod\(/);
    assert.doesNotMatch(activation, /must not block destination provisioning/);
  });
});
