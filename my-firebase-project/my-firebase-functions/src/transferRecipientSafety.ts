/**
 * Pure helpers for Send Money recipient verification state.
 * Keep outage / pending decisions testable without Firebase.
 */

export const MM_PENDING_ROUTE_VALIDATION = "PENDING_AFRIEX_PAYOUT_VALIDATION";
export const MM_PENDING_VERIFICATION_STATUS = "PENDING_AFRIEX_ROUTE_RESOLUTION";
export const MM_NAME_LOOKUP_UNAVAILABLE = "AFRIEX_NAME_LOOKUP_UNAVAILABLE";
export const MM_RESOLVE_UNAVAILABLE_CUSTOMER_CONFIRMED =
  "AFRIEX_RESOLVE_UNAVAILABLE_CUSTOMER_CONFIRMED";

/**
 * Match Afriex's documented "no name enquiry in this country" resolve response.
 * Docs: a country with no account name lookup returns 400. Support confirmed
 * recipient name enquiry is limited to NG/GH; other corridors validate the
 * route only and do not return recipientName. Afriex previously answered the
 * same no-name case with 500, and name-lookup provider failures now return 503.
 * @param {number | null} status Provider HTTP status.
 * @param {string} message Provider message, kept out of logs by the caller.
 * @return {boolean} Whether this is the documented unsupported-name response.
 */
export const isAfriexNameLookupUnavailable = (
  status: number | null, message: string
): boolean => {
  if (status !== 400 && status !== 500 && status !== 503) return false;
  const token = message.toLowerCase().replace(/[^a-z0-9]+/g, "");
  // An invalid account/number is a destination reject, even if the provider
  // also mentions name lookup or name enquiry in the same 400 body.
  if ([
    "invalidaccount",
    "invalidnumber",
    "invalidphone",
    "invaliddestination",
    "accountinvalid",
    "numberinvalid",
    "phoneinvalid",
    "notfound",
    "doesnotexist",
    "couldnotfind",
    "unknownaccount",
    "wrongaccount",
  ].some((phrase) => token.includes(phrase))) {
    return false;
  }
  const mentionsNameLookup = [
    "namelookup",
    "nameenquiry",
    "recipientnameenquiry",
    "accountnamelookup",
  ].some((phrase) => token.includes(phrase));
  const saysUnavailable = [
    "notavailable",
    "isntavailable",
    "unavailable",
    "notsupported",
    "unsupported",
  ].some((phrase) => token.includes(phrase));
  return mentionsNameLookup && saysUnavailable;
};

/**
 * Network failures, timeouts, 429 and 5xx responses from Afriex are outages,
 * not proof that a recipient is wrong. Client errors (4xx) are not outages.
 * @param {unknown} error Error thrown by the Afriex HTTP call.
 * @return {boolean} Whether the failure should keep the recipient pending.
 */
export const isAfriexUpstreamOutageError = (error: unknown): boolean => {
  if (!error || typeof error !== "object") return false;
  const axiosLike = error as {
    isAxiosError?: boolean;
    response?: {status?: unknown};
  };
  if (axiosLike.isAxiosError !== true) return false;
  const status = Number(axiosLike.response?.status);
  // No response means a network failure or timeout.
  if (!Number.isInteger(status)) return true;
  return status >= 500 || status === 429;
};

/**
 * Distinguishes unsupported name enquiry from a genuine resolution outage.
 * @param {object} params Country, provider failure code, and fallback policy.
 * @return {string} The permitted fallback, or REJECT.
 */
export const mobileMoneyResolutionFallback = (params: {
  countryCode: string;
  failureCode: unknown;
  allowOutageFallback: boolean;
  allowCustomerConfirmation: boolean;
  allowOutageCustomerConfirmation?: boolean;
}): "CUSTOMER_CONFIRMATION" | "OUTAGE_CUSTOMER_CONFIRMATION" |
  "PENDING" | "REJECT" => {
  const country = params.countryCode.trim().toUpperCase();
  const failure = String(params.failureCode || "").trim().toUpperCase();
  // Outage confirmation is retained as a named fallback for callers, but a
  // provider outage never becomes route proof. Resolve handlers persist the
  // recipient or receive route as pending until a live check succeeds.
  if (
    params.allowOutageCustomerConfirmation === true &&
    /^[A-Z]{2}$/.test(country) &&
    !["NG", "GH"].includes(country) &&
    [
      "AFRIEX_RESOLUTION_UPSTREAM_UNAVAILABLE",
      "AFRIEX_RESOLUTION_TEMPORARILY_UNAVAILABLE",
    ].includes(failure)
  ) {
    return "OUTAGE_CUSTOMER_CONFIRMATION";
  }
  if (failure === "AFRIEX_NAME_LOOKUP_UNAVAILABLE") {
    if (!/^[A-Z]{2}$/.test(country) || ["NG", "GH"].includes(country)) {
      return "REJECT";
    }
    if (params.allowCustomerConfirmation) return "CUSTOMER_CONFIRMATION";
    return params.allowOutageFallback ? "PENDING" : "REJECT";
  }
  // Afriex name enquiry is NG/GH only. Outside those corridors a resolve 5xx
  // is the name-lookup provider failing, not proof the number is invalid.
  // Sender confirmation completes verification; payout still validates later.
  if (
    params.allowCustomerConfirmation &&
    /^[A-Z]{2}$/.test(country) &&
    !["NG", "GH"].includes(country) &&
    [
      "AFRIEX_RESOLUTION_UPSTREAM_UNAVAILABLE",
      "AFRIEX_RESOLUTION_TEMPORARILY_UNAVAILABLE",
    ].includes(failure)
  ) {
    return "CUSTOMER_CONFIRMATION";
  }
  // NG/GH still need a live name. Registration may keep a pending draft when
  // resolve is down or the live key cannot call payment-method/resolve yet.
  if (params.allowOutageFallback && [
    "AFRIEX_RESOLUTION_UPSTREAM_UNAVAILABLE",
    "AFRIEX_RESOLUTION_TEMPORARILY_UNAVAILABLE",
    "AFRIEX_API_KEY_REJECTED",
    "AFRIEX_PAYMENT_METHOD_PERMISSION_DENIED",
  ].includes(failure)) return "PENDING";
  return "REJECT";
};

export type MobileMoneyRecipientVerificationFields = {
  verificationStatus: string;
  isVerified: boolean;
  accountRouteVerified: boolean;
  providerRouteValidation: string;
  providerVerifiedAtMs: number | null;
};

/**
 * When Afriex resolve is down (`accountRouteVerified=false`), persist the
 * recipient as pending — never as verified — so quote/send stay blocked.
 * @param {object} params Route/name verification flags and optional clock.
 * @return {MobileMoneyRecipientVerificationFields} Fields for the recipient.
 */
export const mobileMoneyRecipientVerificationFields = (params: {
  accountRouteVerified: boolean;
  accountNameVerified: boolean;
  nameLookupUnavailable?: boolean;
  resolveOutageConfirmed?: boolean;
  nowMs?: number;
}): MobileMoneyRecipientVerificationFields => {
  if (!params.accountRouteVerified) {
    return {
      verificationStatus: MM_PENDING_VERIFICATION_STATUS,
      isVerified: false,
      accountRouteVerified: false,
      providerRouteValidation: MM_PENDING_ROUTE_VALIDATION,
      providerVerifiedAtMs: null,
    };
  }
  return {
    verificationStatus: params.accountNameVerified ?
      "VERIFIED_AFRIEX_NAME_CONFIRMED" :
      "VERIFIED_AFRIEX_ROUTE_CUSTOMER_CONFIRMED",
    isVerified: true,
    accountRouteVerified: true,
    providerRouteValidation: params.resolveOutageConfirmed ?
      MM_RESOLVE_UNAVAILABLE_CUSTOMER_CONFIRMED :
      params.nameLookupUnavailable ?
        MM_NAME_LOOKUP_UNAVAILABLE : "AFRIEX_RESOLVED",
    providerVerifiedAtMs: params.nowMs ?? Date.now(),
  };
};

export const normalizeRecipientTypeToken = (raw: unknown): string =>
  String(raw || "MOBILE_MONEY")
    .trim()
    .toUpperCase()
    .replace(/[\s-]+/g, "_");

/**
 * True when a saved MM recipient must not fund a quote/send yet.
 * @param {object} stored Saved recipient fields from Firestore.
 * @return {boolean} Whether quote/send should stay blocked.
 */
export const hasPendingMobileMoneyRoute = (stored: {
  type?: unknown;
  recipientType?: unknown;
  deliveryRoute?: unknown;
  isVerified?: unknown;
  accountRouteVerified?: unknown;
  providerRouteValidation?: unknown;
  verificationStatus?: unknown;
}): boolean => {
  const type = normalizeRecipientTypeToken(
    stored.type ||
      stored.recipientType ||
      stored.deliveryRoute ||
      "MOBILE_MONEY"
  );
  if (type !== "MOBILE_MONEY" && type !== "MOBILEMONEY") return false;
  if (stored.isVerified !== true || stored.accountRouteVerified !== true) {
    return true;
  }
  const routeValidation = String(stored.providerRouteValidation || "")
    .trim()
    .toUpperCase();
  if (routeValidation === MM_PENDING_ROUTE_VALIDATION) return true;
  const status = String(stored.verificationStatus || "").trim().toUpperCase();
  return (
    status === MM_PENDING_VERIFICATION_STATUS ||
    status === "PENDING_PROVIDER_VERIFICATION"
  );
};

/**
 * Transfer/send must reject resolve outages for every MM corridor.
 * Recipient registration may still save a pending draft.
 * @param {object} params Outage flag and recipient-registration mode.
 * @return {boolean} True when transfer/send must fail closed.
 */
export const shouldRejectMobileMoneyTransferOnResolveOutage = (params: {
  accountRouteVerified: boolean;
  isRecipientRegistration: boolean;
}): boolean => {
  if (params.accountRouteVerified) return false;
  return !params.isRecipientRegistration;
};

/**
 * Saved-recipient reuse at TRANSFER time may skip Afriex resolve when the
 * stored proof already came from a live route check. Unchanged Uganda and
 * other no-name corridor recipients keep that proof until the route changes.
 * Outage-confirmed records stay pending and must re-resolve.
 * @param {object} stored Saved beneficiary or verification provider fields.
 * @return {boolean} Whether AML/corridor-only reuse is allowed.
 */
export const canReuseSavedMobileMoneyVerification = (stored: {
  type?: unknown;
  recipientType?: unknown;
  deliveryRoute?: unknown;
  providerRouteValidation?: unknown;
  verificationStatus?: unknown;
  isVerified?: unknown;
  accountRouteVerified?: unknown;
}): boolean => {
  // Pending drafts and outage-confirmed records are not live route proof.
  // Any other verified saved mobile-money route can skip a second Afriex
  // lookup at send time, including Uganda no-name confirmations.
  if (hasPendingMobileMoneyRoute(stored)) return false;
  const routeValidation = String(stored.providerRouteValidation || "")
    .trim()
    .toUpperCase();
  return routeValidation !== MM_RESOLVE_UNAVAILABLE_CUSTOMER_CONFIRMED;
};
