// Phase 20: open-redirect guard. Only same-site absolute paths are accepted as post-login or post-action destinations.
// Rejects protocol-relative ("//host"), backslash variants ("/\\host", which browsers normalise to "//host"), encoded
// slashes/backslashes, control characters and anything that is not a path.
export function safeInternalPath(value: string | null | undefined, fallback: string): string {
  if (!value || typeof value !== 'string' || value.length > 512) return fallback;
  if (!value.startsWith('/') || value.startsWith('//')) return fallback;
  if (/[\\\u0000-\u001f\u007f]/.test(value)) return fallback;
  let decoded = value;
  try { decoded = decodeURIComponent(value); } catch { return fallback; }
  if (decoded.startsWith('//') || /[\\\u0000-\u001f\u007f]/.test(decoded)) return fallback;
  try {
    const u = new URL(value, 'https://egvox.invalid');
    if (u.origin !== 'https://egvox.invalid') return fallback;
    return u.pathname + u.search + u.hash;
  } catch { return fallback; }
}
