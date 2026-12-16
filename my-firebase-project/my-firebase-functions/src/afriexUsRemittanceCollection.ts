/**
 * Preparation for a future Afriex-funded US remittance flow.
 * This module is deliberately not connected to checkout or payout execution.
 * A payment provider event alone does not establish payout-wallet funding.
 */

export type AfriexUsCollectionChannel = "CARD" | "VIRTUAL_BANK_ACCOUNT";

export interface AfriexUsCollectionIntent {
  senderCountry: string;
  fundingCurrency: string;
  destinationRoute: string;
  channel: string;
  merchantReference: string;
  amountMinor: number;
}

/** Restrict the future entry point to a US USD mobile-money remittance. */
export const validateAfriexUsCollectionIntent = (intent: AfriexUsCollectionIntent): boolean => {
  const reference = intent.merchantReference.trim();
  return intent.senderCountry.trim().toUpperCase() === "US" &&
    intent.fundingCurrency.trim().toUpperCase() === "USD" &&
    intent.destinationRoute.trim().toUpperCase() === "MOBILE_MONEY" &&
    ["CARD", "VIRTUAL_BANK_ACCOUNT"].includes(intent.channel.trim().toUpperCase()) &&
    reference.length > 0 &&
    Number.isSafeInteger(intent.amountMinor) && intent.amountMinor >= 100;
};

/**
 * Documentary input for a future reconciliation implementation. Callers must
 * derive evidence from authenticated provider APIs and durable server records,
 * never from a client redirect or untrusted webhook body.
 */
export interface AfriexUsCollectionEvidence {
  authenticated: boolean;
  merchantReference: string;
  currency: string;
  amountMinor: number;
  providerTransactionId: string;
  collectionSettled: boolean;
  fundsAvailableForPayout: boolean;
}

/**
 * Evidence matching is necessary but not sufficient to start a payout: the
 * production handoff, FX policy, idempotency, and refunds remain unimplemented.
 */
export const matchesAfriexUsCollectionEvidence = (
  intent: AfriexUsCollectionIntent,
  evidence: AfriexUsCollectionEvidence
): boolean => validateAfriexUsCollectionIntent(intent) &&
  evidence.authenticated === true &&
  evidence.merchantReference === intent.merchantReference &&
  evidence.currency.trim().toUpperCase() === "USD" &&
  evidence.amountMinor === intent.amountMinor &&
  evidence.providerTransactionId.trim().length > 0 &&
  evidence.collectionSettled === true &&
  evidence.fundsAvailableForPayout === true;

/** Isolated simulation only. These states never authorize a real payout. */
export type SandboxRemittanceState = "COLLECTION_PENDING" | "PAYOUT_IN_PROGRESS" |
  "COMPLETED" | "COLLECTION_FAILED" | "PAYOUT_FAILED";
export type SandboxRemittanceAction = "COLLECTION_SUCCEEDS" | "COLLECTION_FAILS" |
  "PAYOUT_SUCCEEDS" | "PAYOUT_FAILS";

export const nextSandboxRemittanceState = (
  state: SandboxRemittanceState,
  action: SandboxRemittanceAction
): SandboxRemittanceState | null => {
  if (state === "COLLECTION_PENDING" && action === "COLLECTION_SUCCEEDS") return "PAYOUT_IN_PROGRESS";
  if (state === "COLLECTION_PENDING" && action === "COLLECTION_FAILS") return "COLLECTION_FAILED";
  if (state === "PAYOUT_IN_PROGRESS" && action === "PAYOUT_SUCCEEDS") return "COMPLETED";
  if (state === "PAYOUT_IN_PROGRESS" && action === "PAYOUT_FAILS") return "PAYOUT_FAILED";
  return null;
};
