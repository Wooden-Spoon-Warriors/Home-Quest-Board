// Compare source timestamps without a tolerance window. The database trigger
// aligns updated_at with google_synced_at for sync-originated writes, so any
// strictly later timestamp represents a real subsequent change.
export function hasTimestampChanged(candidate: string | null | undefined, baseline: string | null | undefined): boolean {
  if (!candidate) return false;
  const candidateMs = Date.parse(candidate);
  if (!Number.isFinite(candidateMs)) return false;
  const baselineMs = baseline ? Date.parse(baseline) : 0;
  return candidateMs > (Number.isFinite(baselineMs) ? baselineMs : 0);
}
