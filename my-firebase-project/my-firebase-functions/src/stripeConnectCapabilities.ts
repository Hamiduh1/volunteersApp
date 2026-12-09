export type SellerCapabilityPair = {
  card_payments: {requested: true};
  transfers: {requested: true};
};

const capabilityStatus = (value: unknown): string => {
  if (typeof value === "string") return value.trim().toLowerCase();
  if (value && typeof value === "object") {
    const status = (value as {status?: unknown}).status;
    if (typeof status === "string") return status.trim().toLowerCase();
  }
  return "";
};

/** True when Stripe already has the capability in flight or active. */
export const isSellerCapabilityReady = (status: unknown): boolean => {
  const normalized = capabilityStatus(status);
  return normalized === "active" || normalized === "pending";
};

/**
 * Full-dashboard / Managed Risk / Start accounts reject `transfers` unless
 * `card_payments` is requested in the same call. Always request the pair.
 */
export const sellerCapabilityPair = (): SellerCapabilityPair => ({
  card_payments: {requested: true},
  transfers: {requested: true},
});

/** Request the pair together when an existing seller account needs either capability. */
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

/** Stripe's exact Managed Risk pairing error for transfers without card_payments. */
export const isStripeTransfersWithoutCardPaymentsError = (message: unknown): boolean => {
  const text = String(message || "").toLowerCase();
  return text.includes("transfers capability") &&
    text.includes("card_payments") &&
    (text.includes("controller") || text.includes("dashboard") || text.includes("full"));
};
