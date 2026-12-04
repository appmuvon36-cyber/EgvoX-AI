// In-process sliding-window limiter for the auth BFF. It protects sign-in, sign-up, recovery, verification and MFA from
// brute force and abuse per visitor address and per account email. All Supabase Auth calls leave from the web service's own
// address, so Supabase's per-IP limits cannot tell visitors apart; this limiter can. The web service runs as one replica;
// counters reset on restart, which only ever loosens limits briefly (Supabase's own global limits still apply).
const buckets = new Map<string, number[]>();
const MAX_KEYS = 20000;

export type Limit = { key: string; max: number; windowSeconds: number };

/** Records one attempt against every limit. Returns the number of seconds to wait when any limit is exceeded. */
export function hitLimits(limits: Limit[], now = Date.now()): number {
  if (buckets.size > MAX_KEYS) {
    for (const [k, v] of buckets) if (!v.length || v[v.length - 1] < now - 3600_000) buckets.delete(k);
    if (buckets.size > MAX_KEYS) buckets.clear();
  }
  let retry = 0;
  for (const { key, max, windowSeconds } of limits) {
    const since = now - windowSeconds * 1000;
    const hits = (buckets.get(key) || []).filter((t) => t > since);
    if (hits.length >= max) retry = Math.max(retry, Math.ceil((hits[0] + windowSeconds * 1000 - now) / 1000));
    else hits.push(now);
    buckets.set(key, hits);
  }
  return retry;
}

export function resetRateLimits() { buckets.clear(); }
