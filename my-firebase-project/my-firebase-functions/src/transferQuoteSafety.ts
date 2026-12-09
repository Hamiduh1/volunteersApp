/**
 * Compares a stored FX rate with a freshly fetched rate before funding.
 * @param {unknown} quoted Stored quote rate.
 * @param {unknown} current Current rate.
 * @return {boolean} Whether valid rates match within floating-point precision.
 */
export const transferQuoteRatesMatch = (
  quoted: unknown,
  current: unknown
): boolean => {
  if (typeof quoted !== "number" || typeof current !== "number" ||
    !Number.isFinite(quoted) || !Number.isFinite(current) ||
    quoted <= 0 || current <= 0) {
    return false;
  }
  return Math.abs(quoted - current) <=
    Math.max(Math.abs(quoted), Math.abs(current)) * 1e-9;
};

/**
 * Compares stored quote money (fees) with a freshly resolved amount.
 * Zero is valid (no fee). Rejects negatives / non-finite values.
 * @param {unknown} quoted Stored fee in USD.
 * @param {unknown} current Freshly resolved fee in USD.
 * @return {boolean} Whether amounts match within one cent.
 */
export const transferQuoteMoneyMatch = (
  quoted: unknown,
  current: unknown
): boolean => {
  if (typeof quoted !== "number" || typeof current !== "number" ||
    !Number.isFinite(quoted) || !Number.isFinite(current) ||
    quoted < 0 || current < 0) {
    return false;
  }
  return Math.abs(quoted - current) <= 0.01;
};
