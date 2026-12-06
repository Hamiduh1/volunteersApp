type Customer = Record<string, unknown>;

const stringValue = (value: unknown): string =>
  typeof value === "string" ? value.trim() : "";

const normalizedName = (value: unknown): string =>
  stringValue(value).normalize("NFKC").replace(/\s+/g, " ").toLowerCase();

const phoneDigits = (value: unknown): string =>
  stringValue(value).replace(/[^0-9]/g, "");

/**
 * Compare phones by digits, allowing national vs E.164 drift
 * (e.g. 5551234567 vs 15551234567) when one is a suffix of the other.
 * @param {unknown} left First phone value.
 * @param {unknown} right Second phone value.
 * @return {boolean} Whether the phones refer to the same number.
 */
export const afriexPhonesMatch = (
  left: unknown,
  right: unknown,
): boolean => {
  const a = phoneDigits(left);
  const b = phoneDigits(right);
  if (!a || !b || a.length < 8 || b.length < 8) return false;
  if (a === b) return true;
  const [longer, shorter] = a.length >= b.length ? [a, b] : [b, a];
  return longer.endsWith(shorter);
};

export type AfriexDuplicateConflictCode =
  | "EMAIL_ALREADY_EXISTS"
  | "PHONE_NUMBER_ALREADY_EXISTS";

export type AfriexDuplicateConflict = {
  customerId: string;
  code: AfriexDuplicateConflictCode;
};

/** Raised when provider details do not match the signed-in account. */
export class AfriexCustomerIdentityMismatchError extends Error {
  /** Creates a customer-safe identity mismatch error. */
  constructor() {
    super("The customer profile could not be matched to this account.");
    this.name = "AfriexCustomerIdentityMismatchError";
  }
}

/**
 * Verify provider details before attaching a customer ID to an app account.
 * Phone comparison uses digits so Afriex E.164 normalization cannot false-fail.
 * On conflict reuse, country may differ because Afriex keeps the stored country
 * when reactivating a deleted customer by email
 * (https://docs.afriex.com/api-reference/endpoint/customers/create).
 * @param {object} customer Customer returned by Afriex.
 * @param {object} expected Expected account identity.
 * @param {object} options Match options.
 * @return {boolean} Whether identity fields match for linking.
 */
export const matchesAfriexUserCustomer = (
  customer: Customer,
  expected: {
    fullName: string; email: string; phone: string; countryCode: string;
    customerId?: string;
  },
  options: {
    allowCountryMismatch?: boolean;
    conflictCode?: AfriexDuplicateConflictCode;
  } = {},
): boolean => {
  const id = stringValue(customer.customerId) || stringValue(customer.id);
  if (!/^[A-Za-z0-9_-]{1,128}$/.test(id)) return false;
  if (expected.customerId && id !== expected.customerId) return false;

  const expectedEmail = stringValue(expected.email).toLowerCase();
  const customerEmail = stringValue(customer.email).toLowerCase();
  const expectedName = normalizedName(expected.fullName);
  if (!expectedEmail || !expectedName) return false;

  // Documented create conflicts are keyed by one unique field. Require that
  // field; allow the other identity fields to drift (member changed phone,
  // Afriex kept prior country, display name differs).
  if (options.conflictCode === "EMAIL_ALREADY_EXISTS") {
    return customerEmail === expectedEmail;
  }
  if (options.conflictCode === "PHONE_NUMBER_ALREADY_EXISTS") {
    return afriexPhonesMatch(expected.phone, customer.phone ||
      customer.phoneNumber);
  }

  if (customerEmail !== expectedEmail) return false;
  if (!afriexPhonesMatch(
    expected.phone,
    customer.phone || customer.phoneNumber,
  )) {
    return false;
  }

  const customerName = normalizedName(
    customer.name || customer.fullName,
  );
  // Conflict-style reuse / reactivation: email+phone already matched.
  if (options.allowCountryMismatch) {
    return true;
  }
  if (!customerName || expectedName !== customerName) {
    return false;
  }
  const expectedCountry = stringValue(expected.countryCode)
    .toUpperCase();
  const customerCountry = stringValue(
    customer.countryCode || customer.country,
  ).toUpperCase();
  return /^[A-Z]{2}$/.test(expectedCountry) &&
    customerCountry === expectedCountry;
};

/**
 * Extract conflict code + ID from documented duplicate email/phone conflicts.
 * Accepts HTTP 409, and 400 when Afriex returns the same conflict codes.
 * @param {unknown} error Afriex response error.
 * @return {object | null} Conflict details, if available.
 */
export const duplicateAfriexUserCustomerConflict = (
  error: unknown
): AfriexDuplicateConflict | null => {
  if (!error || typeof error !== "object") return null;
  const response = (error as {
    response?: {status?: unknown; data?: unknown};
  }).response;
  const status = Number(response?.status);
  if (![400, 409].includes(status) || !response?.data ||
    typeof response.data !== "object") return null;
  const body = response.data as Customer;
  const code = stringValue(body.code).toUpperCase();
  if (code !== "EMAIL_ALREADY_EXISTS" &&
    code !== "PHONE_NUMBER_ALREADY_EXISTS") {
    return null;
  }
  const details = body.details && typeof body.details === "object" ?
    body.details as Customer : {};
  const data = details.data && typeof details.data === "object" ?
    details.data as Customer : {};
  const id = stringValue(data.customerId) || stringValue(details.customerId);
  if (!/^[A-Za-z0-9_-]{1,128}$/.test(id)) return null;
  return {customerId: id, code};
};

/**
 * Extract IDs only from documented duplicate email/phone conflicts.
 * @param {unknown} error Afriex response error.
 * @return {string | null} Valid existing customer ID, if available.
 */
export const duplicateAfriexUserCustomerId = (
  error: unknown
): string | null => duplicateAfriexUserCustomerConflict(error)?.customerId ||
  null;

/**
 * Create or safely reuse an existing customer without exposing KYC details.
 * Fresh creates accept Afriex-normalized fields when email + phone digits
 * match. Conflict reuse keys off the conflicting field (email or phone).
 * @param {object} params Provider operations and account identity.
 * @return {Promise<object>} Matched customer and whether it was reused.
 */
export const createOrMatchAfriexUserCustomer = async (params: {
  expected: {
    fullName: string; email: string; phone: string; countryCode: string;
  };
  create: () => Promise<Customer>;
  fetchExisting: (id: string) => Promise<Customer>;
}): Promise<{customer: Customer; reused: boolean}> => {
  let customer: Customer;
  let conflict: AfriexDuplicateConflict | null = null;
  try {
    customer = await params.create();
  } catch (error) {
    conflict = duplicateAfriexUserCustomerConflict(error);
    if (!conflict) throw error;
    customer = await params.fetchExisting(conflict.customerId);
  }
  // Afriex may reactivate a deleted customer on a successful POST and keep the
  // prior countryCode; conflict reuse (409/400) has the same behavior.
  const matched = matchesAfriexUserCustomer(
    customer,
    {
      ...params.expected,
      customerId: conflict?.customerId || undefined,
    },
    {
      allowCountryMismatch: true,
      conflictCode: conflict?.code,
    },
  );
  if (!matched) throw new AfriexCustomerIdentityMismatchError();
  return {customer, reused: !!conflict};
};

/**
 * Confirm the successful response contains the requested BVN evidence.
 * @param {object} customer Provider response data.
 * @param {string} bvn Submitted BVN, never logged or persisted here.
 * @return {boolean} Whether the returned document matches.
 */
export const hasMatchingAfriexBvn = (
  customer: Customer, bvn: string
): boolean => {
  const meta = customer.meta && typeof customer.meta === "object" ?
    customer.meta as Customer : {};
  const kyc = meta.kyc && typeof meta.kyc === "object" ?
    meta.kyc as Customer : {};
  const data = kyc.data && typeof kyc.data === "object" ?
    kyc.data as Customer : {};
  return /^\d{11}$/.test(bvn) && stringValue(data.BVN) === bvn;
};
