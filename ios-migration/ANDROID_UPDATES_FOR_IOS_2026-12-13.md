# Android / shared backend update for iOS (2026-12-13)

Who updated last: **Android + shared Cloud Functions.**

Cloud Functions in `my-firebase-project/my-firebase-functions` are shared by Android and iOS. iOS Send Money should keep using the live `getWalletTransferQuote` response. No iOS quote parser change is required if the app already displays server `transferFeeUsd`, `topUpFeeUsd` / `fundingFeeAmount`, `totalFee` / `corridorFee`, and `totalDebit`.

## SWIFT provider fee cannot be frozen at $0

**Problem:** Owner fee settings could save every SWIFT corridor with `providerFeeUsd: 0`. Quote pricing treated any saved `providerFeeUsd`, including `0`, as an admin override. That skipped live Afriex Quote and charged a `$0` SWIFT provider fee.

**Now:**

1. A stored SWIFT `providerFeeUsd` of `0` is not an override.
2. SWIFT quotes keep this order:
   - a positive stored `XX_SWIFT.providerFeeUsd`, if an owner later agrees a non-zero commercial
   - otherwise live Afriex `GET /transaction/quote`
   - production still fails closed if Quote lookup is disabled and no positive override exists
3. `ownerSaveFeeSettings` accepts SWIFT rows with owner markup only. A SWIFT provider fee of `0` is omitted from `app_config/fee_settings.transferCorridorFees`.
4. Android Owner fee settings no longer writes SWIFT `providerFeeUsd`. Local-bank and mobile-money `$0` rows remain valid agreed overrides.

## iOS action

| Item | iOS action |
| --- | --- |
| Send Money quote / review / receipt | Keep using the server quote totals. SWIFT provider fee is already inside `transferFeeUsd` / `totalFee`. |
| Owner fee settings, if iOS can save `transferCorridorFees` | Do not write SWIFT `providerFeeUsd: 0`. Send owner markup only, or a positive agreed SWIFT provider fee. |
| Existing saved `$0` SWIFT rows | No client change. After Functions deploy, quotes ignore those `$0` provider rows. |

## Not part of this handoff

This note covers the SWIFT `$0` provider-fee hole. It does not change quote field names, send binding, or bank/SWIFT funding rules.
