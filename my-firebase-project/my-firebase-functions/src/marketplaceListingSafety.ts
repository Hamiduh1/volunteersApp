/** Count only listings that still use one of the seller's active slots. */
export const marketplaceOpenListingCount = (listings: Array<Record<string, unknown>>): number =>
  listings.filter((listing) => listing.isDeleted !== true &&
    ["AVAILABLE", "ACTIVE", "OPEN"].includes(String(listing.status ?? "AVAILABLE").trim().toUpperCase())).length;
