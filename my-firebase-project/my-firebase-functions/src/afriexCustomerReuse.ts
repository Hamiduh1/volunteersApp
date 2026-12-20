type CustomerData = Record<string, unknown>;

const text = (value: unknown): string =>
  typeof value === "string" ? value.trim() : "";

const normalizePhone = (value: unknown): string =>
  text(value).replace(/[^0-9]/g, "");

const normalizeName = (value: unknown): string =>
  text(value).normalize("NFKC").replace(/\s+/g, " ").toLowerCase();

const PAYOUT_CUSTOMER_COUNTRY: Record<string, string> = {
  "BENIN": "BJ",
  "BOTSWANA": "BW",
  "CAMEROON": "CM",
  "COTE D'IVOIRE": "CI",
  "CÔTE D'IVOIRE": "CI",
  "ETHIOPIA": "ET",
  "GAMBIA": "GM",
  "GHANA": "GH",
  "GUINEA": "GN",
  "KENYA": "KE",
  "MADAGASCAR": "MG",
  "MALAWI": "MW",
  "MOZAMBIQUE": "MZ",
  "NIGERIA": "NG",
  "REPUBLIC OF THE CONGO": "CG",
  "CONGO": "CG",
  "RWANDA": "RW",
  "SENEGAL": "SN",
  "SIERRA LEONE": "SL",
  "TANZANIA": "TZ",
  "UGANDA": "UG",
  "ZAMBIA": "ZM",
  "UNITED STATES": "US",
};

const payoutCustomerCountry = (value: unknown): string => {
  const raw = text(value).toUpperCase();
  if (/^[A-Z]{2}$/.test(raw)) return raw;
  return PAYOUT_CUSTOMER_COUNTRY[raw] || raw;
};

/**
 * Reads an existing ID only from the documented duplicate-phone response.
 * @param {unknown} error Provider error.
 * @return {string|null} Valid customer ID, if present.
 */
export const duplicatePhoneCustomerId = (error: unknown): string | null => {
  if (!error || typeof error !== "object") return null;
  const response = (error as {
    response?: {status?: unknown; data?: unknown};
  }).response;
  if (!response || ![400, 409].includes(Number(response.status)) ||
    !response.data || typeof response.data !== "object") return null;
  const body = response.data as CustomerData;
  if (text(body.code).toUpperCase() !== "PHONE_NUMBER_ALREADY_EXISTS") {
    return null;
  }
  const details = body.details && typeof body.details === "object" ?
    body.details as CustomerData : {};
  const data = details.data && typeof details.data === "object" ?
    details.data as CustomerData : {};
  const id = text(data.customerId) || text(details.customerId);
  return /^[A-Za-z0-9_-]{1,128}$/.test(id) ? id : null;
};

/**
 * Creates a payout customer or verifies the identity behind a phone conflict.
 * @param {object} params Provider operations and expected recipient identity.
 * @return {Promise<string>} The created or identity-verified customer ID.
 */
export const resolveAfriexPayoutCustomer = async (params: {
  create: () => Promise<CustomerData>;
  fetchExisting: (customerId: string) => Promise<CustomerData>;
  expectedName: string;
  expectedPhone: string;
  expectedCountry: string;
  /**
   * Nigeria and Ghana can confirm the account name. Other mobile-money
   * corridors cannot, so a collection reuses the phone's existing customer
   * when the phone and country match.
   */
  requireNameMatch?: boolean;
}): Promise<string> => {
  try {
    const customer = await params.create();
    const id = text(customer.customerId) || text(customer.id);
    if (!id) {
      throw new Error("Afriex customer creation did not return customerId.");
    }
    return id;
  } catch (error) {
    const customerId = duplicatePhoneCustomerId(error);
    if (!customerId) throw error;
    const existing = await params.fetchExisting(customerId);
    const returnedId = text(existing.customerId) || text(existing.id);
    const expectedPhone = normalizePhone(params.expectedPhone);
    const existingPhone = normalizePhone(
      existing.phone || existing.phoneNumber
    );
    const expectedName = normalizeName(params.expectedName);
    const existingName = normalizeName(existing.fullName || existing.name);
    const expectedCountry = payoutCustomerCountry(params.expectedCountry);
    const existingCountry = payoutCustomerCountry(
      existing.countryCode || existing.country
    );
    const nameMatches = params.requireNameMatch === false ||
      existingName === expectedName;
    if (!expectedPhone || !expectedName || !expectedCountry ||
      returnedId !== customerId || existingPhone !== expectedPhone ||
      !nameMatches || existingCountry !== expectedCountry) {
      throw new Error(
        "The existing customer for this mobile money phone could not " +
        "be matched. No money was taken."
      );
    }
    return customerId;
  }
};
