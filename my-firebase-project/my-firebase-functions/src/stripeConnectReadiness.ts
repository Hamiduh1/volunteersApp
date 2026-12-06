/**
 * Returns whether Stripe permits destination transfers to this account.
 * @param {object|null|undefined} capabilities Stripe capability statuses.
 * @return {boolean} Whether transfers or legacy payments are active.
 */
export function hasActiveStripeTransferCapability(capabilities: {
  transfers?: string | null;
  legacy_payments?: string | null;
  card_payments?: string | null;
} | null | undefined): boolean {
  if (capabilities?.legacy_payments === "active") return true;
  return capabilities?.transfers === "active" &&
    (!capabilities.card_payments || capabilities.card_payments === "active");
}
