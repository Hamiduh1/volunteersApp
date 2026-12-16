/**
 * Afriex does not publish a static public fee table. Its documented way to
 * price a withdrawal is `GET /api/v1/transaction/quote`, which returns the fee
 * in the source currency (omitted when no fee applies). These helpers keep the
 * request shape and response parsing pure so they can be tested.
 *
 * @see https://docs.afriex.com/api-reference/endpoint/transactions/quote
 */

export const AFRIEX_BANK_QUOTE_FEE_SOURCE = "AFRIEX_QUOTE_INDICATIVE";
export const AFRIEX_SWIFT_QUOTE_FEE_SOURCE = "AFRIEX_QUOTE_INDICATIVE";

export type AfriexPayoutQuoteChannel =
  "BANK_ACCOUNT" | "ACH_BANK_ACCOUNT" | "MOBILE_MONEY" | "SWIFT";

/**
 * SWIFT corridor keys end in `_SWIFT`. Owner fee settings can persist a
 * placeholder `providerFeeUsd` of 0 beside the SWIFT owner markup.
 * @param {string} corridorKey Corridor map key such as `DE_SWIFT`.
 * @return {boolean} True when the key is a SWIFT payout corridor.
 */
export const isSwiftTransferCorridorKey = (corridorKey: string): boolean =>
  /_SWIFT$/i.test(String(corridorKey || "").trim());

/**
 * Admin provider-fee rows become quote overrides only when they are explicit.
 * SWIFT `$0` is the Owner UI placeholder for the live 0.25%/Afriex Quote
 * commercial, so it must not freeze the provider fee at zero.
 * Local-bank and mobile-money `$0` rows remain valid agreed overrides.
 * @param {string} corridorKey Corridor map key.
 * @param {unknown} providerFeeUsd Stored provider fee, if any.
 * @return {boolean} True when quote pricing should use the stored provider fee.
 */
export const hasExplicitTransferCorridorProviderFeeOverride = (
  corridorKey: string,
  providerFeeUsd: unknown
): boolean => {
  if (
    providerFeeUsd === null ||
    providerFeeUsd === undefined ||
    providerFeeUsd === ""
  ) {
    return false;
  }
  const fee = Number(providerFeeUsd);
  if (!Number.isFinite(fee) || fee < 0) return false;
  if (isSwiftTransferCorridorKey(corridorKey)) return fee > 0;
  return true;
};

/**
 * Build the query for an indicative USD payout quote.
 * Local bank uses BANK_ACCOUNT + destination country/currency.
 * SWIFT uses destinationChannel=SWIFT and USD
 * (country optional per Afriex docs).
 * @param {object} args Corridor and amount to price.
 * @return {Record<string, string>} Query parameters for the quote endpoint.
 */
export const buildAfriexPayoutQuoteParams = (args: {
  amountUsd: number;
  destinationCurrency: string;
  countryIso2: string;
  destinationChannel: AfriexPayoutQuoteChannel;
}): Record<string, string> => {
  const params: Record<string, string> = {
    sourceCurrency: "USD",
    sourceAmount: args.amountUsd.toFixed(2),
    destinationCurrency: args.destinationCurrency.trim().toUpperCase(),
    destinationChannel: args.destinationChannel,
  };
  const country = args.countryIso2.trim().toUpperCase();
  // Afriex allows omitting destinationCountry for SWIFT, but when we know it
  // we send it so corridor-specific fees are priced correctly.
  if (country) {
    params.destinationCountry = country;
  }
  return params;
};

/**
 * Build the query for an indicative USD-to-local bank payout quote.
 * @param {object} args Corridor and amount to price.
 * @return {Record<string, string>} Query parameters for the quote endpoint.
 */
export const buildAfriexBankQuoteParams = (args: {
  amountUsd: number;
  destinationCurrency: string;
  countryIso2: string;
}): Record<string, string> => buildAfriexPayoutQuoteParams({
  ...args,
  destinationChannel: "BANK_ACCOUNT",
});

/**
 * Build the query for an indicative USD SWIFT payout quote.
 * @param {object} args Corridor and amount to price.
 * @return {Record<string, string>} Query parameters for the quote endpoint.
 */
export const buildAfriexSwiftQuoteParams = (args: {
  amountUsd: number;
  countryIso2: string;
}): Record<string, string> => buildAfriexPayoutQuoteParams({
  amountUsd: args.amountUsd,
  destinationCurrency: "USD",
  countryIso2: args.countryIso2,
  destinationChannel: "SWIFT",
});

/**
 * Read the provider fee (USD) from a quote response.
 * Returns null when the response cannot be trusted, so callers fail closed.
 * @param {unknown} body Parsed JSON body of the quote response.
 * @param {number} amountUsd USD amount that was quoted.
 * @return {number | null} Fee in USD, 0 when Afriex omits it, else null.
 */
export const parseAfriexQuoteFeeUsd = (
  body: unknown,
  amountUsd: number
): number | null => {
  if (!body || typeof body !== "object") return null;
  const root = body as {data?: unknown};
  const data = (root.data && typeof root.data === "object" ?
    root.data : body) as Record<string, unknown>;
  const currency = typeof data["sourceCurrency"] === "string" ?
    data["sourceCurrency"].trim().toUpperCase() : "";
  // The fee is denominated in the source currency; only USD is accepted.
  if (currency !== "USD") return null;
  const rawFee = data["fee"];
  if (rawFee === undefined || rawFee === null || rawFee === "") return 0;
  const fee = Number(rawFee);
  if (!Number.isFinite(fee) || fee < 0) return null;
  // A fee larger than the transfer itself is a malformed or hostile response.
  if (fee > amountUsd) return null;
  return Math.round(fee * 100) / 100;
};
