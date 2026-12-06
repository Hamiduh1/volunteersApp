# Cloud Functions modules to copy into the iOS tree

**Source tip:** Android `otp-mobilemoney-clean` (includes `55237fb` and later).
**Shared project:** `volunteersapp-968b2` (production already runs these via Android deploys).

**Status (iOS tree @ post-`2ba2b04` sync):** the eight modules below (and
`afriexCustomerReuse.ts`) are copied into iOS `src/` / `test/` and wired into
`index.ts`. Keep this pack as the handoff reference for future re-syncs.

They are pure/server helpers Android imports from `index.ts`. They are **not**
required for the pending/outage recipient *client* loop; they exist so the iOS
functions tree can match Android source and redeploy safely.

## Copy into iOS

From this folder into the iOS repo:

| This pack | Destination in iOS repo |
| --- | --- |
| `src/*.ts` | `my-firebase-project/my-firebase-functions/src/` |
| `test/*.test.js` | `my-firebase-project/my-firebase-functions/test/` |

Do **not** rename the files. Imports use the `.js` suffix (TypeScript ESM emit):

```ts
import {transferQuoteRatesMatch} from "./transferQuoteSafety.js";
import {isStripeCardDestinationInScope} from "./stripeRemittanceScope.js";
import {hasActiveStripeTransferCapability} from "./stripeConnectReadiness.js";
import {formatAfriexMobileMoneyPhone} from "./afriexMobileMoneyPhone.js";
import {afriexRequestIdFromError} from "./afriexRequestId.js";
import {
  AFRIEX_BANK_QUOTE_FEE_SOURCE,
  buildAfriexBankQuoteParams,
  parseAfriexQuoteFeeUsd,
} from "./afriexBankQuoteFee.js";
import {
  AfriexCustomerIdentityMismatchError,
  createOrMatchAfriexUserCustomer,
  hasMatchingAfriexBvn,
} from "./afriexUserCustomer.js";
import {
  isDirectMobileMoneyTransferCollection,
  transferCollectionReceiptView,
  transferReceiptStatus,
} from "./transferReceiptSafety.js";
```

If iOS `index.ts` still has these helpers inlined, replace the inlined bodies
with the imports above (match Android `src/index.ts` at the same commit).
Prefer syncing the whole Android `src/index.ts` + `legacyDeployedFunctions/`
when bringing the iOS functions tree to full parity; this pack alone is the
missing module set called out by the iOS audit.

## Modules in this pack

| File | Role |
| --- | --- |
| `afriexBankQuoteFee.ts` | Live Afriex Quote-endpoint bank fee parse/params (`AFRIEX_QUOTE_INDICATIVE`). |
| `afriexUserCustomer.ts` | Create-or-match Afriex customer + BVN / identity mismatch. |
| `afriexMobileMoneyPhone.ts` | E.164 + Afriex account-number phone formatting. |
| `afriexRequestId.ts` | Safe opaque request ID from Afriex/axios errors (no body logging). |
| `transferQuoteSafety.ts` | Quoted vs live FX rate equality check before funding. |
| `transferReceiptSafety.ts` | Transfer collection receipt view + status helpers. |
| `stripeRemittanceScope.ts` | Card remittance destination country gate (MM list only). |
| `stripeConnectReadiness.ts` | Stripe Connect transfer / legacy_payments capability check. |

Matching `*.test.js` files are included. After copy, from
`my-firebase-project/my-firebase-functions`:

```bash
npm run build
node --test test/afriexBankQuoteFee.test.js test/afriexUserCustomer.test.js \
  test/afriexMobileMoneyPhone.test.js test/afriexRequestId.test.js \
  test/transferQuoteSafety.test.js test/transferReceiptSafety.test.js \
  test/stripeRemittanceScope.test.js test/stripeConnectReadiness.test.js
```

## Also missing on iOS (not in the original audit list)

Android also has `afriexCustomerReuse.ts` (`resolveAfriexPayoutCustomer`), which
was not in the "Android-only modules" list but is imported by Android
`index.ts` and is absent from the iOS `src/` listing. Copy it from Android
`my-firebase-project/my-firebase-functions/src/afriexCustomerReuse.ts` if iOS
`index.ts` imports it after a full sync.

## Deploy note

Production Cloud Functions are already deployed from the Android repo. Copying
these files into the iOS tree is for **source parity** and so iOS can build /
redeploy without missing modules. Prefer one team owning deploys to avoid
overwriting the other.
