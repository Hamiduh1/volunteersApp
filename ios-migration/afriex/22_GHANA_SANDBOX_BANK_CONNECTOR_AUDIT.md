# Ghana Sandbox Bank Connector Audit

Date: 2026-07-27  
Environment: Afriex sandbox  
Route: `BANK_ACCOUNT`, country `GH`

## Result

The Afriex institution list returned 20 Ghana bank/mobile-wallet codes, including
`CAL` for CAL Bank. Every listed code returned HTTP `422` with the same Alpay
connector rejection when submitted to the payment-method resolve endpoint.

An isolated sandbox customer was created successfully, but creating a
`BANK_ACCOUNT` withdrawal payment method for `CAL` also returned HTTP `422`.
This confirms the failure is not a client-side bank-code mapping issue and is
not limited to CAL.

## Affected Sandbox Codes

`ABS`, `ACB`, `ARB`, `CAL`, `CBG`, `ECO`, `FIB`, `FAB`, `GMO`, `GTB`, `GHL`,
`NIB`, `OMN`, `RPB`, `SIS`, `SCB`, `SGB`, `UBA`, `ZEE`, `ZEB`.

## App Safeguard

- Ghana is removed from the sandbox local-bank institution picker.
- Ghana mobile-money payouts remain enabled and unchanged.
- A saved Ghana local-bank recipient now receives a clear sandbox connector
  message before any provider customer or payment-method provisioning occurs.
- A separately configured SWIFT recipient remains a different provider route.

## Afriex Follow-Up

Ask Afriex to enable or provide the active Ghana `BANK_ACCOUNT`/Alpay sandbox
connector and confirm whether the published institution-list codes are the
same codes required by payment-method resolve and creation.
