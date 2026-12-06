type ReceiptData = Record<string, unknown>;

/**
 * Identifies the collection leg of a customer send, not an ordinary deposit.
 * @param {ReceiptData} data Stored payout request.
 * @return {boolean} Whether this is a transfer collection.
 */
export function isDirectMobileMoneyTransferCollection(
  data: ReceiptData
): boolean {
  const intent = data.transferIntent as ReceiptData | undefined;
  const type = String(data.type || "").toUpperCase();
  const funding = String(data.fundingSource || "").toUpperCase();
  const mode = String(intent?.mode || "").toUpperCase();
  return type === "CASH_IN" && funding === "EXTERNAL_MOBILE_MONEY" &&
    ["MM_TO_MM", "APP_USER_MOBILE_MONEY"].includes(mode);
}

/**
 * Projects delivery status without changing either provider request.
 * @param {ReceiptData} collection Customer-facing collection request.
 * @param {ReceiptData | null} delivery Verified sender-owned delivery.
 * @return {ReceiptData} Receipt view retaining the original reviewed details.
 */
export function transferCollectionReceiptView(
  collection: ReceiptData,
  delivery: ReceiptData | null
): ReceiptData {
  if (!isDirectMobileMoneyTransferCollection(collection)) return collection;
  if (!delivery) return {...collection, deliveryProviderStatus: null};
  const status = typeof delivery.status === "string" && delivery.status.trim() ?
    delivery.status : "PENDING_PROVIDER";
  return {...collection, status, deliveryProviderStatus: status};
}

/**
 * Prevents a completed collection from appearing as a delivered payout.
 * @param {ReceiptData} data Receipt view of the stored request.
 * @return {string} Customer-facing status code.
 */
export function transferReceiptStatus(data: ReceiptData): string {
  const status = String(data.status || "PENDING").toUpperCase();
  const success = ["COMPLETED", "SUCCESS", "SUCCESSFUL", "DELIVERED", "PAID"];
  const delivered = success.includes(
    String(data.deliveryProviderStatus || "").toUpperCase()
  );
  const collectionOnly = isDirectMobileMoneyTransferCollection(data) &&
    success.includes(status) && !delivered;
  return collectionOnly ?
    "PROCESSING_PROVIDER" : status;
}
