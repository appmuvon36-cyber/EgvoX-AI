const FIELD_LABELS: Record<string, [string, string]> = {
  display_name: ['Display name', 'Nama tampilan'], full_name: ['Full name', 'Nama lengkap'], phone: ['Phone', 'Telepon'],
  country_code: ['Country', 'Negara'], city: ['City', 'Kota'], bio: ['Profile summary', 'Ringkasan profil'], email: ['Email', 'Email'],
  business_email: ['Business email', 'Email bisnis'], legal_name: ['Legal company name', 'Nama legal perusahaan'], website: ['Website', 'Website'],
  registration_identifier: ['Registration identifier', 'Nomor registrasi'], business_purpose: ['Business purpose', 'Tujuan bisnis'],
  persona_roles: ['Persona', 'Persona'], timezone: ['Timezone', 'Zona waktu'], locale: ['Language', 'Bahasa'], title: ['Title', 'Judul'],
  summary: ['Summary', 'Ringkasan'], description: ['Description', 'Deskripsi'],
};
function issueText(issue: { loc?: unknown; type?: unknown; msg?: unknown; ctx?: { min_length?: number; max_length?: number } }, id: boolean): string {
  const loc = Array.isArray(issue.loc) ? issue.loc.filter((x) => x !== 'body' && typeof x === 'string') as string[] : [];
  const field = loc[loc.length - 1] || '';
  const label = FIELD_LABELS[field]?.[id ? 1 : 0] || field.replace(/_/g, ' ');
  const type = typeof issue.type === 'string' ? issue.type : '';
  let what = typeof issue.msg === 'string' ? issue.msg : '';
  if (type === 'string_too_short') what = issue.ctx?.min_length === 1 ? (id ? 'wajib diisi' : 'is required') : (id ? `minimal ${issue.ctx?.min_length} karakter` : `must be at least ${issue.ctx?.min_length} characters`);
  else if (type === 'string_too_long') what = id ? `maksimal ${issue.ctx?.max_length} karakter` : `must be at most ${issue.ctx?.max_length} characters`;
  else if (type === 'missing') what = id ? 'wajib diisi' : 'is required';
  else if (type === 'string_pattern_mismatch' || type.endsWith('_parsing') || type === 'value_error') what = id ? 'formatnya tidak valid' : 'has an invalid format';
  else if (type === 'extra_forbidden') what = id ? 'tidak diizinkan' : 'is not allowed';
  return label ? `${label}: ${what}` : what;
}
function apiErrorMessage(payload: { error?: { message?: unknown; details?: { issues?: unknown } }; detail?: unknown }): string {
  const id = typeof document !== 'undefined' && document.documentElement.lang === 'id';
  const issues = payload.error?.details?.issues;
  if (Array.isArray(issues) && issues.length) {
    const lines = issues.slice(0, 4).map((i) => issueText(i || {}, id)).filter(Boolean);
    if (lines.length) return (id ? 'Periksa kembali isian: ' : 'Please check: ') + lines.join('; ');
  }
  if (typeof payload.error?.message === 'string') return payload.error.message;
  if (typeof payload.detail === 'string') return payload.detail;
  if (Array.isArray(payload.detail)) {
    const messages = payload.detail
      .map((item) => item && typeof item === 'object' && 'msg' in item && typeof item.msg === 'string' ? item.msg : '')
      .filter(Boolean);
    if (messages.length) return messages.join('; ');
  }
  return typeof document !== 'undefined' && document.documentElement.lang === 'id' ? 'Permintaan gagal' : 'Request failed';
}
/** A refused API call. The message is ready to show; code and details let a screen explain a specific refusal. */
export class EgvoxApiError extends Error {
  constructor(message: string, readonly status: number, readonly code: string, readonly details: Record<string, unknown>) {
    super(message);
    this.name = 'EgvoxApiError';
  }
}
function csrfToken(): string {
  if (typeof document === 'undefined') return '';
  const match = document.cookie.match(/(?:^|; )egvox_csrf=([^;]+)/);
  return match ? decodeURIComponent(match[1]) : '';
}
async function refreshSession(): Promise<boolean> {
  const response = await fetch('/api/auth/refresh', {
    method: 'POST', credentials: 'same-origin',
    headers: { 'content-type': 'application/json' }, body: '{}',
  });
  return response.ok;
}
export async function egvoxApi<T>(path: string, init: RequestInit = {}): Promise<T> {
  const method = (init.method || 'GET').toUpperCase();
  const headers = new Headers(init.headers);
  if (init.body && !(init.body instanceof FormData)) headers.set('content-type', 'application/json');
  if (!['GET','HEAD','OPTIONS'].includes(method)) headers.set('x-egvox-csrf', csrfToken());
  const send = () => fetch('/api/v1/' + path.replace(/^\//, ''), {
    ...init, method, headers, credentials: 'same-origin', cache: 'no-store',
  });
  let response = await send();
  if (response.status === 401 && await refreshSession()) {
    if (!['GET','HEAD','OPTIONS'].includes(method)) headers.set('x-egvox-csrf', csrfToken());
    response = await send();
  }
  const payload = await response.json().catch(() => ({}));
  if (!response.ok) {
    throw new EgvoxApiError(apiErrorMessage(payload), response.status, String(payload?.error?.code || ''), payload?.error?.details || {});
  }
  return payload as T;
}
export async function egvoxAuth(action: string, body?: Record<string, unknown>) {
  const response = await fetch('/api/auth/' + action, {
    method: 'POST', credentials: 'same-origin',
    headers: { 'content-type': 'application/json', ...(csrfToken() ? { 'x-egvox-csrf': csrfToken() } : {}) },
    body: JSON.stringify(body || {}),
  });
  const data = await response.json().catch(() => ({}));
  if (!response.ok) throw new Error(data?.error?.message || (typeof document !== 'undefined' && document.documentElement.lang === 'id' ? 'Autentikasi gagal' : 'Authentication failed'));
  return data;
}


export async function egvoxPublicApi<T>(path: string, init: RequestInit = {}): Promise<T> {
  const method = (init.method || 'GET').toUpperCase();
  const headers = new Headers(init.headers);
  if (init.body && !(init.body instanceof FormData)) headers.set('content-type', 'application/json');
  const normalizedPath = path.startsWith('/') ? path.slice(1) : path;
  const response = await fetch('/api/v1/' + normalizedPath, {
    ...init, method, headers, credentials: 'same-origin', cache: 'no-store',
  });
  const payload = await response.json().catch(() => ({}));
  if (!response.ok) {
    const message = payload?.error?.message || payload?.detail || 'Request failed';
    throw new Error(message);
  }
  return payload as T;
}
