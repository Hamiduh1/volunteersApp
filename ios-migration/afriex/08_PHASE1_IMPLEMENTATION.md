# Phase 1 — Setup & Reference (Transaction-Only UG)

Status: implemented in Cloud Functions + iOS repository (2026-07-11)

> Historical note: this page records the initial Uganda phase. It does not limit
> the current supported corridors; use [01_ENVIRONMENT_AND_PREREQUISITES.md](./01_ENVIRONMENT_AND_PREREQUISITES.md)
> and [19_UAT_IMPLEMENTATION_AND_EVIDENCE_AUDIT.md](./19_UAT_IMPLEMENTATION_AND_EVIDENCE_AUDIT.md)
> for the current UAT scope and evidence requirements.

## Product decision (unchanged)

- **Mode:** `transaction_only`
- **Custody:** no end-customer wallet balance
- **Corridor:** Uganda (`UG`) mobile money (`MOBILE_MONEY` / `UGX`)
- Afriex **customers** are KYC/identity records for sends — not hosted wallets

## Callables added

| Callable | Auth | UAT | Purpose |
|----------|------|-----|---------|
| `ensureAfriexCustomer` | signed-in user | SET-01 | Create Afriex customer if missing; store `afriexCustomerId` in `user_private` |
| `getAfriexInstitutions` | signed-in user | SET-04/05 (UG) | List institutions; Firestore cache 24h under `system/afriex_institutions_{CHANNEL}_{CC}` |
| `resolveAfriexAccount` | signed-in user | SET-07 | Resolve recipient name before payout confirmation |
| `getAfriexRates` | signed-in user | SET-08 | `GET /api/v1/org/rates` (USD→UGX default) |
| `getAfriexBalance` | owner/admin | SET-09 | Business wallet balance (ops only) |

Phase 0 already covers SET-10 top-up + business wallet mirror.

## Correct Afriex paths (v1.0.8)

| Feature | Path |
|---------|------|
| Customer | `/api/v1/customer` |
| Institutions | `/api/v1/payment-method/institution` |
| Resolve | `/api/v1/payment-method/resolve` |
| Rates | `/api/v1/org/rates` |
| Balance | `/api/v1/org/balance` |
| Sandbox top-up | `/api/v1/org/balance/topup` |

## iOS client

`VolunteersAppiOS/Core/Repositories/AfriexLiveModeRepository.swift`

```swift
let repo = AfriexLiveModeRepository()
let customer = try await repo.ensureCustomer()
let institutions = try await repo.getInstitutions(countryCode: "UG")
let rates = try await repo.getRates(fromSymbols: "USD", toSymbols: "UGX")
let resolved = try await repo.resolveAccount(
  channel: "MOBILE_MONEY",
  countryCode: "UG",
  accountNumber: "+2567...",
  institutionCode: "MTN" // from institutions list
)
```

## Deploy

```bash
cd my-firebase-project
firebase deploy --only \
  functions:ensureAfriexCustomer,\
  functions:getAfriexInstitutions,\
  functions:resolveAfriexAccount,\
  functions:getAfriexRates,\
  functions:getAfriexBalance,\
  functions:syncAfriexBusinessWalletMirror,\
  functions:topupAfriexSandboxBusinessWallet
```

(Include Phase 0 sync/topup so `/org/balance` path fix is live.)

## Verify Phase 1

1. Sign in as a normal user with name, email, phone (E.164), country.
2. Call `ensureAfriexCustomer` → `customerId` returned; `user_private/{uid}.afriexCustomerId` set.
3. Call `getAfriexInstitutions` with `{ channel: "MOBILE_MONEY", countryCode: "UG" }` → MTN/Airtel codes.
4. Call `resolveAfriexAccount` with a sandbox UG phone + institution code → recipient name.
5. Call `getAfriexRates` with `{ fromSymbols: "USD", toSymbols: "UGX" }` → rate map.
6. As owner: `getAfriexBalance` / Refresh Afriex Mirror → balances (after `/org/balance` deploy).

## Next phase

Phase 2: webhooks (`WH-01`, `WH-02`, `WH-07`, `WH-08`) before UG payout transaction UI.
