/* eslint-disable max-len */

export type SellerCapabilityPair = {
  card_payments: {requested: true};
  transfers: {requested: true};
};

/**
 * Normalize Stripe capability status strings or status objects.
 * @param {unknown} value Capability status from Stripe.
 * @return {string} Lowercase status text, or empty string.
 */
const capabilityStatus = (value: unknown): string => {
  if (typeof value === "string") return value.trim().toLowerCase();
  if (value && typeof value === "object") {
    const status = (value as {status?: unknown}).status;
    if (typeof status === "string") return status.trim().toLowerCase();
  }
  return "";
};

/**
 * True when Stripe already has the capability in flight or active.
 * @param {unknown} status Capability status from Stripe.
 * @return {boolean} Whether the capability is active or pending.
 */
export const isSellerCapabilityReady = (status: unknown): boolean => {
  const normalized = capabilityStatus(status);
  return normalized === "active" || normalized === "pending";
};

/**
 * Full-dashboard / Managed Risk / Start accounts reject `transfers` unless
 * `card_payments` is requested in the same call. Always request the pair.
 * @return {SellerCapabilityPair} Paired capability request payload.
 */
export const sellerCapabilityPair = (): SellerCapabilityPair => ({
  card_payments: {requested: true},
  transfers: {requested: true},
});

/**
 * Request the pair together when an existing seller account needs either capability.
 * @param {object|null|undefined} capabilities Existing Stripe account capabilities.
 * @return {SellerCapabilityPair|null} Pair to request, or null when already ready.
 */
export const sellerCapabilitiesToRequest = (capabilities: {
  card_payments?: unknown;
  transfers?: unknown;
} | null | undefined): SellerCapabilityPair | null => {
  if (
    isSellerCapabilityReady(capabilities?.card_payments) &&
    isSellerCapabilityReady(capabilities?.transfers)
  ) {
    return null;
  }
  return sellerCapabilityPair();
};

/**
 * Stripe's Managed Risk pairing error for transfers without card_payments.
 * @param {unknown} message Stripe error message text.
 * @return {boolean} Whether the message is the transfers/card_payments controller error.
 */
export const isStripeTransfersWithoutCardPaymentsError = (
  message: unknown
): boolean => {
  const text = String(message || "").toLowerCase();
  return text.includes("transfers capability") &&
    text.includes("card_payments") &&
    (text.includes("controller") ||
      text.includes("dashboard") ||
      text.includes("full"));
};
