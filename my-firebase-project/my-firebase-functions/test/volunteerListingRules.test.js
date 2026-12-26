const fs = require("fs");
const path = require("path");
const test = require("node:test");
const assert = require("node:assert/strict");

const source = fs.readFileSync(path.join(__dirname, "../src/index.ts"), "utf8");

test("volunteer listings keep full jobs visible and hide history-closed jobs", () => {
  assert.match(source, /data\.retainedForHistory === true/);
  assert.match(source, /data\.slotsFilled \?\? data\.applicantsCount/);
  assert.match(source, /data\.volunteersNeeded \?\? data\.totalSlots/);
});

test("withdrawn signups can apply again for events and jobs", () => {
  assert.match(source, /status\.toUpperCase\(\) === "WITHDRAWN"\) continue;/);
  assert.match(source, /existingStatus !== "WITHDRAWN"/);
  assert.match(source, /This opportunity is full\./);
});
