/** True when a source timestamp is strictly newer than its sync baseline. */
export function timestampChanged(
  current: string | Date | null | undefined,
  baseline: string | Date | null | undefined,
): boolean {
  if (current == null) return false;
  const currentMs = current instanceof Date ? current.getTime() : Date.parse(current);
  if (!Number.isFinite(currentMs)) return false;
  if (baseline == null) return true;
  const baselineMs = baseline instanceof Date ? baseline.getTime() : Date.parse(baseline);
  if (!Number.isFinite(baselineMs)) return true;
  return currentMs > baselineMs;
}
