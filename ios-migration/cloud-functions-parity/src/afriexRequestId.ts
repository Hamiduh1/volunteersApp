/**
 * Extract a safe opaque request ID without logging provider response bodies.
 * @param {unknown} error Axios error, if a response was received.
 * @return {string | null} Request ID when valid, otherwise null.
 */
export const afriexRequestIdFromError = (error: unknown): string | null => {
  if (!error || typeof error !== "object") return null;
  const response = (error as {response?: unknown}).response;
  if (!response || typeof response !== "object") return null;
  const headers = (response as {headers?: unknown}).headers;
  if (!headers || typeof headers !== "object") return null;
  const values = headers as Record<string, unknown>;
  let candidate = values["x-request-id"] || values["X-Request-Id"] ||
    values["X-Request-ID"];
  if (!candidate && typeof values["get"] === "function") {
    try {
      candidate = (values["get"] as (name: string) => unknown)
        .call(headers, "x-request-id");
    } catch {
      return null;
    }
  }
  if (typeof candidate !== "string") return null;
  const id = candidate.trim();
  return /^[A-Za-z0-9._:-]{1,128}$/.test(id) ? id : null;
};
