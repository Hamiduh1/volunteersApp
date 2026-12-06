# Afriex Mobile Money Name Enquiry Capability

Source: Afriex Business API support responses received by SoftSolutions.

## Official support confirmation (2026-12)

Afriex support confirmed:

> Recipient name enquiry for `GET /api/v1/payment-method/resolve` is supported
> only for the Nigeria (`NG`) and Ghana (`GH`) corridors.
>
> For other mobile money corridors, including Kenya (`KE`), the endpoint
> performs account/route validation only and does not currently return the
> recipient's name (`recipientName` / `accountName`).
>
> There are no additional permissions or payload parameters required on the
> business API account to enable this behavior. Availability of recipient name
> enquiry depends on the capabilities supported by the underlying corridor.

## SoftSolutions behavior

| Corridor | Resolve result | App behavior |
| --- | --- | --- |
| `NG`, `GH` | Route + recipient name | Compare entered name to Afriex name; mismatch blocks save/send until corrected |
| All other live MM corridors (e.g. `KE`) | Route validation only; no name | Treat successful resolve as route-verified; require sender to confirm the name; never show the entered name as provider-confirmed |

Implementation anchors:

- Server: `afriexMobileMoneySupportsNameEnquiry` / `resolveAfriexMobileMoneyAccount`
  in `my-firebase-functions/src/index.ts`
- Fallbacks: `transferRecipientSafety.ts`
  (`isAfriexNameLookupUnavailable`, `mobileMoneyResolutionFallback`)
- iOS Add Recipient: route-verified UI asks the sender to confirm the name when
  Afriex does not return one

## Failure handling

- Failed route validation blocks activation and shows a provider-safe error.
- NG/GH name mismatch blocks save/send until the details match.
- Successful route validation without a returned name (expected outside NG/GH)
  is not an error; save may proceed after the sender confirms the name.
- Resolve outages (5xx / upstream unavailable): NG/GH stay pending; other
  corridors may accept sender confirmation on refresh / Payment Methods only.

## Production investigation: Uganda MTN, 26 November 2026

The live `createBeneficiaryVerification` request for a Uganda MTN recipient
received HTTP 500 / `INTERNAL_SERVER_ERROR` from Afriex's resolve endpoint.
Read-only checks of the same supplied destination with both E.164 and digits-only
phone formats also returned HTTP 500. Neither response validates the number or
network. A saved recipient in this state must remain pending, and retrying must
not create duplicate recipients or mark the route verified without a successful
provider check.

Ask Afriex support to investigate the live `MOBILE_MONEY` resolve request for
`UG` / `MTN` at approximately 15:36 UTC on 26 November 2026 when diagnosing
corridor outages. The public resolve documentation also describes HTTP 400 when
name lookup is unavailable; SoftSolutions maps that to route-validated /
customer-confirmed outside NG/GH, and never treats a 500 as name-enquiry success.
