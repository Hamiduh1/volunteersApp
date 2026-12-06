# iOS Send Money parity with Android (2026-12-06)

Source of truth: Android `otp-mobilemoney-clean` @ `2ba2b04` / tip,
`ios-migration/ANDROID_UPDATES_FOR_IOS_2026-12-02.md`,
`docs/ANDROID_SEND_MONEY_HANDOFF.md`,
`ios-migration/cloud-functions-parity/`.

## Cross-check result (same day)

### Closed loopholes

| Issue | Fix |
| --- | --- |
| Registration verify allowed outage customer confirmation → sendable without refresh | Removed; matches Android (outage confirm only on refresh / Payment Methods) |
| Registration outage fell through as “route validated” | Early return `PENDING_CATALOG_ROUTE_PROVIDER_RESOLVE_UNAVAILABLE` (Android) |
| `verifyBeneficiaryForServerSave` allowed outage confirm | Removed; pending until refresh |
| App User receive load used country name-enquiry gate | Gated on `phoneOwnershipVerified` (Android) |
| Client allowed Quote when `accountRouteVerified` missing | Require `accountRouteVerified == true` (Android + server `hasPendingMobileMoneyRoute`) |
| Payment Methods ignored pending resolve markers | Ready-to-fund/receive checks pending + `accountRouteVerified` |
| `applyApproved` forced `verificationStatus: "VERIFIED"` | Removed; trust server fields |
| Pending overwrite of existing recipients | Guard `providerRouteResolvePending && (exists \|\| samePhone)` |

### Call-site matrix (matches Android)

| Path | name-lookup confirm | outage confirm |
| --- | --- | --- |
| createBeneficiaryVerification / transfer re-resolve | yes | **no** |
| verifyBeneficiaryForServerSave | yes | **no** |
| refreshSavedBeneficiaryVerification | yes | **yes** |
| Payment Methods MM add | yes | **yes** |
| App User MM receive load | OTP ownership | OTP ownership |

### In sync

- `transferRecipientSafety.ts` + tests (byte-identical to Android @ `2ba2b04`)
- MM resolve fallback + pending registration return
- iOS Check again → `refreshSavedBeneficiaryVerification`
- Outage customer-confirmed UI copy
- Cloud Functions parity pack (`ios-migration/cloud-functions-parity/`) —
  all eight modules + tests byte-identical, wired in `index.ts`
- `afriexCustomerReuse.ts` synced to Android tip
- Poll receipts always use `buildOwnedTransferReceipt` (collection + linked
  delivery projection; never treat settled collection as delivered)
- Payment Methods fund/receive: `accountRouteVerified != true` blocks
  (nil/missing matches Android `!accountRouteVerified`)
- Bank/SWIFT Add Recipient readiness: `accountRouteVerified != true` required
- Recent activity: same `users/{uid}/transactions` + pending MM collections from
  `payout_requests` (Android `PendingTransferCollectionsListener`) + consolidate
  by payout/collection id so both platforms share one lifecycle row
- Active-transfer lock includes pending collection / reconciliation statuses
- Lane bucketing prefers delivery `source`/`destinationRoute` MOBILE_MONEY over
  funding titles like “Transfer (bank funding)” (Android title-first quirk)

Also still deploy-dependent: live Afriex API key/host and production rail flags
on the Android `.env` machine. Prefer one team owning Functions deploys.

## Afriex name enquiry (support 2026-12)

`GET /api/v1/payment-method/resolve` returns `recipientName`/`accountName`
**only for NG and GH**. Other MM corridors (including KE) validate
account/route only. No extra business-API permissions unlock names — it is
corridor capability. SoftSolutions must never treat a missing name outside
NG/GH as a failure, and must never claim provider name confirmation there.
See `ios-migration/afriex/23_MOBILE_MONEY_NAME_ENQUIRY_CAPABILITY.md`.

## Quick regression checks

- [ ] Non-NG/GH (e.g. KE) successful resolve without name → verified route
      (not pending); sender confirms name
- [ ] Non-NG/GH name-lookup unavailable (HTTP 400) → verified route (not pending)
- [ ] Add MM during resolve 500 → pending; Quote/Send blocked
- [ ] Check again / refresh during outage (non-NG/GH) →
      `AFRIEX_RESOLVE_UNAVAILABLE_CUSTOMER_CONFIRMED`, Quote/Send allowed
- [ ] NG/GH during outage → stays pending
- [ ] NG/GH name mismatch → blocked until corrected
- [ ] Pending MM payment method not in funding/receive pickers
- [ ] Re-verify does not wipe an already-saved verified recipient with pending
- [ ] `npm run build` + parity pack `node --test` suite pass in functions tree
