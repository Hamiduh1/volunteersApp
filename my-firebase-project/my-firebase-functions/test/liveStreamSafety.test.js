const fs = require("fs");
const path = require("path");
const test = require("node:test");
const assert = require("node:assert/strict");

const functionsSource = fs.readFileSync(
  path.join(__dirname, "../src/legacyDeployedFunctions/index.ts"),
  "utf8"
);
const indexSource = fs.readFileSync(path.join(__dirname, "../src/index.ts"), "utf8");
const rules = fs.readFileSync(path.join(__dirname, "../../firestore.rules"), "utf8");

test("shared-link replays need a current token and do not open through MindLoom alone", () => {
  assert.doesNotMatch(functionsSource, /hasActiveMindLoomReplayPost/);
  assert.match(functionsSource, /const claims = verifyLiveShareAccessToken\(shareAccessToken\);/);
  assert.match(functionsSource, /Expired links do not/);
  assert.match(functionsSource, /This replay link has expired/);
});

test("denied share links omit private stream title and host name", () => {
  assert.match(functionsSource, /Denied callers learn that access failed/);
  assert.match(functionsSource, /const denyShare = \(/);
  const denyBlock = functionsSource.slice(
    functionsSource.indexOf("const denyShare = ("),
    functionsSource.indexOf("A current host-signed link opens a replay")
  ).replace(/\/\/.*$/gm, "");
  assert.doesNotMatch(denyBlock, /\btitle\b/);
  assert.doesNotMatch(denyBlock, /\bhostName\b/);
  assert.doesNotMatch(denyBlock, /\.\.\.base/);
});

test("stage removal kicks publishing and live hosts must be verified", () => {
  assert.match(functionsSource, /export const onLiveStageGuestRemovedKickFromChannel/);
  assert.match(functionsSource, /publish_audio/);
  assert.match(functionsSource, /publish_video/);
  assert.match(indexSource, /onLiveStageGuestRemovedKickFromChannel/);
  assert.match(rules, /function canCreateLiveSessionHost\(\)/);
  assert.match(rules, /profile\.get\('phoneVerified', false\) == true/);
  assert.match(rules, /liveProfileHasHostRole\(profile\)/);
  assert.match(rules, /emailVerifiedAt/);
  assert.match(rules, /match \/\{path=\*\*\}\/blocked_users\/\{blockedUid\}/);
  assert.match(rules, /allow list: if isSignedIn\(\) && resource\.data\.userId == request\.auth\.uid;/);
  assert.match(functionsSource, /replayClaims\.purpose === "share"/);
});
