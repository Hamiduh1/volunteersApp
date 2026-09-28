# Phase 0 — Transaction-Only Sandbox (UG)

Status: implemented in Cloud Functions (2026-07-11)

## Product decision

- **Mode:** `transaction_only`
- **Custody:** no end-customer wallet balance
- **First corridor:** Uganda (`UG`) mobile money (`MOBILE_MONEY` / `UGX`)
- **Funding:** Afriex **business** wallet (sandbox top-up via SET-10)

## Code added

| Path | Role |
|------|------|
| `my-firebase-project/my-firebase-functions/src/afriex/afriexClient.ts` | Config resolution, auth/balance/institution probes, sandbox top-up |
| `getAfriexLiveModeDiagnostics` | Owner-only callable — Phase 0 readiness check |
| `topupAfriexSandboxBusinessWallet` | Owner-only callable — SET-10 sandbox top-up |

## Environment variables

Set in `my-firebase-project/my-firebase-functions/.env` (see `.env.example`):

```text
AFRIEX_LIVE_MODE=transaction_only
AFRIEX_IN_SCOPE_COUNTRY=UG
AFRIEX_IN_SCOPE_CHANNEL=MOBILE_MONEY
AFRIEX_IN_SCOPE_CURRENCY=UGX
AFRIEX_SUPPORTED_COUNTRIES=UG
AFRIEX_API_BASE_URL=https://sandbox.api.afriex.com
AFRIEX_API_KEY=<sandbox x-api-key>
AFRIEX_WEBHOOK_PUBLIC_KEY=<from Afriex dashboard — Phase 2>
```

Aliases `MOBILE_MONEY_PROVIDER_*` remain supported for existing send-money paths.
Use `AFRIEX_SUPPORTED_COUNTRIES` to expand validated live corridors without changing code.

## Deploy

```bash
cd my-firebase-project
firebase deploy --only functions:getAfriexLiveModeDiagnostics,functions:topupAfriexSandboxBusinessWallet
```

## Verify Phase 0 (owner account)

1. Call `getAfriexLiveModeDiagnostics` with optional `{ countryCode: "UG", channel: "MOBILE_MONEY" }`.
2. Expect `phase0.ready: true` when:
   - API key authenticates (`GET /customer` → 200)
   - UG mobile-money institutions return at least one provider
3. If business wallet balance is low, call `topupAfriexSandboxBusinessWallet` with e.g. `{ amount: 500, currency: "USD" }`.
4. Re-run diagnostics and confirm `businessBalance` probe succeeds.

## UAT mapping

| Workbook | Phase 0 coverage |
|----------|------------------|
| Prerequisites — auth verified | `probes.authentication` |
| Prerequisites — sandbox balance topped up | `topupAfriexSandboxBusinessWallet` |
| SET-09 business balance | `probes.businessBalance` |
| SET-04/05 institutions (UG analog) | `probes.ugMobileMoneyInstitutions` |
| SET-10 top-up | `topupAfriexSandboxBusinessWallet` |

## Next phase

Phase 1: customer ensure (`SET-01`), institution cache, account resolve (`SET-07`), rates (`SET-08`).

Phase 2: webhooks (`WH-01`, `WH-02`, `WH-07`, `WH-08`).

Phase 3: UG direct send payout (`POST /payment-method` + `POST /transaction` WITHDRAW).
