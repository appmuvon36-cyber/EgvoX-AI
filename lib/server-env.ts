// Server-only runtime configuration for the Next.js BFF. Values are read at request time (bracket access with a
// variable key prevents build-time inlining), so deployments configure them as runtime environment variables and no
// value is baked into the client bundle or the repository.
import type { NextRequest } from 'next/server';

function read(...names: string[]): string | undefined {
  for (const name of names) {
    const value = process.env[name];
    if (value && value.trim()) return value.trim();
  }
  return undefined;
}

export function supabaseAuthConfig(): { url: string; key: string } {
  const url = read('SUPABASE_URL', 'NEXT_PUBLIC_SUPABASE_URL');
  const key = read('SUPABASE_ANON_KEY', 'SUPABASE_PUBLISHABLE_KEY', 'NEXT_PUBLIC_SUPABASE_ANON_KEY');
  if (!url || !key) throw new Error('Supabase public URL/key are not configured');
  return { url: url.replace(/\/$/, ''), key };
}

export function apiBaseUrl(): string | undefined {
  return read('EGVOX_API_URL')?.replace(/\/$/, '');
}

function normalize(origin: string): string | null {
  try { const u = new URL(origin); return `${u.protocol}//${u.host}`; } catch { return null; }
}

/** Configured public origins (APP_ORIGINS comma list and the canonical site URL). */
function configuredOrigins(): string[] {
  const list = [read('PUBLIC_SITE_URL', 'NEXT_PUBLIC_SITE_URL'), ...(read('APP_ORIGINS')?.split(',') ?? [])];
  return list.filter((x): x is string => Boolean(x)).map((x) => normalize(x.trim())).filter((x): x is string => Boolean(x));
}

/**
 * The origin the browser used. Behind a TLS-terminating proxy (Railway) `request.nextUrl.origin` can be the internal
 * listener (http://localhost:PORT), so it is derived from the Host header (not settable by browser scripts) and the
 * proxy's forwarded protocol.
 */
export function requestOrigin(request: NextRequest): string {
  const host = request.headers.get('host') || request.nextUrl.host;
  const forwarded = request.headers.get('x-forwarded-proto')?.split(',')[0]?.trim();
  const proto = forwarded === 'https' || forwarded === 'http' ? forwarded : request.nextUrl.protocol.replace(':', '');
  return `${proto}://${host}`;
}

export function isAllowedOrigin(request: NextRequest, origin: string | null): boolean {
  if (!origin) return false;
  const normalized = normalize(origin);
  if (!normalized) return false;
  return normalized === requestOrigin(request) || configuredOrigins().includes(normalized);
}

/** Canonical public origin used in e-mail redirect links (must be in the Supabase Auth redirect allowlist). */
export function siteOrigin(request: NextRequest): string {
  return configuredOrigins()[0] || requestOrigin(request);
}

/** Hostname that serves the internal Super Admin / Data Operations consoles (e.g. adm.egvox.com). Unset = single host. */
export function adminHost(): string | undefined {
  const raw = read('ADMIN_HOST');
  if (!raw) return undefined;
  try { return new URL(raw.includes('://') ? raw : 'https://' + raw).host.toLowerCase(); } catch { return undefined; }
}

/** True on the dedicated internal console service (egvox-admin): every host is treated as the internal host. */
export function internalConsoleOnly(): boolean {
  return read('INTERNAL_CONSOLE_ONLY') === 'true';
}

/** Canonical public site origin (e.g. https://egvox.com) for redirects away from the internal host. */
export function publicSiteOrigin(): string | undefined {
  return configuredOrigins()[0];
}
