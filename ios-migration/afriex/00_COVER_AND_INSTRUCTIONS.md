# Afriex Business API - Partner Integration UAT Template

User Acceptance Testing workbook for SoftSolutions' Afriex integration.

| Field | Value |
|-------|-------|
| Partner / business name | SoftSolutions |
| Integration owner | Complete before UAT sign-off |
| Technical contact | Complete before UAT sign-off |
| Afriex environment | Sandbox: `https://sandbox.api.afriex.com` |
| UAT start date | Record when the first in-scope test is executed |
| UAT target completion date | Set with Afriex before sign-off |
| API version | v1; optionally pinned with `AFRIEX_API_VERSION` only when Afriex supplies a value |
| Documentation reference | https://docs.afriex.com |

## How To Use This Workbook

1. Complete [01_ENVIRONMENT_AND_PREREQUISITES.md](./01_ENVIRONMENT_AND_PREREQUISITES.md) before creating a payout.
2. Execute the applicable rows in Setup & Reference, Payouts, and Webhooks. Record the actual provider result, date, tester, and any defect reference.
3. Mark only routes that SoftSolutions exposes as **Pass**, **Fail**, or **Blocked**. Mark excluded product rails **N/A** with the reason recorded in [19_UAT_IMPLEMENTATION_AND_EVIDENCE_AUDIT.md](./19_UAT_IMPLEMENTATION_AND_EVIDENCE_AUDIT.md).
4. In sandbox, Afriex transactions normally settle in about one to two minutes. For the documented failure test, use a unique `meta.reference` containing `fail`.
5. Virtual Account, Pool Account, and Crypto Wallet are production-only and are not part of this transaction-only product UAT.
6. Do not sign [05_SIGN_OFF.md](./05_SIGN_OFF.md) until every in-scope row has real sandbox evidence and Afriex confirms the webhook configuration.

## Status Legend

| Status | Meaning |
|--------|---------|
| Not Started | The UAT case has not been executed against Afriex. |
| Pass | Recorded provider response matches the expected result. |
| Fail | Recorded result does not match; add a defect reference. |
| Blocked | A fixture, entitlement, webhook configuration, or provider response prevents the test. |
| N/A | The rail is intentionally outside the current SoftSolutions product scope. |

## Important Distinction

**Implemented** means the repository contains the protected Function and client integration for the Test ID. **Pass** requires a real sandbox execution. Code inspection cannot replace Afriex UAT evidence or partner sign-off.
