"use strict";

// Run only against the isolated local emulator, never a production project.
const {test} = require("node:test");
const assert = require("node:assert/strict");
const host = process.env.FIRESTORE_EMULATOR_HOST;
const project = process.env.GCLOUD_PROJECT || "demo-live-rules";
if (!host || !/^(127\.0\.0\.1|localhost):\d+$/.test(host) || !project.startsWith("demo-")) {
  throw new Error("Set FIRESTORE_EMULATOR_HOST to localhost and use a demo- project.");
}
const root = `http://${host}/v1/projects/${project}/databases/(default)/documents`;
const enc = (v) => Buffer.from(JSON.stringify(v)).toString("base64url");
const token = (uid, claims = {}) => {
  const now = Math.floor(Date.now() / 1000);
  return `${enc({alg: "none", typ: "JWT"})}.${enc({
    iss: `https://securetoken.google.com/${project}`, aud: project,
    sub: uid, user_id: uid, iat: now, exp: now + 3600, auth_time: now,
    firebase: {sign_in_provider: "password"}, ...claims,
  })}.`;
};
const headers = (auth) => ({"Content-Type": "application/json", Authorization: `Bearer ${auth}`});
const fields = (values) => Object.fromEntries(Object.entries(values).map(([key, value]) => [
  key, typeof value === "boolean" ? {booleanValue: value} : {stringValue: value},
]));
const put = (path, values, auth = "owner") => fetch(`${root}/${path}`, {
  method: "PATCH", headers: headers(auth), body: JSON.stringify({fields: fields(values)}),
});
const create = (uid, sessionId, hostName, claims = {}, overrides = {}) => {
  const sharePath = `/live?sessionId=${sessionId}&hostId=${uid}`;
  const data = {
    hostId: uid, hostUid: uid, hostName, title: "Live Session", status: "LIVE",
    agoraChannelName: `live-${uid}-1798620000000`, channelName: `live-${uid}-1798620000000`,
    sourceType: "standalone", viewAccessMode: "public", stageAccessMode: "host_only",
    replayVisibility: "owner_only", chatEnabled: true, notifyFollowers: false,
    hostUsername: uid, sharePath, shareUrl: `https://softsolutionstech.com${sharePath}`,
    ...overrides,
  };
  return fetch(`${root}:commit`, {
    method: "POST", headers: headers(token(uid, claims)), body: JSON.stringify({
      writes: [{
        update: {name: `projects/${project}/databases/(default)/documents/live_sessions/${sessionId}`, fields: fields(data)},
        updateTransforms: ["createdAt", "startTime", "updatedAt"].map((fieldPath) => ({
          fieldPath, setToServerValue: "REQUEST_TIME",
        })),
      }],
    }),
  });
};

test("live creation handles optional identity fields without weakening access", async () => {
  for (const [uid, profile] of [
    ["alice", {role: "volunteer", name: "Alice"}],
    ["bob", {userRole: "organizer", email: "bob@example.com"}],
    ["carol", {userType: "employer", username: "carol"}],
    ["dana", {role: "volunteer", phoneVerified: true}],
    ["eve", {role: "volunteer", name: "Eve"}],
    ["agent-host", {role: "agent", userRole: "agent", userType: "agent", name: "Agent Host", phoneVerified: true}],
    ["agent-unverified", {role: "agent", name: "Unverified Agent"}],
    ["guest", {role: "guest", name: "Guest", phoneVerified: true}],
    ["legacy-profile", {profileType: "  Support-Associate  ", name: "Legacy Host", phoneVerified: true}],
    ["claim-host", {name: "Claim Host", phoneVerified: true}],
  ]) assert.equal((await put(`users/${uid}`, profile)).status, 200);
  assert.equal((await put("events/event-bob", {organizerId: "bob"})).status, 200);

  for (const [uid, name, claims] of [
    ["alice", "Alice", {email_verified: true}],
    ["bob", "bob@example.com", {email_verified: true}],
    ["carol", "carol", {email_verified: true}],
    ["dana", "Anonymous Host", {}],
    ["agent-host", "Agent Host", {}],
    ["legacy-profile", "Legacy Host", {}],
    ["claim-host", "Claim Host", {associate: true}],
  ]) {
    const response = await create(uid, `${uid}-live`, name, claims);
    assert.equal(response.status, 200, `${uid}: ${await response.text()}`);
  }
  const eventResponse = await create("bob", "bob-event", "bob@example.com", {email_verified: true}, {
    sourceType: "organizer_event", sourceId: "event-bob", viewAccessMode: "accepted_event_volunteers",
    stageAccessMode: "open_to_accepted_volunteers",
  });
  assert.equal(eventResponse.status, 200, `event host: ${await eventResponse.text()}`);
  assert.equal((await create("eve", "unverified-live", "Eve")).status, 403);
  assert.equal((await create("agent-unverified", "unverified-agent", "Unverified Agent")).status, 403);
  assert.equal((await create("guest", "guest-live", "Guest")).status, 403);
  assert.equal((await create("alice", "forged-name", "Someone Else", {email_verified: true})).status, 403);
  assert.equal((await create("alice", "forged-host", "Alice", {email_verified: true}, {hostId: "bob"})).status, 403);
  assert.equal((await create("alice", "forged-archive", "Alice", {email_verified: true}, {archivePlaybackUrl: "https://example.com"})).status, 403);
  assert.equal((await create("alice", "unowned-event", "Alice", {email_verified: true}, {
    sourceType: "organizer_event", sourceId: "missing-event", viewAccessMode: "accepted_event_volunteers",
  })).status, 403);
});

test("every supported role can host when verified", async () => {
  const roles = [
    "user", "volunteer", "organizer", "employer", "agent", "owner", "admin",
    "associate", "support", "support_associate", "support-associate", "supportassociate", "staff",
  ];
  for (const role of roles) {
    const uid = `role-${role}`;
    assert.equal((await put(`users/${uid}`, {role, name: "Role Host"})).status, 200);
    const response = await create(uid, `${uid}-live`, "Role Host", {email_verified: true});
    assert.equal(response.status, 200, `${role}: ${await response.text()}`);
  }
});
