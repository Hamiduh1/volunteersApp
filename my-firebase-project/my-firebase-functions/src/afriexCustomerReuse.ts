type CustomerData = Record<string, unknown>;

const text = (value: unknown): string =>
  typeof value === "string" ? value.trim() : "";

const normalizePhone = (value: unknown): string =>
  text(value).replace(/[^0-9]/g, "");

const normalizeName = (value: unknown): string =>
  text(value).normalize("NFKC").replace(/\s+/g, " ").toLowerCase();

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
    const expectedCountry = text(params.expectedCountry).toUpperCase();
    const existingCountry = text(existing.countryCode || existing.country)
      .toUpperCase();
    if (!expectedPhone || !expectedName || !expectedCountry ||
      returnedId !== customerId || existingPhone !== expectedPhone ||
      existingName !== expectedName || existingCountry !== expectedCountry) {
      throw new Error(
        "The existing Afriex customer could not be verified " +
          "against the recipient."
      );
    }
    return customerId;
  }
};
