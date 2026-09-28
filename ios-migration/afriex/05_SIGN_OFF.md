# UAT Sign-Off

Complete this block when partner UAT against Afriex sandbox (and any agreed production-only validations) is finished.

---

## UAT outcome

| Field | Value |
|-------|-------|
| UAT outcome | Accepted / Rejected / Conditional |
| Open defects / conditions | |

---

## Partner sign-off

| Field | Value |
|-------|-------|
| Name | |
| Title | |
| Date | |

---

## Afriex sign-off

| Field | Value |
|-------|-------|
| Name | |
| Date | |

---

## Go-live

| Field | Value |
|-------|-------|
| Approved to go live (Y/N) | |

---

## Preconditions for “Accepted”

- All in-scope test IDs marked **Pass** or **N/A** (with justification).
- No open **High** severity defects without documented waiver.
- Webhook signature verification verified in staging.
- Production API keys and webhook URLs configured separately from sandbox.
- Runbook for support channel escalation (Test ID + payloads) documented.

## Current Sign-Off State

**Do not mark this UAT Accepted from code review alone.** The repository has the
required implementation for the current Mobile Money, Bank Account, SWIFT, and
webhook paths, but the matrix must contain actual sandbox evidence before this
block is completed. See [19_UAT_IMPLEMENTATION_AND_EVIDENCE_AUDIT.md](./19_UAT_IMPLEMENTATION_AND_EVIDENCE_AUDIT.md).
