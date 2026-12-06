/** Request the pair together when an existing seller account needs either capability. */
export const sellerCapabilitiesToRequest = (capabilities: {
  card_payments?: string | null;
  transfers?: string | null;
} | null | undefined): {card_payments: {requested: true}; transfers: {requested: true}} | null => {
  const ready = (status: string | null | undefined): boolean => status === "active" || status === "pending";
  if (ready(capabilities?.card_payments) && ready(capabilities?.transfers)) return null;
  return {card_payments: {requested: true}, transfers: {requested: true}};
};
