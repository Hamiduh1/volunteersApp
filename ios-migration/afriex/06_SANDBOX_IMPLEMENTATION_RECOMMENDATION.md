# Sandbox Implementation Recommendation — Afriex Live Mode

This is the suggested build order for VolunteersApp **while still in Afriex sandbox**. It aligns the UAT workbook with existing repo docs and backend patterns.

**Do not implement in the mobile client:** API keys, webhook verification, or direct Afriex HTTP calls. All of that belongs in Cloud Functions.

> Historical note: this staged plan began with the Uganda mobile-money pilot. The
> current product scope and the authoritative implementation/evidence mapping are
> in [01_ENVIRONMENT_AND_PREREQUISITES.md](./01_ENVIRONMENT_AND_PREREQUISITES.md)
> and [19_UAT_IMPLEMENTATION_AND_EVIDENCE_AUDIT.md](./19_UAT_IMPLEMENTATION_AND_EVIDENCE_AUDIT.md).

---

## Recommended architecture

```text
iOS / Android UI
    ↓ callable (App Check)
Firebase Cloud Functions  ← Afriex API (x-api-key)
    ↓                           ↑
Firestore mirrors      Afriex Webhooks (HTTPS function)
    ↓
FCM / in-app notifications
```

Mirror fields only — SoftSolutions does not hold customer wallet custody unless product explicitly enables Lane A in [WALLET_PROVIDER_MATRIX_AFRIEX_FIRST.md](../../docs/WALLET_PROVIDER_MATRIX_AFRIEX_FIRST.md).

---

## Phase 0 — Secrets & config (before SET-01)

1. Add sandbox env to Functions:
   - `AFRIEX_API_BASE_URL=https://sandbox.api.afriex.com`
   - `AFRIEX_API_KEY` (secret)
   - `AFRIEX_WEBHOOK_PUBLIC_KEY` (secret, sandbox)
2. Confirm authentication: `GET /api/v1/customer` → 200 / 401 (prerequisite row).
3. Document in-scope corridors in [01_ENVIRONMENT_AND_PREREQUISITES.md](./01_ENVIRONMENT_AND_PREREQUISITES.md).

**Deliverable:** `AfriexClient` module in `index.ts` (or `afriex/` subfolder) with typed requests, logging, and error mapping.

---

## Phase 1 — Setup & reference (SET-01 … SET-10)

Status: **done** — see [08_PHASE1_IMPLEMENTATION.md](./08_PHASE1_IMPLEMENTATION.md).

| Order | UAT IDs | Build |
|-------|---------|-------|
| 1 | SET-10, SET-09 | Sandbox top-up + balance read (admin/UAT only) |
| 2 | SET-01, SET-02 | Customer provisioning and provider validation errors + Firestore `afriexCustomerId` |
| 3 | SET-04, SET-05, SET-06 | Institution list + code resolve (cached) |
| 4 | SET-07 | Resolve account holder name (pre-payout confirmation) |
| 5 | SET-08 | Rates endpoint + quote TTL for UI |

**Deliverables:**

- Callable: `ensureAfriexCustomer`, `getAfriexInstitutions`, `resolveAfriexInstitutionCode`, `resolveAfriexAccount`, `getAfriexRates`, `getAfriexBalance` (read-only for app).
- UAT script or Postman collection matching SET-* steps.

Customer get/list/KYC-update/delete operations are intentionally not enabled in the
current client product. Mark that part of SET-03 N/A unless a separate
compliance-approved customer-data workflow is introduced.

---

## Phase 2 — Webhooks first (WH-01, WH-02, WH-07, WH-08)

Status: **done** — see [09_PHASE2_IMPLEMENTATION.md](./09_PHASE2_IMPLEMENTATION.md).

Build webhooks **before** heavy payout UI so sandbox settlements (~1–2 min) update state automatically.

1. HTTPS function: `afriexWalletWebhook` with raw-body signature verify.
2. Idempotent handlers for `TRANSACTION.CREATED` / `TRANSACTION.UPDATED`.
3. Customer + payment-method event handlers (WH-07).
4. Reconciliation job: poll `GET /transaction/{id}` for stale `PENDING` (WH-08).

**Deliverable:** Firestore `provider_transactions` / `payout_requests` bridge (not a separate `afriex_transactions` collection).

---

## Phase 3 — Payouts / withdraw (PAY-*)

Status: **done** (UG corridor) — see [10_PHASE3_IMPLEMENTATION.md](./10_PHASE3_IMPLEMENTATION.md).

Start with **one corridor** in sandbox (**PAY-MM-01 + PAY-MM-02** Uganda).

1. Callable: create WITHDRAW payment method.
2. Callable: create WITHDRAW transaction with `meta.idempotencyKey` + `meta.reference`.
3. iOS: payout confirmation UI with resolved name + rate quote (existing send flow).
4. Run sandbox failure test: reference contains `fail`.

**Product fork:**

- **Transaction-only mode** ([AFRIEX_TEMPORARY_TRANSACTION_ONLY_ROLLOUT.md](../../docs/AFRIEX_TEMPORARY_TRANSACTION_ONLY_ROLLOUT.md)): direct send, no wallet balance UI.
- **Hosted wallet mode** (matrix Lane A): show balance from SET-09 + webhooks, then withdraw.

---

## Phase 4 — Notifications

Status: **done** — see [11_PHASE4_IMPLEMENTATION.md](./11_PHASE4_IMPLEMENTATION.md).

- Push on `TRANSACTION.UPDATED` terminal state (success/fail).
- In-app transaction history reads Firestore mirror (not live Afriex poll on every screen open).

Reuse patterns from Social Inbox push setup; separate notification category `afriex_transaction` or wallet channel.

---

## Phase 5 — iOS then Android parity

Status: **done** — see [12_PHASE5_IMPLEMENTATION.md](./12_PHASE5_IMPLEMENTATION.md) and [../ANDROID_AFRIEX_LIVE_MODE_PARITY.md](../ANDROID_AFRIEX_LIVE_MODE_PARITY.md).

| Layer | iOS first | Android parity doc |
|-------|-----------|-------------------|
| Server | All Phases 0–4 | Same Cloud Functions |
| iOS | Wallet/send UI + status | N/A |
| Android | — | Summarize from this folder + callable contracts |

---

## What to defer until Collections tab is provided

- Deposit / collection flows (workbook tab not yet dropped)
- SWAP/FX-specific tests beyond SET-08 rates
- Dedicated error-handling matrix (implement generic Afriex error mapper now; expand when matrix arrives)

---

## Suggested first sandbox milestone (2-week slice)

1. ✅ Prerequisites doc filled + secrets deployed  
2. ✅ SET-01, SET-10, SET-09 passing  
3. ✅ Webhook receiving TRANSACTION.* in staging  
4. ✅ One payout corridor end-to-end (PAY-MM-02 or PAY-BK-02) with success + `fail` reference  
5. ✅ iOS shows transaction status from mirror + one push on completion  

That milestone satisfies the core of “live mode in sandbox” without waiting for every rail (SWIFT, UPI, etc.).

---

## Existing code to extend (do not rewrite)

Grep and extend existing Afriex commerce paths in:

- `my-firebase-project/my-firebase-functions/src/index.ts` — `resolveAfriexCommerceRuntime`, `AFRIEX_HOSTED_*` sources, marketplace collection

New **wallet/remittance live mode** should be a **separate module** from marketplace Stripe/Afriex commerce unless product explicitly unifies them.
