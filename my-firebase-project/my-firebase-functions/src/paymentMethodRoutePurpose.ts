/**
 * Mobile-money payment methods can be saved for remittance funding or for
 * App User receive. Older records have no purpose and stay remittance
 * funding so a later App User receive save of the same number is not blocked.
 */

export const REMITTANCE_FUNDING_ROUTE = "REMITTANCE_FUNDING";
export const APP_USER_RECEIVE_ROUTE = "APP_USER_RECEIVE";

export type PaymentMethodRoutePurpose =
  | typeof REMITTANCE_FUNDING_ROUTE
  | typeof APP_USER_RECEIVE_ROUTE;

/**
 * Normalize a client route label.
 * @param {unknown} value Client routePurpose value.
 * @return {PaymentMethodRoutePurpose | ""} Normalized purpose, or empty.
 */
export const normalizePaymentMethodRoutePurpose = (
  value: unknown
): PaymentMethodRoutePurpose | "" => {
  const normalized = String(value || "")
    .trim()
    .replace(/[\s-]+/g, "_")
    .toUpperCase();
  if (normalized === APP_USER_RECEIVE_ROUTE) return APP_USER_RECEIVE_ROUTE;
  if (normalized === REMITTANCE_FUNDING_ROUTE) return REMITTANCE_FUNDING_ROUTE;
  return "";
};

/**
 * Missing or unknown purposes stay remittance funding.
 * @param {unknown} value Stored or requested routePurpose.
 * @return {PaymentMethodRoutePurpose} Effective mobile-money purpose.
 */
export const effectiveMobileMoneyRoutePurpose = (
  value: unknown
): PaymentMethodRoutePurpose => {
  return normalizePaymentMethodRoutePurpose(value) ||
    REMITTANCE_FUNDING_ROUTE;
};

/**
 * Explicit remittance saves stay funding-only. Older records with no
 * purpose keep the previous sync behavior.
 * @param {unknown} routePurpose Stored routePurpose.
 * @return {boolean} Whether payout sync may mark this as a receive route.
 */
export const shouldActivateAppUserReceiveOnSync = (
  routePurpose: unknown
): boolean => {
  return normalizePaymentMethodRoutePurpose(routePurpose) !==
    REMITTANCE_FUNDING_ROUTE;
};

/**
 * Purpose-aware mobile-money duplicate identity.
 * @param {string} network Provider network name.
 * @param {string} phone Digits-only phone number.
 * @param {unknown} routePurpose Requested or stored purpose.
 * @param {function(string): string} toSafeKeyPart Key sanitizer.
 * @return {string} Duplicate key for this number and route.
 */
export const mobileMoneyPaymentMethodDedupeKey = (
  network: string,
  phone: string,
  routePurpose: unknown,
  toSafeKeyPart: (value: string) => string
): string => {
  const purpose = effectiveMobileMoneyRoutePurpose(routePurpose)
    .toLowerCase();
  return [
    "mobile",
    toSafeKeyPart(network || "na"),
    toSafeKeyPart(phone),
    toSafeKeyPart(purpose),
  ].join("_");
};

/**
 * Whether two mobile-money records occupy the same route.
 * @param {Record<string, unknown>} existing Stored payment method.
 * @param {Record<string, unknown>} incoming Incoming save request.
 * @return {boolean} True when that number is already saved on the route.
 */
export const isDuplicateMobileMoneyRoute = (
  existing: Record<string, unknown>,
  incoming: Record<string, unknown>
): boolean => {
  const existingPhone = String(existing.phoneNumber || existing.phone || "")
    .replace(/\D/g, "");
  const incomingPhone = String(incoming.phoneNumber || incoming.phone || "")
    .replace(/\D/g, "");
  if (!existingPhone || existingPhone !== incomingPhone) return false;
  const existingNetwork =
    String(existing.network || "").trim().toLowerCase() || "na";
  const incomingNetwork =
    String(incoming.network || "").trim().toLowerCase() || "na";
  if (existingNetwork !== incomingNetwork) return false;
  return effectiveMobileMoneyRoutePurpose(existing.routePurpose) ===
    effectiveMobileMoneyRoutePurpose(incoming.routePurpose);
};
