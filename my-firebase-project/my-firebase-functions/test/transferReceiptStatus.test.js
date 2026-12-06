"use strict";
const {test} = require("node:test");
const assert = require("node:assert/strict");
const {transferReceiptStatusLabel} = require("../lib/transferReceiptStatus.js");
test("a completed collection is not a completed delivery", () => {
  assert.equal(transferReceiptStatusLabel("FUNDING_COMPLETED_TRANSFER_QUEUE_FAILED"), "Failed");
  assert.equal(transferReceiptStatusLabel("FUNDING_COMPLETED_TRANSFER_PENDING"), "In progress");
  assert.equal(transferReceiptStatusLabel("PROCESSING_PROVIDER"), "In progress");
  assert.equal(transferReceiptStatusLabel("COMPLETED"), "Delivered");
});
