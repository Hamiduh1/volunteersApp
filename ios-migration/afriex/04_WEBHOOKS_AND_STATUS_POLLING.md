# Webhooks & Status Polling

Tab: **Webhooks** (+ notification / retry behavior)  
Flow: Inbound events from Afriex + fallback polling when webhooks are delayed or missed.

| Test ID | Channel / Rail | Service | Test Scenario | Preconditions | Steps / API Call | Expected Result | Actual Result | Status | Date Tested | Notes |
|---------|----------------|---------|---------------|---------------|------------------|-----------------|---------------|--------|-------------|-------|
| WH-01 | Webhooks | Notification | Receive `TRANSACTION.CREATED` event | Webhook URL configured | Create any transaction; observe inbound POST to webhook URL | `TRANSACTION.CREATED` received with full payload incl. `transactionId`, status `PENDING` | | Not Started | | |
| WH-02 | Webhooks | Notification | Receive `TRANSACTION.UPDATED` on settlement | Transaction created | Await settlement (sandbox ~1–2 min) | `TRANSACTION.UPDATED` received with terminal status (`SUCCESS` / `FAILED`) | | Not Started | | |
| WH-07 | Webhooks | Notification | Customer & payment-method events received | Webhook URL configured | Create/update a customer and a payment method | Corresponding customer and payment-method webhook events received | | Not Started | | |
| WH-08 | Status Polling | Notification | Poll transaction status as fallback | Transaction exists | `GET /api/v1/transaction/{transactionId}` | 200 with current status; matches webhook outcome | | Not Started | | |

---

## Webhook verification (required)

| Requirement | Detail |
|-------------|--------|
| Header | `x-webhook-signature` |
| Algorithm | RSA-SHA256 |
| Encoding | Base64 |
| Payload | **Raw request body** (do not re-serialize JSON before verify) |
| Public key | From Afriex Dashboard → Developers → Webhooks (staging ≠ production) |

---

## Suggested server event handling

| Event | Server action |
|-------|----------------|
| `TRANSACTION.CREATED` | Upsert local transaction mirror; status `PENDING`; notify client if needed |
| `TRANSACTION.UPDATED` | Update terminal/processing status; update wallet mirror if applicable; push/in-app notification |
| Customer events | Sync `customerId` / KYC state on user private profile |
| Payment-method events | Sync saved payout route metadata |

---

## Polling fallback (WH-08)

Use when:

- Webhook delivery delayed
- User opens transaction detail while still `PENDING`
- Reconciliation job runs on stale `PENDING` rows (e.g. every 5–15 min, sandbox-friendly)

Polling result must converge with webhook terminal state.

---

## Retries & idempotency

- Webhook handler must be **idempotent** (same `transactionId` + status may be delivered more than once).
- Log Test ID, raw payload (redacted), and signature verification result for support channel escalations.

## Current Implementation Coverage

| Test ID | Repository coverage | UAT evidence still needed |
|---------|---------------------|---------------------------|
| WH-01 | `afriexWalletWebhook` verifies the raw request body, idempotently mirrors `TRANSACTION.CREATED`, and bridges the local payout reference. | A real signed sandbox delivery recorded as accepted. |
| WH-02 | The same webhook maps terminal provider state to `payout_requests`, refreshes the business mirror, and sends one terminal notification. | One SUCCESS and one documented `fail`/FAILED delivery. |
| WH-07 | Customer and payment-method events are acknowledged and the known customer id/event timestamp are mirrored privately. | Afriex must send one event of each type to the configured URL. |
| WH-08 | `pollAfriexTransactionStatus` enforces ownership and only polls the payout's stored provider id. `reconcilePendingAfriexPayouts` runs every 10 minutes. | Demonstrate a pending payout converging through polling when the webhook is delayed. |

`AFRIEX_WEBHOOK_SOFT_VERIFY` may be used only in sandbox troubleshooting. It is ignored
outside sandbox; live sign-off requires a valid Afriex signature or the separately
configured shared-secret fallback.
