"use strict";

const {describe, it} = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const {
  mobileMoneyRecipientVerificationFields,
  hasPendingMobileMoneyRoute,
  canReuseSavedMobileMoneyVerification,
  shouldRejectMobileMoneyTransferOnResolveOutage,
  mobileMoneyResolutionFallback,
  isAfriexNameLookupUnavailable,
  isAfriexUpstreamOutageError,
  MM_NAME_LOOKUP_UNAVAILABLE,
  MM_PENDING_ROUTE_VALIDATION,
  MM_PENDING_VERIFICATION_STATUS,
  MM_RESOLVE_UNAVAILABLE_CUSTOMER_CONFIRMED,
} = require("../lib/transferRecipientSafety.js");

describe("Outage customer confirmation for no-name-enquiry corridors", () => {
  const outage = "AFRIEX_RESOLUTION_UPSTREAM_UNAVAILABLE";
  const base = {
    failureCode: outage,
    allowOutageFallback: true,
    allowCustomerConfirmation: true,
    allowOutageCustomerConfirmation: true,
  };

  it("accepts sender confirmation during an outage outside NG and GH", () => {
    for (const countryCode of ["UG", "KE", "TZ"]) {
      assert.equal(
        mobileMoneyResolutionFallback({...base, countryCode}),
        "OUTAGE_CUSTOMER_CONFIRMATION"
      );
    }
  });

  it("never applies to NG or GH, or when not requested", () => {
    for (const countryCode of ["NG", "GH"]) {
      assert.equal(
        mobileMoneyResolutionFallback({...base, countryCode}),
        "PENDING"
      );
    }
    assert.equal(
      mobileMoneyResolutionFallback({
        ...base, countryCode: "UG", allowOutageCustomerConfirmation: false,
      }),
      "CUSTOMER_CONFIRMATION"
    );
  });

  it("does not hide key or permission problems", () => {
    for (const failureCode of [
      "AFRIEX_API_KEY_REJECTED",
      "AFRIEX_PAYMENT_METHOD_PERMISSION_DENIED",
    ]) {
      assert.equal(
        mobileMoneyResolutionFallback({...base, countryCode: "UG", failureCode}),
        "PENDING"
      );
    }
  });

  it("keeps an outage confirmation pending instead of verified", () => {
    const fields = mobileMoneyRecipientVerificationFields({
      accountRouteVerified: false,
      accountNameVerified: false,
      nameLookupUnavailable: false,
      resolveOutageConfirmed: false,
      nowMs: 1,
    });
    assert.equal(fields.isVerified, false);
    assert.equal(fields.accountRouteVerified, false);
    assert.equal(fields.verificationStatus, MM_PENDING_VERIFICATION_STATUS);
    assert.equal(fields.providerRouteValidation, MM_PENDING_ROUTE_VALIDATION);
    assert.equal(hasPendingMobileMoneyRoute({
      type: "MOBILE_MONEY",
      isVerified: fields.isVerified,
      accountRouteVerified: fields.accountRouteVerified,
      providerRouteValidation: fields.providerRouteValidation,
      verificationStatus: fields.verificationStatus,
    }), true);
  });
});

describe("Afriex upstream outage classification", () => {
  it("treats 5xx, 429, and network or timeout failures as outages", () => {
    assert.equal(isAfriexUpstreamOutageError({isAxiosError: true, response: {status: 503}}), true);
    assert.equal(isAfriexUpstreamOutageError({isAxiosError: true, response: {status: 500}}), true);
    assert.equal(isAfriexUpstreamOutageError({isAxiosError: true, response: {status: 429}}), true);
    assert.equal(isAfriexUpstreamOutageError({isAxiosError: true, code: "ECONNABORTED"}), true);
  });

  it("does not treat client errors or non-HTTP errors as outages", () => {
    assert.equal(isAfriexUpstreamOutageError({isAxiosError: true, response: {status: 400}}), false);
    assert.equal(isAfriexUpstreamOutageError({isAxiosError: true, response: {status: 409}}), false);
    assert.equal(isAfriexUpstreamOutageError(new Error("boom")), false);
    assert.equal(isAfriexUpstreamOutageError(null), false);
  });
});

describe("Afriex name lookup response classification", () => {
  it("accepts explicit unavailable wording for 400 and name-lookup 5xx", () => {
    for (const text of [
      "Account name lookup is not available in this country",
      "Account name lookup isn't available in this country",
      "Account name lookup is unavailable in this country",
      "Account name lookup is not available for mobile money in this country",
      "Afriex returned 400: Account name lookup is not available for mobile money in this country",
      "Recipient name enquiry is not supported for this corridor",
    ]) {
      assert.equal(isAfriexNameLookupUnavailable(400, text), true);
      assert.equal(isAfriexNameLookupUnavailable(500, text), true);
      assert.equal(isAfriexNameLookupUnavailable(503, text), true);
      assert.equal(isAfriexNameLookupUnavailable(401, text), false);
    }
    assert.equal(
      isAfriexNameLookupUnavailable(503, "It's not you, it's us, please reach out to support"),
      false
    );
    assert.equal(isAfriexNameLookupUnavailable(400, "invalid account"), false);
    assert.equal(
      isAfriexNameLookupUnavailable(400, "We are unable to validate the beneficiary, please try again"),
      false
    );
  });

  it("does not treat invalid-destination wording as a no-name success", () => {
    for (const text of [
      "Account name lookup failed because the account number is invalid",
      "The account name lookup could not find this invalid account",
      "account name lookup: invalid phone number",
      "Recipient name enquiry failed: invalid account",
      "Account name lookup returned an invalid destination",
    ]) {
      assert.equal(isAfriexNameLookupUnavailable(400, text), false);
    }
  });
});

describe("recipient save outage safeguards", () => {
  it("does not overwrite saved recipients with a pending result", () => {
    const source = fs.readFileSync(path.join(__dirname, "../src/index.ts"), "utf8");
    const start = source.indexOf("export const applyApprovedBeneficiaryVerification");
    const end = source.indexOf("interface RequestMobileMoneyCashOutPayload", start);
    assert.ok(start >= 0 && end > start);
    const handler = source.slice(start, end);
    assert.match(handler, /providerRouteResolvePending && \(beneficiarySnap\.exists \|\| samePhone\)/);
    assert.doesNotMatch(handler, /verificationStatus:\s*"VERIFIED"/);
  });
});

describe("mobileMoneyRecipientVerificationFields", () => {
  it("marks outage saves as pending, not verified", () => {
    const fields = mobileMoneyRecipientVerificationFields({
      accountRouteVerified: false,
      accountNameVerified: false,
      nowMs: 1,
    });
    assert.equal(fields.isVerified, false);
    assert.equal(fields.accountRouteVerified, false);
    assert.equal(fields.verificationStatus, MM_PENDING_VERIFICATION_STATUS);
    assert.equal(fields.providerRouteValidation, MM_PENDING_ROUTE_VALIDATION);
    assert.equal(fields.providerVerifiedAtMs, null);
  });

  it("marks successful resolve as verified", () => {
    const fields = mobileMoneyRecipientVerificationFields({
      accountRouteVerified: true,
      accountNameVerified: true,
      nowMs: 42,
    });
    assert.equal(fields.isVerified, true);
    assert.equal(fields.accountRouteVerified, true);
    assert.equal(fields.verificationStatus, "VERIFIED_AFRIEX_NAME_CONFIRMED");
    assert.equal(fields.providerRouteValidation, "AFRIEX_RESOLVED");
    assert.equal(fields.providerVerifiedAtMs, 42);
  });

  it("records a customer-confirmed no-name route without claiming name enquiry", () => {
    const fields = mobileMoneyRecipientVerificationFields({
      accountRouteVerified: true,
      accountNameVerified: false,
      nameLookupUnavailable: true,
      nowMs: 42,
    });
    assert.equal(fields.isVerified, true);
    assert.equal(fields.accountRouteVerified, true);
    assert.equal(fields.verificationStatus, "VERIFIED_AFRIEX_ROUTE_CUSTOMER_CONFIRMED");
    assert.equal(fields.providerRouteValidation, MM_NAME_LOOKUP_UNAVAILABLE);
  });
});

describe("hasPendingMobileMoneyRoute", () => {
  it("blocks quote/send for pending MM recipients", () => {
    assert.equal(
      hasPendingMobileMoneyRoute({
        type: "MOBILE_MONEY",
        accountRouteVerified: false,
        providerRouteValidation: MM_PENDING_ROUTE_VALIDATION,
      }),
      true
    );
  });

  it("allows verified MM recipients", () => {
    assert.equal(
      hasPendingMobileMoneyRoute({
        type: "MOBILE_MONEY",
        isVerified: true,
        accountRouteVerified: true,
        providerRouteValidation: "AFRIEX_RESOLVED",
        verificationStatus: "VERIFIED_AFRIEX_ROUTE_CUSTOMER_CONFIRMED",
      }),
      false
    );
  });

  it("blocks missing or false server verification flags", () => {
    for (const stored of [
      {isVerified: false, accountRouteVerified: true},
      {isVerified: true, accountRouteVerified: false},
      {isVerified: true},
      {accountRouteVerified: true},
    ]) assert.equal(hasPendingMobileMoneyRoute({type: "MOBILE_MONEY", ...stored}), true);
  });

  it("ignores non-MM types", () => {
    assert.equal(
      hasPendingMobileMoneyRoute({
        type: "SWIFT_BANK",
        accountRouteVerified: false,
      }),
      false
    );
  });
});

describe("mobileMoneyResolutionFallback", () => {
  it("permits explicit no-name-enquiry responses outside NG/GH", () => {
    for (const country of ["UG", "KE", "RW"]) {
      assert.equal(mobileMoneyResolutionFallback({
        countryCode: country, failureCode: "AFRIEX_NAME_LOOKUP_UNAVAILABLE",
        allowOutageFallback: false, allowCustomerConfirmation: true,
      }), "CUSTOMER_CONFIRMATION");
    }
  });

  it("rejects name-enquiry failures in NG/GH and invalid countries", () => {
    for (const country of ["NG", "GH", "", "UGA"]) {
      assert.equal(mobileMoneyResolutionFallback({
        countryCode: country, failureCode: "AFRIEX_NAME_LOOKUP_UNAVAILABLE",
        allowOutageFallback: true, allowCustomerConfirmation: true,
      }), "REJECT");
    }
  });

  it("keeps outages pending only when fallback is allowed", () => {
    for (const failureCode of [
      "AFRIEX_RESOLUTION_UPSTREAM_UNAVAILABLE",
      "AFRIEX_RESOLUTION_TEMPORARILY_UNAVAILABLE",
      "AFRIEX_API_KEY_REJECTED",
      "AFRIEX_PAYMENT_METHOD_PERMISSION_DENIED",
    ]) {
      const expectedWhenConfirming = [
        "AFRIEX_RESOLUTION_UPSTREAM_UNAVAILABLE",
        "AFRIEX_RESOLUTION_TEMPORARILY_UNAVAILABLE",
      ].includes(failureCode) ? "CUSTOMER_CONFIRMATION" : "PENDING";
      assert.equal(mobileMoneyResolutionFallback({countryCode: "UG", failureCode, allowOutageFallback: true, allowCustomerConfirmation: true}), expectedWhenConfirming);
      assert.equal(
        mobileMoneyResolutionFallback({countryCode: "UG", failureCode, allowOutageFallback: false, allowCustomerConfirmation: true}),
        expectedWhenConfirming === "CUSTOMER_CONFIRMATION" ? "CUSTOMER_CONFIRMATION" : "REJECT"
      );
    }
    assert.equal(mobileMoneyResolutionFallback({
      countryCode: "UG", failureCode: "AFRIEX_RESOLUTION_ROUTE_REJECTED", allowOutageFallback: true, allowCustomerConfirmation: true,
    }), "REJECT");
  });

  it("does not expand the fallback to other mobile money flows", () => {
    assert.equal(mobileMoneyResolutionFallback({
      countryCode: "UG", failureCode: "AFRIEX_NAME_LOOKUP_UNAVAILABLE",
      allowOutageFallback: true, allowCustomerConfirmation: false,
    }), "PENDING");
  });

  it("accepts a no-name corridor confirmation even when name lookup returns 5xx", () => {
    assert.equal(mobileMoneyResolutionFallback({
      countryCode: "UG",
      failureCode: "AFRIEX_NAME_LOOKUP_UNAVAILABLE",
      allowOutageFallback: false,
      allowCustomerConfirmation: true,
      allowOutageCustomerConfirmation: false,
    }), "CUSTOMER_CONFIRMATION");
    assert.equal(mobileMoneyResolutionFallback({
      countryCode: "UG",
      failureCode: "AFRIEX_RESOLUTION_UPSTREAM_UNAVAILABLE",
      allowOutageFallback: false,
      allowCustomerConfirmation: true,
      allowOutageCustomerConfirmation: false,
    }), "CUSTOMER_CONFIRMATION");
    assert.equal(mobileMoneyResolutionFallback({
      countryCode: "NG",
      failureCode: "AFRIEX_RESOLUTION_UPSTREAM_UNAVAILABLE",
      allowOutageFallback: false,
      allowCustomerConfirmation: true,
      allowOutageCustomerConfirmation: false,
    }), "REJECT");
  });
});

describe("shouldRejectMobileMoneyTransferOnResolveOutage", () => {
  it("rejects transfer/send during outage", () => {
    assert.equal(
      shouldRejectMobileMoneyTransferOnResolveOutage({
        accountRouteVerified: false,
        isRecipientRegistration: false,
      }),
      true
    );
  });

  it("allows registration to continue as pending during outage", () => {
    assert.equal(
      shouldRejectMobileMoneyTransferOnResolveOutage({
        accountRouteVerified: false,
        isRecipientRegistration: true,
      }),
      false
    );
  });
});

describe("canReuseSavedMobileMoneyVerification", () => {
  const ready = {
    type: "MOBILE_MONEY",
    isVerified: true,
    accountRouteVerified: true,
  };

  it("allows reuse for a verified saved route, including older verified records", () => {
    assert.equal(
      canReuseSavedMobileMoneyVerification({
        ...ready,
        verificationStatus: "VERIFIED_AFRIEX_NAME_CONFIRMED",
        providerRouteValidation: "AFRIEX_RESOLVED",
      }),
      true
    );
    assert.equal(
      canReuseSavedMobileMoneyVerification({
        ...ready,
        verificationStatus: "VERIFIED_AFRIEX_ROUTE_CUSTOMER_CONFIRMED",
        providerRouteValidation: "AFRIEX_RESOLVED",
      }),
      true
    );
    assert.equal(
      canReuseSavedMobileMoneyVerification({
        ...ready,
        verificationStatus: "VERIFIED",
      }),
      true
    );
  });

  it("reuses unchanged verified route-only recipients and re-resolves outage records", () => {
    assert.equal(
      canReuseSavedMobileMoneyVerification({
        ...ready,
        verificationStatus: "VERIFIED_AFRIEX_ROUTE_CUSTOMER_CONFIRMED",
        providerRouteValidation: MM_NAME_LOOKUP_UNAVAILABLE,
      }),
      true
    );
    assert.equal(
      canReuseSavedMobileMoneyVerification({
        ...ready,
        verificationStatus: "VERIFIED_AFRIEX_ROUTE_CUSTOMER_CONFIRMED",
        providerRouteValidation: MM_RESOLVE_UNAVAILABLE_CUSTOMER_CONFIRMED,
      }),
      false
    );
  });

  it("never reuses pending drafts", () => {
    assert.equal(
      canReuseSavedMobileMoneyVerification({
        type: "MOBILE_MONEY",
        isVerified: false,
        accountRouteVerified: false,
        verificationStatus: MM_PENDING_VERIFICATION_STATUS,
        providerRouteValidation: MM_PENDING_ROUTE_VALIDATION,
      }),
      false
    );
  });
});
