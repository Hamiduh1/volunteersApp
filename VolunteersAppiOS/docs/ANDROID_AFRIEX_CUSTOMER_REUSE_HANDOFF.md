# Afriex duplicate-phone customer reuse

## Mobile-money account-number format

**Deployment check, November 26:** the iOS app uses Firebase project `volunteersapp-968b2`, region `us-central1`. The live `initiateTransfer` function was still version 466, last updated November 25 at 16:58 UTC, when the 14:23 UTC November 26 transfer failed. Deployment audit entries on November 26 showed updates to live-broadcast functions, not `initiateTransfer`. Verify the active project, build output and deployment targets on the Android machine; compiling a fix or deploying unrelated functions will not update this transfer handler.

On November 26 the deployed function received `INVALID_BUSINESS_PAYMENT_METHOD_REQUEST`; Afriex's response said the mobile-money `accountNumber` must be country code plus national number as digits only, without `+`. A digits-only normalization is already present in this iOS workspace's `submitAfriexTransaction`, but the deployed Android Functions request still produced this error. Inspect and test the active Android source and deployment revision.

In the `POST /payment-method` payload for `channel: MOBILE_MONEY`, normalize the existing, validated recipient phone to digits only for `accountNumber` (for example, `+256 700 123456` becomes `256700123456`). Keep the customer `phone` and `recipient.recipientPhone` in their required E.164 format. Do not apply this normalization to bank account numbers. Fail before submission if the resulting number is empty or does not contain the intended international country code; do not guess one. Test Uganda and Kenya, mobile-money deposit and withdrawal payloads, and formatting with spaces or punctuation. Confirm the actual deployed source and provider request, not just the local build.

The latest failed card-funded transfer was refunded; do not resubmit it. Changes to shared payout logic remain subject to the agreed FX and payout constraints.

The customer-reuse change is local to this workspace. Copy `src/afriexCustomerReuse.ts`, its import and the `resolveAfriexPayoutCustomer` call in `submitAfriexTransaction` from `src/index.ts`, and `test/afriexCustomerReuse.test.js` into the active Android Functions workspace before deploying.

When Afriex's customer-create endpoint returns HTTP 400 or 409 with code `PHONE_NUMBER_ALREADY_EXISTS` and an existing customer ID, the payout flow now fetches that customer. It reuses the ID only if the returned ID, phone, country and normalized name match the intended recipient. Email conflicts, missing or unsafe IDs, lookup failures and identity mismatches do not proceed.

Test a new customer, the recorded duplicate-phone response, mismatched identity, provider failure, and the payment-method creation following successful reuse. These unit tests do not establish that Afriex will accept the subsequent payment method or complete a live payout. No FX rate-change, payout, or refund policy was changed by this fix. Do not re-submit the already refunded transfer.
