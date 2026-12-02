import { NextRequest, NextResponse } from 'next/server';
import { adminHost, apiBaseUrl, internalConsoleOnly, publicSiteOrigin, supabaseAuthConfig } from '@/lib/server-env';

const ACCESS = 'egvox_access';
const REFRESH = 'egvox_refresh';
const CSRF = 'egvox_csrf';
const MEMBER_ROLES = new Set([
  'freelancer_contributor','freelancer_annotator','freelancer_qa_specialist',
  'vendor_owner','vendor_admin','vendor_project_manager','enterprise_owner','enterprise_member',
]);
const OPS_ROLES = new Set(['platform_sales_partnership','platform_project_manager','data_operations','qa_reviewer','finance_operator','trust_safety','compliance_officer']);

function redirect(request: NextRequest, path: string, source?: NextResponse) {
  const url = new URL(path, request.url);
  const response = NextResponse.redirect(url);
  if (source) for (const cookie of source.cookies.getAll()) response.cookies.set(cookie);
  return response;
}
function clearSession(response: NextResponse) {
  for (const name of [ACCESS, REFRESH, CSRF]) response.cookies.set(name, '', {
    httpOnly: name !== CSRF, secure: process.env.NODE_ENV === 'production',
    sameSite: 'lax', path: '/', maxAge: 0,
  });
}

const LOCALE_COOKIE = 'egvox_locale';
const PROTECTED = ['/workspace', '/admin', '/ops', '/account', '/onboarding', '/billing', '/earnings', '/annotation'];

// ADR-0003: English at the root, Bahasa Indonesia under /id. /id/* is rewritten to the same page with ?locale=id so
// server metadata and client state agree; an Indonesian cookie keeps unprefixed page links in Indonesian.
function localeResponse(request: NextRequest, isId: boolean, path: string) {
  // x-egvox-locale lets the root layout render the correct <html lang> (never trusted for anything but that).
  const headers = new Headers(request.headers);
  headers.set('x-egvox-locale', isId ? 'id' : 'en');
  if (!isId) return NextResponse.next({ request: { headers } });
  const target = request.nextUrl.clone();
  target.pathname = path;
  target.searchParams.set('locale', 'id');
  const response = NextResponse.rewrite(target, { request: { headers } });
  response.cookies.set(LOCALE_COOKIE, 'id', { sameSite: 'lax', path: '/', maxAge: 60 * 60 * 24 * 365 });
  return response;
}

// Internal consoles live on their own host (ADMIN_HOST, e.g. adm.egvox.com). The public site never serves /admin or /ops,
// and the internal host serves only the consoles plus the sign-in and account security pages they need.
const INTERNAL_PREFIXES = ['/admin', '/ops'];
const INTERNAL_HOST_PAGES = ['/login', '/forgot-password', '/account/security', '/verify-email'];
const startsWithAny = (path: string, prefixes: string[]) => prefixes.some((p) => path === p || path.startsWith(p + '/'));
const isInternalHost = (request: NextRequest) => {
  if (internalConsoleOnly()) return true;
  const internal = adminHost();
  return Boolean(internal) && (request.headers.get('host') || request.nextUrl.host).toLowerCase() === internal;
};
function hostRouting(request: NextRequest, path: string, prefix: string): NextResponse | null {
  const internal = adminHost();
  const onInternal = isInternalHost(request);
  if (!internal && !onInternal) return null;
  const search = request.nextUrl.search;
  if (!onInternal) {
    if (startsWithAny(path, INTERNAL_PREFIXES)) return NextResponse.redirect(new URL(prefix + path + search, 'https://' + internal));
    return null;
  }
  if (path === '/') return NextResponse.redirect(new URL(prefix + '/admin', request.url));
  if (startsWithAny(path, INTERNAL_PREFIXES) || startsWithAny(path, INTERNAL_HOST_PAGES)) return null;
  const site = publicSiteOrigin();
  return NextResponse.redirect(site ? new URL(prefix + path + search, site) : new URL(prefix + '/admin', request.url));
}
const noIndexOnInternal = (request: NextRequest, response: NextResponse) => {
  if (isInternalHost(request)) response.headers.set('X-Robots-Tag', 'noindex, nofollow');
  return response;
};

export async function middleware(request: NextRequest) {
  const response = await route(request);
  return noIndexOnInternal(request, response);
}

async function route(request: NextRequest): Promise<NextResponse> {
  // Canonical host: www.<domain> permanently redirects to the apex (egvox.com) with path and query preserved.
  const host = (request.headers.get('host') || request.nextUrl.host).toLowerCase();
  if (host.startsWith('www.')) {
    const target = new URL(request.nextUrl.pathname + request.nextUrl.search, 'https://' + host.slice(4));
    return NextResponse.redirect(target, 308);
  }
  const rawPath = request.nextUrl.pathname;
  const isId = rawPath === '/id' || rawPath.startsWith('/id/');
  const path = isId ? (rawPath.slice(3) || '/') : rawPath;
  const routed = hostRouting(request, path, isId ? '/id' : '');
  if (routed) return routed;
  const legacy = request.nextUrl.searchParams.get('locale');
  if (!isId && (legacy === 'id' || (!legacy && request.cookies.get(LOCALE_COOKIE)?.value === 'id' && request.method === 'GET'))) {
    const target = request.nextUrl.clone();
    target.pathname = path === '/' ? '/id' : '/id' + path;
    target.searchParams.delete('locale');
    return NextResponse.redirect(target);
  }
  if (!isId && legacy === 'en') {
    const target = request.nextUrl.clone();
    target.searchParams.delete('locale');
    const response = NextResponse.redirect(target);
    response.cookies.set(LOCALE_COOKIE, 'en', { sameSite: 'lax', path: '/', maxAge: 60 * 60 * 24 * 365 });
    return response;
  }
  if (!PROTECTED.some((prefix) => path === prefix || path.startsWith(prefix + '/'))) return localeResponse(request, isId, path);
  const prefix = isId ? '/id' : '';
  const search = new URLSearchParams(request.nextUrl.search); search.delete('locale');
  const login = prefix + '/login?next=' + encodeURIComponent(prefix + path + (search.size ? '?' + search.toString() : ''));
  const api = apiBaseUrl();
  let supabase: string; let anon: string;
  try { ({ url: supabase, key: anon } = supabaseAuthConfig()); } catch { return redirect(request, login); }
  if (!api) return redirect(request, login);

  let access = request.cookies.get(ACCESS)?.value;
  const refresh = request.cookies.get(REFRESH)?.value;
  if (!access) return redirect(request, login);

  const callApi = async (endpoint: string) => fetch(api + '/api/v1/' + endpoint, {
    headers: { Authorization: 'Bearer ' + access, 'X-Request-ID': crypto.randomUUID() },
    cache: 'no-store',
  });

  let response = await callApi('me');
  const nextResponse = localeResponse(request, isId, path);
  if (response.status === 401 && refresh) {
    const renewed = await fetch(supabase + '/auth/v1/token?grant_type=refresh_token', {
      method: 'POST',
      headers: { apikey: anon, 'content-type': 'application/json' },
      body: JSON.stringify({ refresh_token: refresh }),
      cache: 'no-store',
    });
    if (renewed.ok) {
      const session = await renewed.json();
      access = session.access_token;
      const secure = process.env.NODE_ENV === 'production';
      nextResponse.cookies.set(ACCESS, session.access_token, { httpOnly: true, secure, sameSite: 'lax', path: '/', maxAge: Math.max(60, Number(session.expires_in || 3600)) });
      if (session.refresh_token) nextResponse.cookies.set(REFRESH, session.refresh_token, { httpOnly: true, secure, sameSite: 'lax', path: '/', maxAge: 60 * 60 * 24 * 30 });
      if (!request.cookies.get(CSRF)?.value) nextResponse.cookies.set(CSRF, crypto.randomUUID(), { httpOnly: false, secure, sameSite: 'lax', path: '/', maxAge: 60 * 60 * 24 * 30 });
      response = await callApi('me');
    } else if ([400, 401].includes(renewed.status)) {
      clearSession(nextResponse);
    }
  }
  if (!response.ok) return redirect(request, login, nextResponse);
  const identity = await response.clone().json();

  if (path.startsWith('/workspace')) {
    const rolesResponse = await callApi('me/roles');
    if (!rolesResponse.ok) return redirect(request, login, nextResponse);
    const roles = await rolesResponse.json();
    const roleIds = (roles.items || []).map((role: {id:string}) => role.id);
    if (!roleIds.some((id:string) => MEMBER_ROLES.has(id))) {
      return redirect(request, prefix + '/onboarding/freelancer', nextResponse);
    }
    const hasFreelancer = roleIds.some((id:string) => ['freelancer_contributor','freelancer_annotator','freelancer_qa_specialist'].includes(id));
    const hasOrganization = roleIds.some((id:string) => ['vendor_owner','vendor_admin','vendor_project_manager','enterprise_owner','enterprise_member'].includes(id));
    if (hasOrganization && !hasFreelancer && !identity.profile?.active_organization_id) {
      return redirect(request, prefix + '/account/organizations', nextResponse);
    }
  }

  if (path.startsWith('/admin') || path.startsWith('/ops')) {
    const [rolesResponse, sessionResponse] = await Promise.all([callApi('me/roles'), callApi('sessions')]);
    if (!rolesResponse.ok || !sessionResponse.ok) return redirect(request, login, nextResponse);
    const roles = await rolesResponse.json();
    const session = await sessionResponse.json();
    const roleIds = (roles.items || []).map((role: {id:string}) => role.id);
    if (path.startsWith('/admin') && !roleIds.includes('super_admin')) return redirect(request, prefix + '/workspace', nextResponse);
    if (path.startsWith('/ops') && !roleIds.some((id:string) => OPS_ROLES.has(id))) return redirect(request, prefix + '/workspace', nextResponse);
    // Super Admins may open the console without MFA: it then shows only the security settings (MFA enrollment) and every
    // privileged API call stays refused by FastAPI/RLS until the session is AAL2 with recent TOTP (PRD: MFA for privileged roles).
    if (path.startsWith('/ops') && (session.aal !== 'aal2' || session.recent_mfa !== true)) return redirect(request, prefix + '/account/security', nextResponse);
  }

  return nextResponse;
}

export const config = {
  // All page routes (locale handling); API, Next internals and static files are excluded.
  matcher: ['/((?!api/|_next/|favicon\\.ico|manifest\\.webmanifest|robots\\.txt|sitemap\\.xml|sw\\.js|.*\\.[a-zA-Z0-9]+$).*)'],
};
