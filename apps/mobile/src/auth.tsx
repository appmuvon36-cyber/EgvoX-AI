// Supabase Auth session for native. Tokens live only in the OS secure store; business calls go to FastAPI.
import React, { createContext, useCallback, useContext, useEffect, useMemo, useState } from 'react';
import * as SecureStore from 'expo-secure-store';
import { config } from './config';

type Session = { access_token: string; refresh_token: string; expires_at: number };
type AuthState = {
  ready: boolean; session: Session | null;
  signIn: (email: string, password: string) => Promise<void>;
  signUp: (email: string, password: string, fullName: string) => Promise<string>;
  signOut: () => Promise<void>;
  accessToken: () => Promise<string | null>;
};
const KEY = 'egvox.session.v1';
const AuthContext = createContext<AuthState | null>(null);

async function gotrue(path: string, body: unknown, token?: string) {
  const response = await fetch(`${config.supabaseUrl}/auth/v1/${path}`, {
    method: 'POST',
    headers: { apikey: config.supabaseKey, 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) },
    body: JSON.stringify(body),
  });
  const data = await response.json().catch(() => ({}));
  if (!response.ok) throw new Error(data.error_description || data.msg || data.error || 'Authentication failed');
  return data;
}
const toSession = (d: { access_token: string; refresh_token: string; expires_in: number }): Session =>
  ({ access_token: d.access_token, refresh_token: d.refresh_token, expires_at: Math.floor(Date.now() / 1000) + Number(d.expires_in || 0) });

export const AuthProvider: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const [session, setSession] = useState<Session | null>(null);
  const [ready, setReady] = useState(false);
  useEffect(() => { SecureStore.getItemAsync(KEY).then((raw) => { if (raw) setSession(JSON.parse(raw)); }).finally(() => setReady(true)); }, []);
  const persist = useCallback(async (next: Session | null) => {
    setSession(next);
    if (next) await SecureStore.setItemAsync(KEY, JSON.stringify(next)); else await SecureStore.deleteItemAsync(KEY);
  }, []);
  const signIn = useCallback(async (email: string, password: string) => { await persist(toSession(await gotrue('token?grant_type=password', { email, password }))); }, [persist]);
  const signUp = useCallback(async (email: string, password: string, fullName: string) => {
    const data = await gotrue('signup', { email, password, data: { full_name: fullName } });
    if (data.access_token) { await persist(toSession(data)); return 'signed_in'; }
    return 'verify_email';
  }, [persist]);
  const signOut = useCallback(async () => {
    const pushToken = await SecureStore.getItemAsync('egvox.push.token.v1');
    if (session && pushToken && config.apiUrl) {
      // Stop pushes to this device for the account that is signing out.
      await fetch(`${config.apiUrl}/api/v1/me/push-tokens/revoke`, { method: 'POST', headers: { Authorization: `Bearer ${session.access_token}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ token: pushToken }) }).catch(() => undefined);
      await SecureStore.deleteItemAsync('egvox.push.token.v1');
    }
    if (session) await gotrue('logout', {}, session.access_token).catch(() => undefined);
    await persist(null);
  }, [persist, session]);
  const accessToken = useCallback(async () => {
    if (!session) return null;
    if (session.expires_at - 60 > Math.floor(Date.now() / 1000)) return session.access_token;
    try { const next = toSession(await gotrue('token?grant_type=refresh_token', { refresh_token: session.refresh_token })); await persist(next); return next.access_token; }
    catch { await persist(null); return null; }
  }, [persist, session]);
  const value = useMemo(() => ({ ready, session, signIn, signUp, signOut, accessToken }), [ready, session, signIn, signUp, signOut, accessToken]);
  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>;
};

export const useAuth = () => {
  const ctx = useContext(AuthContext);
  if (!ctx) throw new Error('useAuth must be used inside AuthProvider');
  return ctx;
};
