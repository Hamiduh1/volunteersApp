/** Match the live states accepted by Firestore rules; substrings are unsafe. */
export const isActiveLiveSessionStatus = (status: unknown): boolean =>
  ["LIVE", "ACTIVE", "STARTED"].includes(String(status || "").trim().toUpperCase());
