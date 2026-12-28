const fs = require("fs");
const path = require("path");
const test = require("node:test");
const assert = require("node:assert/strict");

const functionsSource = fs.readFileSync(
  path.join(__dirname, "../src/index.ts"),
  "utf8"
);

const sliceExport = (name, nextName) => {
  const start = functionsSource.indexOf(`export const ${name}`);
  const end = functionsSource.indexOf(`export const ${nextName}`);
  assert.ok(start >= 0, `${name} is missing`);
  assert.ok(end > start, `${nextName} should follow ${name}`);
  return functionsSource.slice(start, end);
};

test("iPhone and Android claims write both device-session records", () => {
  const accountClaim = sliceExport("claimAccountDeviceSession", "releaseAccountDeviceSession");
  const activeClaim = sliceExport("claimActiveDeviceSession", "releaseActiveDeviceSession");

  assert.match(accountClaim, /account_security/);
  assert.match(accountClaim, /activeDeviceId: deviceId/);
  assert.match(accountClaim, /clearedDevicePushRoutingFields/);
  assert.match(activeClaim, /account_security/);
  assert.match(activeClaim, /activeDeviceId: deviceId/);
  assert.match(activeClaim, /requiresConfirmation: true/);
  assert.match(activeClaim, /clearedDevicePushRoutingFields/);
  assert.match(functionsSource, /messagingToken: admin\.firestore\.FieldValue\.delete\(\)/);
  assert.match(functionsSource, /pushToken: admin\.firestore\.FieldValue\.delete\(\)/);
});

test("iPhone and Android releases clear both device-session records", () => {
  const accountRelease = sliceExport("releaseAccountDeviceSession", "getConversationCallAvailability");
  const activeRelease = sliceExport("releaseActiveDeviceSession", "registerUserPushTokens");

  assert.match(accountRelease, /account_security/);
  assert.match(accountRelease, /activeDeviceId: admin\.firestore\.FieldValue\.delete\(\)/);
  assert.match(activeRelease, /account_security/);
  assert.match(activeRelease, /activeDeviceId: admin\.firestore\.FieldValue\.delete\(\)/);
  assert.match(accountRelease, /if \(!ownsLease && !ownsRouting\)/);
  assert.match(activeRelease, /if \(!ownsRouting && !ownsLease\)/);
  assert.match(accountRelease, /clearedDevicePushRoutingFields/);
  assert.match(activeRelease, /clearedDevicePushRoutingFields/);
});

test("legacy push registration cannot restore a replaced phone", () => {
  const register = sliceExport("registerUserPushTokens", "seedLegalDocuments");
  assert.match(register, /if \(activeDeviceId \|\| leaseDeviceId\)/);
  assert.match(register, /activeOnAnotherPhone: true/);
  assert.match(register, /payload\.messagingToken = admin\.firestore\.FieldValue\.delete\(\)/);
});

test("clients cannot rewrite the active phone lease", () => {
  const rules = fs.readFileSync(path.join(__dirname, "../../firestore.rules"), "utf8");
  const patch = rules.slice(
    rules.indexOf("function isSafeUserProfilePatch()"),
    rules.indexOf("function messageReceiptMap")
  );
  assert.match(patch, /'activeDeviceId'/);
  assert.match(patch, /'fcmTokens'/);
  assert.match(patch, /'deviceTokens'/);
  assert.match(patch, /'messagingToken'/);
  assert.match(patch, /'pushToken'/);
  assert.match(patch, /'tokens'/);
  assert.match(rules, /match \/account_security\/active_device/);
});
