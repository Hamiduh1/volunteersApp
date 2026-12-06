/** Sponsored links must be ordinary HTTPS URLs without embedded credentials. */
export const isSafeSponsoredAdTarget = (target: string): boolean => {
  if (!target) return true;
  try {
    const parsed = new URL(target);
    return parsed.protocol === "https:" && !!parsed.hostname && !parsed.username && !parsed.password;
  } catch {
    return false;
  }
};

/** Both legacy and bulletin media fields count towards the same limit. */
export const sponsoredAdMediaWithinLimit = (urls: string[], mediaUrls: string[], limit = 8): boolean =>
  new Set([...urls, ...mediaUrls]).size <= limit;
