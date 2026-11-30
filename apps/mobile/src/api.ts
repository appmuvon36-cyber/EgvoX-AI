// Typed FastAPI client (same /api/v1 contracts as the Web PWA). Errors surface the API envelope message.
import { useCallback } from 'react';
import { config } from './config';
import { useAuth } from './auth';

export class ApiError extends Error {
  constructor(message: string, public status: number, public details: Record<string, unknown> = {}) { super(message); }
}

export function newIdempotencyKey(): string {
  return 'egvox-mobile-' + Date.now().toString(36) + '-' + Math.random().toString(36).slice(2, 12);
}

export function useApi() {
  const { accessToken, signOut } = useAuth();
  return useCallback(async <T,>(path: string, init: { method?: string; body?: unknown; idempotent?: boolean; auth?: boolean } = {}): Promise<T> => {
    const headers: Record<string, string> = { Accept: 'application/json' };
    if (init.body !== undefined) headers['Content-Type'] = 'application/json';
    if (init.idempotent) headers['Idempotency-Key'] = newIdempotencyKey();
    if (init.auth !== false) {
      const token = await accessToken();
      if (!token) throw new ApiError('Please sign in again.', 401);
      headers.Authorization = `Bearer ${token}`;
    }
    const response = await fetch(`${config.apiUrl}/api/v1/${path.replace(/^\//, '')}`, {
      method: init.method || 'GET', headers, body: init.body !== undefined ? JSON.stringify(init.body) : undefined,
    });
    const payload = await response.json().catch(() => ({}));
    if (response.status === 401 && init.auth !== false) await signOut();
    if (!response.ok) throw new ApiError(payload?.error?.message || 'Request failed', response.status, payload?.error?.details || {});
    return payload as T;
  }, [accessToken, signOut]);
}
