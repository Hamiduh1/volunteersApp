/** A second payment rail must wait until the Stripe outcome is final. */
export const isPendingStripeCommerceStatus = (value: unknown): boolean =>
  ["CHECKOUT_CREATING", "CHECKOUT_READY", "PENDING_CHECKOUT", "PAYMENT_PROCESSING", "RECONCILIATION_REQUIRED"]
    .includes(String(value || "").trim().toUpperCase());
