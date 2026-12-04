import { NextRequest, NextResponse } from 'next/server';
import { isAllowedOrigin, siteOrigin, supabaseAuthConfig } from '@/lib/server-env';
import { resolveClientAddress } from '@/lib/client-ip';
import { hitLimits, type Limit } from '@/lib/auth-rate-limit';
import { normalizeEmail, passwordIssues, PASSWORD_MAX, PASSWORD_MIN } from '@/lib/password-policy';

const ACCESS = 'egvox_access';
const REFRESH = 'egvox_refresh';
const CSRF = 'egvox_csrf';

function config() {
  return supabaseAuthConfig();
}
function sameOrigin(request: NextRequest) {
  return isAllowedOrigin(request, request.headers.get('origin'));
}
function validCsrf(request: NextRequest) {
  return sameOrigin(request) && request.cookies.get(CSRF)?.value &&
    request.cookies.get(CSRF)?.value === request.headers.get('x-egvox-csrf');
}
function setSession(response: NextResponse, session: any) {
  const secure = process.env.NODE_ENV === 'production';
  if (session?.access_token) response.cookies.set(ACCESS, session.access_token, {
    httpOnly: true, secure, sameSite: 'lax', path: '/', maxAge: Math.max(60, Number(session.expires_in || 3600)),
  });
  if (session?.refresh_token) response.cookies.set(REFRESH, session.refresh_token, {
    httpOnly: true, secure, sameSite: 'lax', path: '/', maxAge: 60 * 60 * 24 * 30,
  });
  response.cookies.set(CSRF, crypto.randomUUID(), {
    httpOnly: false, secure, sameSite: 'lax', path: '/', maxAge: 60 * 60 * 24 * 30,
  });
}
function clearSession(response: NextResponse) {
  for (const name of [ACCESS, REFRESH, CSRF]) response.cookies.set(name, '', {
    httpOnly: name !== CSRF, secure: process.env.NODE_ENV === 'production',
    sameSite: 'lax', path: '/', maxAge: 0,
  });
}
async function supabase(path: string, method: string, body?: unknown, access?: string) {
  const { url, key } = config();
  let response: Response;
  try { response = await fetch(`${url}/auth/v1/${path}`, {
    method,
    headers: {
      apikey: key,
      ...(access ? { Authorization: `Bearer ${access}` } : {}),
      ...(body !== undefined ? { 'Content-Type': 'application/json' } : {}),
    },
    ...(body !== undefined ? { body: JSON.stringify(body) } : {}),
    cache: 'no-store',
    signal: AbortSignal.timeout(15000),
  }); } catch { return { response: new Response(null, { status: 502 }), data: {} }; }
  const data = await response.json().catch(() => ({}));
  return { response, data };
}
function failure(status: number, message: string, headers: Record<string, string> = {}) {
  return NextResponse.json({ error: { message } }, { status, headers: { 'Cache-Control': 'no-store', ...headers } });
}
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const MAX_BODY = 16 * 1024;
// Sliding-window limits per visitor address and per account email (lib/auth-rate-limit.ts).
const LIMITS: Record<string, [number, number, number?]> = {
  // action: [max per address, window seconds, max per email in the same window]
  signin: [20, 600, 8], signup: [6, 3600, 3], recover: [6, 3600, 3], verify: [20, 600], exchange: [20, 600],
  refresh: [120, 600], 'update-password': [10, 3600], 'mfa-enroll': [10, 3600], 'mfa-challenge': [20, 600],
  'mfa-verify': [10, 600], 'mfa-unenroll': [10, 3600],
};
function rateLimited(request: NextRequest, action: string, email?: string | null) {
  const rule = LIMITS[action];
  if (!rule) return null;
  const ip = resolveClientAddress(request.headers.get('x-forwarded-for'), request.headers.get('cf-connecting-ip'), request.headers.get('x-real-ip')) || 'unknown';
  const limits: Limit[] = [{ key: `${action}:ip:${ip}`, max: rule[0], windowSeconds: rule[1] }];
  if (email && rule[2]) limits.push({ key: `${action}:email:${email}`, max: rule[2], windowSeconds: rule[1] });
  const retry = hitLimits(limits);
  return retry > 0 ? failure(429, 'Too many attempts. Please wait a moment and try again.', { 'Retry-After': String(retry) }) : null;
}
// Supabase Auth messages are only passed through when they are safe and useful; anything else becomes a generic message
// so internal details and account existence are not disclosed.
function safeMessage(action: string, status: number, data: any): string {
  const code = typeof data?.error_code === 'string' ? data.error_code : typeof data?.code === 'string' ? data.code : '';
  if (status === 429 || code === 'over_request_rate_limit' || code === 'over_email_send_rate_limit') return 'Too many attempts. Please wait a moment and try again.';
  if (action === 'signin') return code === 'email_not_confirmed' ? 'Email not confirmed. Check your inbox for the verification link.' : 'Invalid email or password.';
  if (code === 'weak_password') return 'The password is too weak. Choose a longer password with mixed characters.';
  if (code === 'same_password') return 'The new password must be different from the current one.';
  if (action === 'signup') return code === 'signup_disabled' ? 'Registration is temporarily unavailable.' : 'Registration could not be completed. Check your details or sign in if you already have an account.';
  if (action === 'verify' || action === 'exchange') return 'The verification link is invalid or has expired.';
  if (action === 'mfa-verify') return 'The authenticator code is invalid or has expired.';
  return 'Authentication request failed';
}

export async function GET(request: NextRequest, context: { params: Promise<{ action: string }> }) {
  const { action } = await context.params;
  if (action === 'session') {
    const access = request.cookies.get(ACCESS)?.value;
    if (!access) return NextResponse.json({ authenticated: false });
    const { response, data } = await supabase('user', 'GET', undefined, access);
    if (!response.ok) return NextResponse.json({ authenticated: false }, { status: 200 });
    return NextResponse.json({ authenticated: true, user: { id: data.id, email: data.email }, aal: data.aal || 'aal1' });
  }
  if (action === 'mfa-list') {
    const access = request.cookies.get(ACCESS)?.value;
    if (!access) return failure(401, 'Authentication required');
    // Supabase Auth has no factor-list endpoint: factors (verified and unverified) are part of the user object.
    const { response, data } = await supabase('user', 'GET', undefined, access);
    if (!response.ok) return failure(response.status === 401 ? 401 : 502, 'Unable to load MFA factors');
    type F = { id: string; factor_type: string; status: string; friendly_name?: string; created_at?: string };
    const all: F[] = Array.isArray(data.factors) ? data.factors.map((f: F) => ({ id: f.id, factor_type: f.factor_type, status: f.status, friendly_name: f.friendly_name, created_at: f.created_at })) : [];
    return NextResponse.json({ all, totp: all.filter((f) => f.factor_type === 'totp'), phone: all.filter((f) => f.factor_type === 'phone') }, { headers: { 'Cache-Control': 'no-store' } });
  }
  return failure(404, 'Unknown auth action');
}

export async function POST(request: NextRequest, context: { params: Promise<{ action: string }> }) {
  const { action } = await context.params;
  if (!sameOrigin(request)) return failure(403, 'Cross-origin request rejected');
  if (['signout', 'update-password', 'mfa-enroll', 'mfa-challenge', 'mfa-verify', 'mfa-unenroll'].includes(action) && !validCsrf(request)) {
    return failure(403, 'CSRF validation failed');
  }
  if (!(action in LIMITS) && action !== 'signout') return failure(404, 'Unknown auth action');
  let body: any = {};
  if (!['signout'].includes(action)) {
    if (!(request.headers.get('content-type') || '').toLowerCase().startsWith('application/json')) return failure(415, 'JSON body required');
    if (Number(request.headers.get('content-length') || 0) > MAX_BODY) return failure(413, 'Request body too large');
    try {
      const text = await request.text();
      if (text.length > MAX_BODY) return failure(413, 'Request body too large');
      body = JSON.parse(text);
    } catch { return failure(400, 'Invalid request body'); }
    if (!body || typeof body !== 'object' || Array.isArray(body)) return failure(400, 'Invalid request body');
  }
  const email = ['signup', 'signin', 'recover'].includes(action) ? normalizeEmail(body.email) : null;
  const limited = rateLimited(request, action, email);
  if (limited) return limited;
  const access = request.cookies.get(ACCESS)?.value;
  let result: { response: Response; data: any };
  switch (action) {
    case 'signup': {
      const name = typeof body.full_name === 'string' ? body.full_name.trim().replace(/\s+/g, ' ') : '';
      if (!email || name.length < 2 || name.length > 120 || /[\u0000-\u001f\u007f<>{}]/.test(name)) return failure(422, 'A valid name and email address are required');
      if (typeof body.password !== 'string' || passwordIssues(body.password, { email, name }).length) return failure(422, `The password does not meet the policy (${PASSWORD_MIN}–${PASSWORD_MAX} characters, mixed character types, not common or personal).`);
      const persona = ['freelancer','vendor','enterprise'].includes(body.requested_persona) ? body.requested_persona : 'freelancer';
      result = await supabase('signup?redirect_to=' + encodeURIComponent(siteOrigin(request) + '/verify-email?persona=' + persona), 'POST', { email, password: body.password, data: { full_name: name } });
      break;
    }
    case 'signin':
      if (!email || typeof body.password !== 'string' || !body.password || body.password.length > PASSWORD_MAX) return failure(422, 'Valid email and password are required');
      result = await supabase('token?grant_type=password', 'POST', { email, password: body.password });
      break;
    case 'refresh': {
      const refresh = request.cookies.get(REFRESH)?.value;
      if (!refresh) return failure(401, 'Refresh session is unavailable');
      result = await supabase('token?grant_type=refresh_token', 'POST', { refresh_token: refresh });
      break;
    }
    case 'signout': {
      let invalidated = true;
      if (access) {
        const logout = await supabase('logout?scope=global', 'POST', undefined, access).catch(() => null);
        invalidated = Boolean(logout?.response.ok);
      }
      const response = invalidated
        ? NextResponse.json({ ok: true, signed_out: true })
        : failure(502, 'Global sign-out could not be confirmed; local cookies were cleared.');
      clearSession(response);
      return response;
    }
    case 'recover':
      if (!email) return failure(422, 'Valid email is required');
      result = await supabase('recover?redirect_to=' + encodeURIComponent(siteOrigin(request) + '/verify-email'), 'POST', { email });
      // The answer never reveals whether an address is registered; only throttling is reported.
      if (!result.response.ok && result.response.status !== 429) return NextResponse.json({ ok: true }, { headers: { 'Cache-Control': 'no-store' } });
      break;
    case 'verify':
      if (typeof body.token_hash !== 'string' || body.token_hash.length < 20 || body.token_hash.length > 256 || !/^[A-Za-z0-9_-]+$/.test(body.token_hash) || !['signup', 'email', 'recovery', 'invite', 'magiclink'].includes(body.type)) return failure(422, 'Verification token and valid type are required');
      result = await supabase('verify', 'POST', { token_hash: body.token_hash, type: body.type });
      break;
    case 'exchange': {
      // Supabase's default e-mail templates return tokens in the URL fragment. The page posts them here once; the
      // access token is validated with Supabase before httpOnly cookies are set, and the fragment is then discarded.
      if (typeof body.access_token !== 'string' || body.access_token.length < 20 || body.access_token.length > 8192
        || typeof body.refresh_token !== 'string' || body.refresh_token.length < 8 || body.refresh_token.length > 512) return failure(422, 'Valid session tokens are required');
      const check = await supabase('user', 'GET', undefined, body.access_token);
      if (!check.response.ok) return failure(401, 'The verification link is invalid or has expired');
      const expires = Number(body.expires_in);
      result = { response: check.response, data: { access_token: body.access_token, refresh_token: body.refresh_token, expires_in: Number.isFinite(expires) && expires > 0 ? Math.min(expires, 86400) : 3600, user: check.data } };
      break;
    }
    case 'update-password':
      if (!access) return failure(401, 'Authentication required');
      if (typeof body.password !== 'string' || passwordIssues(body.password).length) return failure(422, `The password does not meet the policy (${PASSWORD_MIN}–${PASSWORD_MAX} characters, mixed character types, not common).`);
      result = await supabase('user', 'PUT', { password: body.password }, access);
      break;
    case 'mfa-enroll':
      if (!access) return failure(401, 'Authentication required');
      result = await supabase('factors', 'POST', { factor_type: 'totp', friendly_name: String(body.friendly_name || 'EgvoX authenticator').slice(0, 80) }, access);
      break;
    case 'mfa-challenge':
      if (!access || typeof body.factor_id !== 'string' || !UUID.test(body.factor_id)) return failure(422, 'Factor ID is required');
      result = await supabase(`factors/${encodeURIComponent(body.factor_id)}/challenge`, 'POST', {}, access);
      break;
    case 'mfa-verify':
      if (!access || typeof body.factor_id !== 'string' || !UUID.test(body.factor_id) || typeof body.challenge_id !== 'string' || !UUID.test(body.challenge_id) || typeof body.code !== 'string' || !/^\d{6}$/.test(body.code)) return failure(422, 'A factor, challenge and six-digit authenticator code are required');
      result = await supabase(`factors/${encodeURIComponent(body.factor_id)}/verify`, 'POST', { challenge_id: body.challenge_id, code: body.code }, access);
      break;
    case 'mfa-unenroll':
      if (!access || typeof body.factor_id !== 'string' || !UUID.test(body.factor_id)) return failure(422, 'Factor ID is required');
      result = await supabase(`factors/${encodeURIComponent(body.factor_id)}`, 'DELETE', undefined, access);
      break;
    default:
      return failure(404, 'Unknown auth action');
  }
  if (!result.response.ok) {
    if (action === 'refresh' && [400, 401].includes(result.response.status)) {
      const response = failure(401, 'Session expired. Sign in again.');
      clearSession(response);
      return response;
    }
    const status = result.response.status >= 500 ? 502 : result.response.status;
    return failure(status, safeMessage(action, result.response.status, result.data));
  }
  const response = NextResponse.json({
    ok: true,
    needs_email_verification: action === 'signup' && !result.data?.access_token,
    user: result.data?.user ? { id: result.data.user.id, email: result.data.user.email } : undefined,
    factor: action === 'mfa-enroll' ? result.data : undefined,
    challenge: action === 'mfa-challenge' ? result.data : undefined,
  }, { headers: { 'Cache-Control': 'no-store' } });
  if (result.data?.access_token) setSession(response, result.data);
  return response;
}
