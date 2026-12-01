import { NextRequest, NextResponse } from 'next/server';
import { apiBaseUrl, isAllowedOrigin, requestOrigin } from '@/lib/server-env';

const ACCESS = 'egvox_access';
const CSRF = 'egvox_csrf';
function validCsrf(request: NextRequest) {
  const origin = request.headers.get('origin');
  const cookie = request.cookies.get(CSRF)?.value;
  return Boolean(isAllowedOrigin(request, origin) && cookie && cookie === request.headers.get('x-egvox-csrf'));
}
async function proxy(request: NextRequest, context: { params: Promise<{ path: string[] }> }) {
  const { path } = await context.params;
  const access = request.cookies.get(ACCESS)?.value;
  const route = path.join('/');
  const publicRead = request.method === 'GET' &&
    (route === 'content' || /^content\/(landing_section|faq|resource)\/[a-z0-9-]+$/.test(route) || route === 'public/services' || /^public\/services\/[a-z0-9-]+$/.test(route) || route === 'public/projects' || /^public\/projects\/[a-z0-9-]+$/.test(route) || /^public\/freelancers\/[a-z0-9-]+$/.test(route) || /^public\/freelancers\/portfolio\/[0-9a-f-]{36}\/(preview|thumbnail)$/.test(route));
  const publicInquiry = request.method === 'POST' && route === 'public/enterprise-inquiries';
  const isPublicRoute = publicRead || publicInquiry;
  if (!isPublicRoute && !access) return NextResponse.json({ error: { code: 'UNAUTHENTICATED', message: 'Authentication required' } }, { status: 401 });
  if (publicInquiry && !isAllowedOrigin(request, request.headers.get('origin'))) return NextResponse.json({ error: { code: 'ORIGIN_REJECTED', message: 'Same-origin request required' } }, { status: 403 });
  if (!isPublicRoute && !['GET', 'HEAD', 'OPTIONS'].includes(request.method) && !validCsrf(request)) return NextResponse.json({ error: { code: 'CSRF_FAILED', message: 'CSRF validation failed' } }, { status: 403 });
  const base = apiBaseUrl();
  if (!base) return NextResponse.json({ error: { code: 'API_NOT_CONFIGURED', message: 'EgvoX API URL is not configured' } }, { status: 503 });
  const target = `${base}/api/v1/${path.map(encodeURIComponent).join('/')}${request.nextUrl.search}`;
  const headers = new Headers();
  const contentType = request.headers.get('content-type'); if (contentType) headers.set('content-type', contentType);
  const range = request.headers.get('range'); if (range) headers.set('range', range);
  // PRD §13.2: API messages follow the site language (English root, Bahasa Indonesia under /id).
  headers.set('accept-language', request.cookies.get('egvox_locale')?.value === 'id' ? 'id' : 'en');
  if (access && !isPublicRoute) headers.set('authorization', `Bearer ${access}`);
  if (publicInquiry) headers.set('origin', requestOrigin(request));
  headers.set('x-request-id', request.headers.get('x-request-id') || crypto.randomUUID());
  // Anonymous public routes are rate limited per client: pass the visitor address set by the edge proxy, otherwise every
  // visitor would share the BFF's own address and one bucket.
  if (isPublicRoute) { const client = (request.headers.get('x-forwarded-for') || '').split(',')[0].trim() || request.headers.get('x-real-ip') || ''; if (client) headers.set('x-forwarded-for', client); }
  const idempotencyKey = request.headers.get('idempotency-key'); if (idempotencyKey) headers.set('idempotency-key', idempotencyKey);
  const body = ['GET', 'HEAD'].includes(request.method) ? undefined : await request.arrayBuffer();
  try {
    const upstream = await fetch(target, { method: request.method, headers, body, cache: 'no-store' });
    const responseHeaders = new Headers();
    const upstreamType = upstream.headers.get('content-type'); if (upstreamType) responseHeaders.set('content-type', upstreamType);
    for (const name of ['cache-control','x-content-type-options','content-security-policy','content-range','accept-ranges','content-length','etag','content-disposition','x-content-sha256','x-manifest-sha256']) {
      const value = upstream.headers.get(name); if (value) responseHeaders.set(name, value);
    }
    const requestId = upstream.headers.get('x-request-id'); if (requestId) responseHeaders.set('x-request-id', requestId);
    return new NextResponse(upstream.body, { status: upstream.status, headers: responseHeaders });
  } catch { return NextResponse.json({ error: { code: 'API_UNAVAILABLE', message: 'EgvoX API is unavailable' } }, { status: 502 }); }
}
export const GET = proxy;
export const POST = proxy;
export const PATCH = proxy;
export const DELETE = proxy;
