/**
 * Applies the configured mobile-money destination list to that rail only.
 * Bank and SWIFT destinations remain subject to their own payout checks.
 * @param {string} route Resolved provider delivery route.
 * @param {string} countryCode Destination ISO country code.
 * @param {Set<string>} mobileCountries Approved mobile-money destinations.
 * @return {boolean} Whether the route passes this particular country gate.
 */
export const isStripeCardDestinationInScope = (
  route: string,
  countryCode: string,
  mobileCountries: ReadonlySet<string>
): boolean => {
  const normalizedRoute = route.trim().toUpperCase();
  const country = countryCode.trim().toUpperCase();
  if (!/^[A-Z]{2}$/.test(country)) return false;
  if (normalizedRoute === "MOBILE_MONEY") return mobileCountries.has(country);
  return normalizedRoute === "BANK" || normalizedRoute === "SWIFT";
};
