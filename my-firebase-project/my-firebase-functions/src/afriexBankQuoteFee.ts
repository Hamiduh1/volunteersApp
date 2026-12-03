/**
 * Afriex does not publish a per-country local-bank fee table. Its documented
 * way to price a bank payout is `GET /api/v1/transaction/quote`, which returns
 * the fee in the source currency (omitted when no fee applies). These helpers
 * keep the request shape and response parsing pure so they can be tested.
 */

export const AFRIEX_BANK_QUOTE_FEE_SOURCE = "AFRIEX_QUOTE_INDICATIVE";

/**
 * Build the query for an indicative USD-to-local bank payout quote.
 * @param {object} args Corridor and amount to price.
 * @return {Record<string, string>} Query parameters for the quote endpoint.
 */
export const buildAfriexBankQuoteParams = (args: {
  amountUsd: number;
  destinationCurrency: string;
  countryIso2: string;
}): Record<string, string> => ({
  sourceCurrency: "USD",
  sourceAmount: args.amountUsd.toFixed(2),
  destinationCurrency: args.destinationCurrency.trim().toUpperCase(),
  destinationChannel: "BANK_ACCOUNT",
  destinationCountry: args.countryIso2.trim().toUpperCase(),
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
