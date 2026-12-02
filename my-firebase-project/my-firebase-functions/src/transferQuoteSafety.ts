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
