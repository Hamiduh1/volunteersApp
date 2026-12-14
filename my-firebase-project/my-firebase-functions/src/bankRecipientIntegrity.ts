/* eslint-disable max-len */
import {createHash} from "crypto";

/**
 * Bind a quote to all payout-relevant fields, without storing the account in the quote.
 * @param {string} quoteId Quote document id.
 * @param {string} route Delivery route bound into the fingerprint.
 * @param {Record<string, unknown>} recipient Recipient fields used for payout.
 * @return {string} SHA-256 hex fingerprint.
 */
export const bankRecipientQuoteFingerprint = (
  quoteId: string,
  route: string,
  recipient: Record<string, unknown>
): string => {
  const fields = [
    "id", "name", "country", "accountNumber", "mobileNumber", "bankCode", "bankName",
    "network", "swiftCode", "routingCode", "recipientEmail", "recipientAddress",
    "bankAddress", "correspondentBankName", "correspondentBankAccountNumber",
  ];
  return createHash("sha256")
    .update(JSON.stringify([
      quoteId,
      route,
      ...fields.map((key) => String(recipient[key] || "").trim()),
    ]))
    .digest("hex");
};

/**
 * Bind a quote to funding-method identity fields used at charge/collection time.
 * @param {string} quoteId Quote document id.
 * @param {string} type Funding source type.
 * @param {Record<string, unknown>} method Funding method document fields.
 * @return {string} SHA-256 hex fingerprint.
 */
export const fundingMethodQuoteFingerprint = (
  quoteId: string,
  type: string,
  method: Record<string, unknown>
): string => {
  const fields = [
    "chargePaymentMethodId", "stripePaymentMethodId", "chargeCustomerId",
    "chargeSourceId", "achMandateId", "phoneNumber", "network", "institutionCode",
    "country",
  ];
  return createHash("sha256")
    .update(JSON.stringify([
      quoteId,
      type,
      ...fields.map((key) => String(method[key] || "").trim()),
    ]))
    .digest("hex");
};

/**
 * Confirm an ACH SetupIntent belongs to the expected user/customer/method flow.
 * @param {object} params Observed and expected ACH ownership values.
 * @return {boolean} Whether the SetupIntent is owned by this wallet flow.
 */
export const isOwnedAchSetup = (params: {
  actualCustomer: string | null | undefined;
  expectedCustomer: string;
  actualMethod: string | null | undefined;
  expectedMethod: string;
  actualUser: string | null | undefined;
  expectedUser: string;
  flow: string | null | undefined;
}): boolean => Boolean(
  params.actualCustomer &&
  params.actualMethod &&
  params.actualUser &&
  params.actualCustomer === params.expectedCustomer &&
  params.actualMethod === params.expectedMethod &&
  params.actualUser === params.expectedUser &&
  params.flow === "wallet_us_bank_link"
);

/**
 * Validate a 9-digit ABA routing number checksum.
 * @param {string} value Candidate ABA routing number.
 * @return {boolean} Whether the routing number passes checksum validation.
 */
export const isValidAbaRouting = (value: string): boolean => {
  if (!/^\d{9}$/.test(value)) return false;
  const d = [...value].map(Number);
  return (3 * (d[0] + d[3] + d[6]) + 7 * (d[1] + d[4] + d[7]) + d[2] + d[5] + d[8]) % 10 === 0 &&
    value !== "000000000";
};

/**
 * Validate a value that is explicitly formatted as an IBAN.
 * @param {string} value Candidate IBAN string.
 * @return {boolean} Whether the IBAN checksum is valid.
 */
export const isValidIban = (value: string): boolean => {
  const iban = value.replace(/\s/g, "").toUpperCase();
  if (!/^[A-Z]{2}\d{2}[A-Z0-9]{11,30}$/.test(iban)) return false;
  const expanded = (iban.slice(4) + iban.slice(0, 4))
    .replace(/[A-Z]/g, (c) => String(c.charCodeAt(0) - 55));
  let remainder = 0;
  for (const digit of expanded) remainder = (remainder * 10 + Number(digit)) % 97;
  return remainder === 1;
};
