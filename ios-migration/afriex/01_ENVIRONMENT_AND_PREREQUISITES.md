# Test Environment & Prerequisites

Complete every row before UAT execution. Mark **Owner Confirmed (Y/N)** as you verify each item.

| Item | Detail / Value | Owner | Confirmed (Y/N) |
|------|----------------|-------|-----------------|
| Sandbox base URL | `https://sandbox.api.afriex.com` | Afriex | Source confirmed |
| Production base URL | `https://api.afriex.com` | Afriex | Source confirmed; do not switch until sign-off |
| Sandbox API key issued | Sent in `x-api-key` header on every request | Afriex | Configure and test in deployed Functions |
| Production API key issued (for prod-only channels) | Required only when an approved production-only rail enters scope | Afriex | N/A for current UAT |
| Authentication verified | `GET /api/v1/customer` returns 200 with valid key, 401 without | Partner | Record UAT evidence |
| Sandbox balance topped up | `POST /api/v1/org/balance/topup` to fund test wallet (sandbox only) | Partner | Record UAT evidence |
| Webhook URL configured | Set in Dashboard → Developers → Webhooks | Partner | Record dashboard confirmation |
| Webhook public key retrieved | Dashboard → Developers → Webhooks (staging & prod keys differ) | Partner | Record deployed secret configuration |
| Webhook signature verification implemented | RSA-SHA256, base64, over the **raw** request body (`x-webhook-signature`) | Partner | Code complete; record a signed delivery |
| Idempotency strategy in place | Fresh UUID v4 per transaction attempt | Partner | Code complete |
| Institution codes cached | `GET /api/v1/payment-method/institution` per channel + country | Partner | Code complete; record per-corridor evidence |
| In-scope channels confirmed | List the channels this integration will use | Partner | See current scope below |
| In-scope countries/currencies confirmed | List target corridors | Partner | See current scope below |

---

## Partner checklist (implementation)

### API access

- Store sandbox `x-api-key` in Firebase Functions secrets / env (never in client apps).
- All Afriex calls go through Cloud Functions — clients never hold the API key.
- Base URL selection: sandbox for UAT; production only after sign-off.

### Webhooks

- Expose HTTPS endpoint (e.g. Firebase Function) for Afriex callbacks.
- Verify `x-webhook-signature` against raw body using Afriex public key from dashboard.
- Reject unsigned or invalid signatures before parsing JSON.
- Respond quickly (200) after enqueueing work; process async if needed.

### Idempotency

- Generate new UUID v4 for each **new** transaction attempt.
- Persist `meta.idempotencyKey` (or equivalent) on server-side transaction records.
- Retries must reuse the same idempotency key for the same logical attempt.

### Sandbox settlement behavior

- Transactions settle in ~1–2 minutes in sandbox.
- `meta.reference` containing `fail` → terminal **FAILED**.
- Any other reference → **SUCCESS** after settlement window.

### Production-only (not in sandbox UAT)

- Virtual Account
- Pool Account
- Crypto Wallet

Coordinate controlled production validation with Afriex when those rails are in scope.

---

## SoftSolutions - Current Product Scope (2026-07-27)

```text
Product mode: transaction_only (no end-customer custody)
UAT environment: sandbox first

In-scope channels:
  - MOBILE_MONEY: only the 19 commercial/network-confirmed payout corridors
  - BANK_ACCOUNT: configured bank payout destinations; local-institution sandbox
    creation is currently verified separately from wider SWIFT-style routes
  - SWIFT: USD SWIFT coverage only after the required recipient and invoice fields
    are present and Afriex provides a usable sandbox beneficiary fixture

In-scope countries/currencies:
  - Mobile Money: BJ, BW, CG, CI, CM, ET, GH, GM, GN, KE, MG, MW, MZ, RW, SL,
    SN, TZ, UG, ZM (see 17_CONFIRMED_PAYOUT_COMMERCIALS_AND_NETWORKS.md)
  - Bank Account and SWIFT: only destinations returned by the configured
    allowlists and current provider institution/recipient validation

Out of scope (mark UAT rows N/A until product expands):
  - UPI, Interac, WeChat Pay, Alipay, Paybill / Till, Crypto
  - Virtual Account, Pool Account, Crypto Wallet (production-only per workbook)
  - End-customer wallet balance, top-up, withdraw UI
  - Afriex Checkout Session and mobile-money deposit collection; Stripe remains
    the card/bank collection path
  - Automated customer KYC update, customer deletion, and customer-list UI
    (these require a separate compliance-approved design)
```

### Phase 0 server callables (owner-only)

| Callable | Purpose |
|----------|---------|
| `getAfriexLiveModeDiagnostics` | Auth probe, business balance, UG institution list, Phase 0 readiness |
| `topupAfriexSandboxBusinessWallet` | SET-10 sandbox business wallet top-up (`amount`, `currency`) |

Deploy:

```bash
firebase deploy --only functions:getAfriexLiveModeDiagnostics,functions:topupAfriexSandboxBusinessWallet
```
