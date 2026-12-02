"use strict";

// Run only against the isolated local emulator, never a production project.
const {test} = require("node:test");
const assert = require("node:assert/strict");
const host = process.env.FIRESTORE_EMULATOR_HOST;
const project = process.env.GCLOUD_PROJECT || "demo-activity-rules";
if (!host || !/^(127\.0\.0\.1|localhost):\d+$/.test(host) || !project.startsWith("demo-")) {
  throw new Error("Set FIRESTORE_EMULATOR_HOST to localhost and use a demo- project.");
}
const base = `http://${host}/v1/projects/${project}/databases/(default)/documents`;
const enc = (v) => Buffer.from(JSON.stringify(v)).toString("base64url");
const token = (uid) => {
  const now = Math.floor(Date.now() / 1000);
  return `${enc({alg: "none", typ: "JWT"})}.${enc({
    iss: `https://securetoken.google.com/${project}`, aud: project,
    sub: uid, user_id: uid, iat: now, exp: now + 3600, auth_time: now,
    firebase: {sign_in_provider: "password"},
  })}.`;
};
const headers = (auth) => ({"Content-Type": "application/json", Authorization: `Bearer ${auth}`});
const fields = (values) => Object.fromEntries(Object.entries(values).map(([k, v]) => [k, {stringValue: v}]));
const put = async (path, values, auth = "owner") => fetch(`${base}/${path}`, {
  method: "PATCH", headers: headers(auth), body: JSON.stringify({fields: fields(values)}),
});
const query = async (uid, field, value) => fetch(`${base}:runQuery`, {
  method: "POST", headers: headers(token(uid)), body: JSON.stringify({
    structuredQuery: {
      from: [{collectionId: "applications", allDescendants: true}],
      ...(field ? {where: {fieldFilter: {
        field: {fieldPath: field}, op: "EQUAL", value: {stringValue: value},
      }}} : {}),
    },
  }),
});

test("My Activity collection-group queries are applicant-only", async () => {
  for (const [path, data] of [
    ["events/event-a/applications/alice", {volunteerUid: "alice", eventId: "event-a"}],
    ["jobs/job-a/applications/alice", {userId: "alice", jobId: "job-a"}],
    ["applications/legacy-alice", {volunteerId: "alice", jobId: "job-a"}],
    ["events/event-b/applications/bob", {volunteerUid: "bob", eventId: "event-b"}],
  ]) assert.equal((await put(path, data)).status, 200);

  for (const field of ["userId", "volunteerUid", "volunteerId"]) {
    const response = await query("alice", field, "alice");
    const body = await response.json();
    assert.equal(response.status, 200, `${field}: ${JSON.stringify(body)}`);
    const names = body.map((row) => row.document?.name).filter(Boolean);
    assert.ok(names.length > 0, `${field} should return Alice's matching document`);
    assert.ok(names.every((name) => !name.includes("event-b")), `${field} leaked another applicant's record`);
  }
  assert.equal((await query("alice", "volunteerUid", "bob")).status, 403);
  assert.equal((await query("alice", null, null)).status, 403);
  assert.equal((await put("events/event-a/applications/forged", {volunteerUid: "alice"}, token("alice"))).status, 403);
});
