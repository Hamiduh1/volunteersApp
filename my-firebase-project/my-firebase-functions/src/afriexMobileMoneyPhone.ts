  /**
 * Validates an international phone for Afriex's two mobile-money fields.
 * @param {string} value International phone, with optional separators.
 * @return {{e164: string, accountNumber: string}} Provider-safe formats.
 */
export function formatAfriexMobileMoneyPhone(value: string): {
  e164: string;
  accountNumber: string;
} {
  const input = value.trim();
  if (!/^\+?[0-9][0-9\s().-]*$/.test(input)) {
    throw new Error("A valid international mobile money number is required.");
  }
  const digits = input.replace(/[^0-9]/g, "");
  if (!/^[1-9]\d{7,14}$/.test(digits)) {
    throw new Error("A valid international mobile money number is required.");
  }
  return {e164: `+${digits}`, accountNumber: digits};
}
