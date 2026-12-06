/** Customer-facing state must describe delivery, not a completed funding step. */
export const transferReceiptStatusLabel = (raw: string): string => {
  const status = raw.trim().toUpperCase();
  if (status === "RETURNED") return "Returned";
  if (status === "REFUNDED" || status === "REVERSED") return "Refunded";
  if (status.includes("RECONCILIATION_REQUIRED")) return "Needs support";
  if (status.includes("FAIL") || status.includes("CANCEL") || status.includes("DECLINE")) return "Failed";
  if (["COMPLETED", "SUCCESS", "SUCCEEDED", "DELIVERED"].includes(status)) return "Delivered";
  if (status.includes("PROCESSING") || status.includes("IN_PROGRESS") || status.includes("FUNDING_COMPLETED")) return "In progress";
  if (status.includes("PENDING")) return "Pending";
  return status;
};
