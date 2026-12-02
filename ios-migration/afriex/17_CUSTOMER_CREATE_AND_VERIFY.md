# Afriex Customer Creation And Verification

Reviewed against the Afriex Business API customer and exchange-rate documents.
This is separate from recipient mobile-money route verification.

## Create / reuse rules (Nov 2026)

- Customer create: server sends `fullName`, `email`, E.164 `phone`, and ISO
  `countryCode` to `POST /api/v1/customer`; provider returns `name` and
  `customerId`. The returned country is important because a 201 can reactivate
  a previously deleted customer without changing its stored country.
  Global country names use the existing country-code mapping; Afriex remains
  responsible for rejecting customer countries it does not support.
- A documented 409 (or 400 with the same codes) duplicate email or phone can
  include a customer ID. The server fetches that record and links it when the
  **conflicting field** matches Profile:
  - `EMAIL_ALREADY_EXISTS` → email must match (phone/name/country may differ)
  - `PHONE_NUMBER_ALREADY_EXISTS` → phone digits must match, including
    national vs E.164 suffix forms (name/email/country may differ)
- Successful create still requires email + phone match (phone allows national
  vs E.164 digit suffix). Country/name drift is allowed because Afriex keeps
  `countryCode` when reactivating a deleted customer by email.
- Hard fail (callable `FAILED_PRECONDITION`) only when the conflict key does
  not match Profile, the conflict ID is missing/malformed, or lookup fails.
  **Do not delete the app account.** Update Profile phone/username under
  Account Settings if needed, then retry add-recipient.
- When a private `afriexCustomer` link already exists for the user, the server
  reuses that `customerId` even if Profile country later changed. Do not block
  add-recipient / Send Money on Profile country drift after the first link.
- On first link, the private doc stores the **provider** `countryCode` when
  Afriex returns one (reactivation-safe); otherwise the Profile country.

## Recipient resolve and name enquiry

- Afriex name enquiry on `GET /payment-method/resolve` is **only** for NG and
  GH. Other mobile-money corridors (including KE) return HTTP **400** with
  wording like "Account name lookup is not available for mobile money in this
  country". That is expected: collect the recipient name from the sender, mark
  `VERIFIED_AFRIEX_ROUTE_CUSTOMER_CONFIRMED`, and do **not** keep the recipient
  in "Needs verification" / pending solely because no `recipientName` was
  returned.
- True resolve outages (5xx / temporary unavailability) during registration may
  still save `accountRouteVerified=false` (pending). Quote/send stay blocked
  until Confirm & verify succeeds. Auth/permission denials on resolve can also
  pending-save during registration; invalid destination 4xx still rejects.
- Confirm & verify (`refreshSavedBeneficiaryVerification`) must treat the
  documented no-name-enquiry 400 as customer-confirmed route verification for
  non-NG/GH corridors.

## App flow

- Add recipient (MM / bank / SWIFT) calls `ensureAfriexCustomer` first so the
  sender Customer exists before resolve/save, matching Afriex remittance:
  Customer = sender, Payment Method = recipient account linked to that
  `customerId` (see Connecting the Pieces). Saved beneficiaries store
  `afriexCustomerId` from the sender profile.
- Send Money WITHDRAW payouts use the sender Customer from
  `ensureAfriexCustomerForUser`. Mobile-money CASH_IN collections may still
  create a phone-scoped customer for the deposit source; do not change refund
  behavior without dedicated tests.
- BVN verification is optional and currently applies only to Nigerian customer
  profiles. The authenticated callable checks the documented BVN response
  evidence before marking verification successful. The BVN and returned KYC
  data are not returned to the app or intentionally persisted by this flow.
  Afriex also imposes a business-wide verification limit of 100 per 24 hours.
- `GET /api/v1/org/rates` supports source and destination currency filters and
  an optional payment `channel`. Existing quotes use live filtered rates without
  a channel; a channel-specific change must update both quote and pre-send
  recheck together, and be tested against production entitlements and fees.
  This customer-creation update does not change FX or transfer settlement.

## Card funding off-session consent (Android + iOS)

Saved-card SetupIntent creation requires explicit off-session consent:

- Callables: `createCardFundingSetupIntent`, `saveCardFundingMethod`
- Required payload: `offSessionConsentAccepted: true` and
  `offSessionConsentVersion: "2026-11-17.v1"` (bump when copy changes)
- Android Add Card / Transact add-card UI must show a consent toggle before
  Save; both callables receive the same fields. Server rejects with
  `FAILED_PRECONDITION` ("Confirm that this card may be saved…") if omitted.

The create and verification callables require Firebase Authentication,
account verification, and App Check. No Afriex API key belongs in Android or
iOS. Never log identity documents, phone numbers, or provider responses that
may contain KYC information.

References:

- https://docs.afriex.com/api-reference/endpoint/customers/create
- https://docs.afriex.com/api-reference/endpoint/customers/update
- https://docs.afriex.com/api-reference/endpoint/customers/verify
- https://docs.afriex.com/api-reference/endpoint/rates/get
