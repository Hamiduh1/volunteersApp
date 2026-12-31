type Customer = Record<string, unknown>;

const customerIdFrom = (customer: Customer): string => {
  const raw = typeof customer.customerId === "string" ?
    customer.customerId : customer.id;
  const id = typeof raw === "string" ? raw.trim() : "";
  return /^[A-Za-z0-9_-]{1,128}$/.test(id) ? id : "";
};

/**
 * Treat only the documented missing-business-customer response as recoverable.
 * @param {unknown} error Provider error.
 * @return {boolean} Whether Afriex confirmed that the customer is missing.
 */
export const isMissingAfriexBusinessCustomer = (error: unknown): boolean => {
  if (!error || typeof error !== "object") return false;
  const response = (error as {
    response?: {status?: unknown; data?: unknown};
  }).response;
  if (Number(response?.status) !== 404 || !response?.data ||
      typeof response.data !== "object") return false;
  const code = (response.data as Customer).code;
  return typeof code === "string" &&
    code.trim().toUpperCase() === "BUSINESS_CUSTOMER_NOT_FOUND";
};

/**
 * Use the server-owned remittance link, or safely recover it if missing.
 * @param {object} params Stored link and provider/persistence operations.
 * @return {Promise<string>} Customer ID that was verified and persisted.
 */
export const resolveAfriexActivationCustomer = async (params: {
  storedCustomerId: string | null;
  fetchCustomer: (id: string) => Promise<Customer>;
  recoverCustomer: () => Promise<Customer>;
  persistCustomer: (
    customer: Customer, expectedStoredId: string | null
  ) => Promise<void>;
  /**
   * A live customer ID is not enough. The fetched record must belong to
   * this account before a send, collection, or receive route can use it.
   */
  assertCustomer: (customer: Customer) => void;
}): Promise<string> => {
  const storedId = params.storedCustomerId?.trim() || null;
  if (storedId && !/^[A-Za-z0-9_-]{1,128}$/.test(storedId)) {
    throw new Error(
      "The saved customer link is invalid. Please contact support."
    );
  }
  let customer: Customer | null = null;
  if (storedId) {
    try {
      customer = await params.fetchCustomer(storedId);
    } catch (error) {
      if (!isMissingAfriexBusinessCustomer(error)) throw error;
    }
    if (customer && customerIdFrom(customer) !== storedId) {
      throw new Error(
        "The payment partner returned an unexpected customer. " +
        "Please contact support."
      );
    }
    if (customer) params.assertCustomer(customer);
  }
  if (!customer) customer = await params.recoverCustomer();
  const id = customerIdFrom(customer);
  if (!id) {
    throw new Error(
      "The payment partner did not return a valid customer. " +
      "Please contact support."
    );
  }
  params.assertCustomer(customer);
  await params.persistCustomer(customer, storedId);
  return id;
};
