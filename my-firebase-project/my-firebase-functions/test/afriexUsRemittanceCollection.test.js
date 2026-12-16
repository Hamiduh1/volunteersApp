const {test} = require("node:test");
const assert = require("node:assert/strict");
const {
  validateAfriexUsCollectionIntent,
  matchesAfriexUsCollectionEvidence,
  nextSandboxRemittanceState,
} = require("../lib/afriexUsRemittanceCollection");

const intent = {
  senderCountry: "US", fundingCurrency: "USD", destinationRoute: "MOBILE_MONEY",
  channel: "CARD", merchantReference: "remittance-test", amountMinor: 1000,
};
const evidence = {
  authenticated: true, merchantReference: "remittance-test", currency: "USD",
  amountMinor: 1000, providerTransactionId: "provider-test", collectionSettled: true,
  fundsAvailableForPayout: true,
};

test("scope accepts US USD mobile-money card and virtual-account intents only", () => {
  assert.equal(validateAfriexUsCollectionIntent(intent), true);
  assert.equal(validateAfriexUsCollectionIntent({...intent, channel: "VIRTUAL_BANK_ACCOUNT"}), true);
  for (const invalid of [
    {senderCountry: "CA"}, {fundingCurrency: "UGX"}, {destinationRoute: "BANK"},
    {channel: "MOBILE_MONEY"}, {amountMinor: 99}, {amountMinor: 100.5}, {merchantReference: " "},
  ]) assert.equal(validateAfriexUsCollectionIntent({...intent, ...invalid}), false);
});

test("simulation needs collection before payout and rejects terminal replays", () => {
  const next = nextSandboxRemittanceState;
  assert.equal(next("COLLECTION_PENDING", "PAYOUT_SUCCEEDS"), null);
  assert.equal(next("COLLECTION_PENDING", "COLLECTION_SUCCEEDS"), "PAYOUT_IN_PROGRESS");
  assert.equal(next("PAYOUT_IN_PROGRESS", "PAYOUT_SUCCEEDS"), "COMPLETED");
  assert.equal(next("COLLECTION_PENDING", "COLLECTION_FAILS"), "COLLECTION_FAILED");
  assert.equal(next("PAYOUT_IN_PROGRESS", "PAYOUT_FAILS"), "PAYOUT_FAILED");
  assert.equal(next("COLLECTION_FAILED", "COLLECTION_SUCCEEDS"), null);
  assert.equal(next("COMPLETED", "PAYOUT_SUCCEEDS"), null);
});

test("untrusted, incomplete, mismatched or unavailable funds cannot match", () => {
  assert.equal(matchesAfriexUsCollectionEvidence(intent, evidence), true);
  for (const invalid of [
    {authenticated: false}, {merchantReference: "other"}, {currency: "UGX"},
    {amountMinor: 999}, {providerTransactionId: ""}, {collectionSettled: false},
    {fundsAvailableForPayout: false},
  ]) assert.equal(matchesAfriexUsCollectionEvidence(intent, {...evidence, ...invalid}), false);
});
