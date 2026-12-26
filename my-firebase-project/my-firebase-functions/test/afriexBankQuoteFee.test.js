"use strict";

const {describe, it} = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const {
  buildAfriexBankQuoteParams,
  buildAfriexSwiftQuoteParams,
  buildAfriexPayoutQuoteParams,
  parseAfriexQuoteFeeUsd,
  hasExplicitTransferCorridorProviderFeeOverride,
  isSwiftTransferCorridorKey,
} = require("../lib/afriexBankQuoteFee.js");

describe("Afriex payout quote fee lookup", () => {
  it("builds UG and KE local-bank quote requests with corridor currencies", () => {
    assert.deepEqual(buildAfriexBankQuoteParams({
      amountUsd: 100,
      destinationCurrency: "ugx",
      countryIso2: "ug",
    }), {
      sourceCurrency: "USD",
      sourceAmount: "100.00",
      destinationCurrency: "UGX",
      destinationChannel: "BANK_ACCOUNT",
      destinationCountry: "UG",
    });
    assert.deepEqual(buildAfriexBankQuoteParams({
      amountUsd: 75,
      destinationCurrency: "KES",
      countryIso2: "KE",
    }), {
      sourceCurrency: "USD",
      sourceAmount: "75.00",
      destinationCurrency: "KES",
      destinationChannel: "BANK_ACCOUNT",
      destinationCountry: "KE",
    });
  });

  it("builds US local-bank quote requests in USD", () => {
    assert.deepEqual(buildAfriexBankQuoteParams({
      amountUsd: 200,
      destinationCurrency: "USD",
      countryIso2: "US",
    }), {
      sourceCurrency: "USD",
      sourceAmount: "200.00",
      destinationCurrency: "USD",
      destinationChannel: "BANK_ACCOUNT",
      destinationCountry: "US",
    });
  });

  it("builds the documented indicative SWIFT quote request", () => {
    assert.deepEqual(buildAfriexSwiftQuoteParams({
      amountUsd: 250.5,
      countryIso2: "de",
    }), {
      sourceCurrency: "USD",
      sourceAmount: "250.50",
      destinationCurrency: "USD",
      destinationChannel: "SWIFT",
      destinationCountry: "DE",
    });
  });

  it("allows omitting SWIFT destinationCountry when country is blank", () => {
    assert.deepEqual(buildAfriexPayoutQuoteParams({
      amountUsd: 50,
      destinationCurrency: "USD",
      countryIso2: " ",
      destinationChannel: "SWIFT",
    }), {
      sourceCurrency: "USD",
      sourceAmount: "50.00",
      destinationCurrency: "USD",
      destinationChannel: "SWIFT",
    });
  });

  it("reads the fee from the data envelope", () => {
    assert.equal(parseAfriexQuoteFeeUsd(
      {data: {sourceCurrency: "USD", fee: "1.5"}}, 100), 1.5);
    assert.equal(parseAfriexQuoteFeeUsd(
      {data: {sourceCurrency: "usd", fee: 0.256}}, 100), 0.26);
  });

  it("treats an omitted fee as no fee, as Afriex documents", () => {
    assert.equal(parseAfriexQuoteFeeUsd(
      {data: {sourceCurrency: "USD"}}, 100), 0);
    assert.equal(parseAfriexQuoteFeeUsd(
      {data: {sourceCurrency: "USD", fee: ""}}, 100), 0);
  });

  it("fails closed on untrusted responses", () => {
    for (const body of [
      null,
      "text",
      {data: {fee: "1"}},
      {data: {sourceCurrency: "NGN", fee: "50"}},
      {data: {sourceCurrency: "USD", fee: "-1"}},
      {data: {sourceCurrency: "USD", fee: "abc"}},
      {data: {sourceCurrency: "USD", fee: "101"}},
    ]) {
      assert.equal(parseAfriexQuoteFeeUsd(body, 100), null);
    }
  });

  it("does not treat a stored SWIFT provider fee of 0 as an override", () => {
    assert.equal(isSwiftTransferCorridorKey("DE_SWIFT"), true);
    assert.equal(isSwiftTransferCorridorKey("GH_BANK"), false);
    assert.equal(hasExplicitTransferCorridorProviderFeeOverride("DE_SWIFT", 0), false);
    assert.equal(hasExplicitTransferCorridorProviderFeeOverride("de_swift", "0"), false);
    assert.equal(hasExplicitTransferCorridorProviderFeeOverride("DE_SWIFT", undefined), false);
    assert.equal(hasExplicitTransferCorridorProviderFeeOverride("DE_SWIFT", 2.5), true);
    assert.equal(hasExplicitTransferCorridorProviderFeeOverride("GH_BANK", 0), true);
    assert.equal(hasExplicitTransferCorridorProviderFeeOverride("GH_MOBILE_MONEY", 0), true);
  });

  it("prefers live Quote for bank/SWIFT corridors over Schedule 1", () => {
    const source = fs.readFileSync(
      path.join(__dirname, "../src/index.ts"), "utf8");
    const start = source.indexOf("let afriexQuotedProviderFeeUsd");
    const end = source.indexOf("const providerFeeUsd = override", start);
    assert.ok(start >= 0 && end > start, "fee resolution block not found");
    const block = source.slice(start, end);
    assert.match(block, /destinationRoute === "BANK"/);
    assert.match(block, /destinationRoute === "SWIFT"/);
    assert.match(block, /destinationChannel: "BANK_ACCOUNT"/);
    assert.match(block, /destinationChannel: "SWIFT"/);
    assert.match(block, /Schedule 1 fallback/);
    assert.match(block, /agreedDefaultBankFee !== null/);
    assert.match(block, /omits `fee` means no/);
    assert.match(block, /zero quote must not clear that fee/);
    assert.match(block, /SCHEDULE1_BANK_PROVIDER_FEE/);
    assert.match(block, /SCHEDULE1_MOBILE_MONEY_PROVIDER_FEE/);
    assert.doesNotMatch(block, /defaultBankProviderFeeUsd \?\? 0/);
    assert.match(block, /AGREED_SWIFT_PROVIDER_RATE/);
    assert.match(block, /iso2 !== "US" && !\(Number\(afriexQuotedProviderFeeUsd\) > 0\)/);
    assert.match(source, /hasExplicitTransferCorridorProviderFeeOverride/);
    assert.match(source, /SWIFT `\$0` is not an override/);
    assert.match(source, /resolveAfriexBankPayoutCurrencyOrThrow/);
    assert.doesNotMatch(source, /AFRIEX_USD_SWIFT_PAYOUT_FEE_RATE/);
    assert.doesNotMatch(source, /amountUsd \* 0\.0025/);
    // Live bank catalog countries used in cross-corridor sends must have currencies.
    for (const [iso2, currency] of Object.entries({
      UG: "UGX", KE: "KES", US: "USD", NG: "NGN", GH: "GHS",
    })) {
      assert.match(
        source,
        new RegExp(`${iso2}:\\s*"${currency}"`)
      );
    }
  });

  it("keeps US→US quote fee stack complete for card and ACH", () => {
    const source = fs.readFileSync(
      path.join(__dirname, "../src/index.ts"), "utf8");
    // Same-currency FX must short-circuit (USD→USD = 1).
    assert.match(source, /if \(fromCurrency === toCurrency\) \{\s*return \{rate: 1, realRate: 1\};/s);
    // US local bank is live and priced in USD (not SWIFT).
    assert.match(source, /"US"/);
    assert.match(source, /US:\s*"USD"/);
    assert.doesNotMatch(source, /"US_BANK":\s*\{providerFeeUsd/);
    assert.match(source, /US_LOCAL_BANK_ZERO_PROVIDER_FEE/);
    // Quote response exposes transfer vs funding so clients can show both.
    assert.match(source, /transferFeeAmount:\s*corridorFee/);
    assert.match(source, /fundingFeeAmount:\s*topUpFeeUsd/);
    assert.match(source, /providerFeeUsd:\s*corridorFees\.providerFeeUsd/);
    assert.match(source, /ownerFeeUsd:\s*corridorFees\.ownerFeeUsd/);
    assert.match(source, /topUpFeeUsd/);
    // ACH (EXTERNAL_BANK) gets the same default owner-rate fallback as card.
    const ownerStart = source.indexOf("const fundingTypeForOwner");
    const ownerEnd = source.indexOf("const transferFeeUsd = roundMoney(providerFeeUsd + ownerFeeUsd)", ownerStart);
    assert.ok(ownerStart >= 0 && ownerEnd > ownerStart, "owner fee block not found");
    const ownerBlock = source.slice(ownerStart, ownerEnd);
    assert.match(ownerBlock, /\["EXTERNAL_CARD", "EXTERNAL_BANK"\]/);
    assert.match(ownerBlock, /defaultOwnerFeeRate/);
    assert.match(ownerBlock, /hasOwnerFeeUsd/);
    // Card/ACH top-up applies for bank delivery funding.
    const topUpStart = source.indexOf("const resolveTransferTopUpFee");
    const topUpEnd = source.indexOf("const resolveQuoteRecipientCurrency", topUpStart);
    assert.ok(topUpStart >= 0 && topUpEnd > topUpStart, "top-up fee block not found");
    const topUpBlock = source.slice(topUpStart, topUpEnd);
    assert.match(topUpBlock, /\["EXTERNAL_CARD", "EXTERNAL_BANK"\]/);
  });

  it("fail-closes Send Money fee/FX loops without silent undercharge", () => {
    const source = fs.readFileSync(
      path.join(__dirname, "../src/index.ts"), "utf8");
    // Send-time fee revalidation mirrors FX recheck.
    assert.match(source, /transferQuoteMoneyMatch\(transferFeeUsd, liveFees\.transferFeeUsd\)/);
    assert.match(source, /Transfer fees changed\. Refresh the quote/);
    // Missing ISO2 must not return zero fees.
    assert.match(source, /recipient country is missing, so transfer fees cannot be quoted/);
    // MM FX must not silently fall back to USD.
    assert.match(source, /mobile money recipient currency is not configured/);
    // MM funding quote requires institutionCode (same as send/CASH_IN).
    assert.match(source, /missing its provider institution code\. Re-verify the number in Payment Methods/);
    assert.match(source, /hasOwnerFeeUsd/);
    // Funding FX must resolve from method/country, never silent USD.
    assert.match(source, /resolveExternalMobileMoneyFundingCurrencyOrThrow/);
    // Quote binds funding + recipient details against later mutation.
    assert.match(source, /fundingMethodFingerprint/);
    assert.match(source, /bankRecipientFingerprint/);
    assert.match(source, /mobileRecipientFingerprint/);
    assert.match(source, /appUserRecipientFingerprint/);
  });
});
