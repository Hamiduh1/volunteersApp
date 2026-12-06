/** A former partner retains first claim until the three-day hold expires. */
export const blindDateHoldBlocksPartner = (
  formerPartnerId: string | undefined,
  partnerId: string,
  releasedAtMs: number | undefined,
  nowMs: number
): boolean => {
  if (!formerPartnerId || formerPartnerId === partnerId) return false;
  if (releasedAtMs === undefined || !Number.isFinite(releasedAtMs)) return true;
  return nowMs < releasedAtMs + 3 * 24 * 60 * 60 * 1000;
};
