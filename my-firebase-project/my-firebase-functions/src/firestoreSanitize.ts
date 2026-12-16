/**
 * Firestore rejects `undefined`. Drop those keys while leaving null, dates,
 * timestamps, and other non-plain objects unchanged.
 * @param {T} value Value that may contain undefined fields.
 * @return {T} A copy that is safe to write to Firestore.
 */
export const omitUndefinedDeep = <T>(value: T): T => {
  if (value === undefined || value === null || typeof value !== "object") {
    return value;
  }
  if (Array.isArray(value)) {
    return value
      .map((item) => omitUndefinedDeep(item))
      .filter((item) => item !== undefined) as T;
  }
  const proto = Object.getPrototypeOf(value);
  if (proto !== Object.prototype && proto !== null) {
    return value;
  }
  const result: Record<string, unknown> = {};
  for (const [key, entry] of Object.entries(value as Record<string, unknown>)) {
    if (entry !== undefined) {
      result[key] = omitUndefinedDeep(entry);
    }
  }
  return result as T;
};
