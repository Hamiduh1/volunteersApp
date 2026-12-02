# Android handoff — Send Money pending mobile money (P0)

Companion: `docs/ANDROID_PAYMENT_LOOP_HANDOFF.md`, `docs/MOBILE_MONEY_RESOLVE_500.md`.

## Pending MM = not ready

A mobile-money beneficiary / payment method is **not** ready when any of:

- `isVerified != true`
- `accountRouteVerified != true`
- `providerRouteValidation == PENDING_AFRIEX_PAYOUT_VALIDATION`
- `verificationStatus` in `PENDING_AFRIEX_ROUTE_RESOLUTION`, `PENDING_PROVIDER_VERIFICATION`

Never unlock Quote / Send / receive from soft “catalog confirmed” while `accountRouteVerified` is false. Customer-facing copy uses **provider** wording (not the partner brand name).

## Transact / Send Money (P0)

1. Central helpers in `MobileMoneyRouteReadiness.kt`:
   - `hasPendingMobileMoneyRoute(...)`
   - `isMobileMoneyRecipientReadyToSend(...)`
   - `isMobileMoneyMethodReadyToReceive(...)`
   - `isMobileMoneyMethodReadyToFund(...)`
2. Disable Quote and Send when the selected recipient is pending MM. Copy:
   > This mobile money recipient is pending provider confirmation. Try again when verification is available.
3. After save / verify callables, trust **server** `isVerified` / `accountRouteVerified` / `verificationStatus` / `providerRouteValidation`. Do not invent `VERIFIED` from `canProceed` or catalog confirmation alone.
4. **Retry verification / Refresh recipient** calls `refreshSavedBeneficiaryVerification` so a later successful resolve can promote the draft.

## Payment Methods receive MM (P0)

5. Same pending rules: if `appUserReceiveRouteVerified != true` **or** `accountRouteVerified != true` **or** pending statuses above → pending section (not funding, not ready receive). Do not invent route verified from ownership alone.
6. Pending MM offers **Retry verification** via `syncAfriexPayoutMethods` (preferred) or `requestMobileMoneyMethodVerification` when OTP ownership is still needed.

## Do not regress

7. Soft catalog confirmation must not unlock send while `accountRouteVerified` is false.
8. Do not change iOS in this handoff.
