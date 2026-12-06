/** An empty configuration means no optional restriction; a supplied list must be valid. */
export const isValidOptionalCountryList = (value: string): boolean => {
  const raw = value.trim();
  return !raw || raw.split(",").every((country) => /^[A-Z]{2}$/.test(country.trim().toUpperCase()));
};
