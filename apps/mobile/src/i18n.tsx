// Native localization (PRD §13.1: English and Bahasa Indonesia). The language follows the device locale on first run
// and can be switched in Account; the choice is kept on the device. Web links open the matching locale (/id prefix).
import React, { createContext, useCallback, useContext, useEffect, useMemo, useState } from 'react';
import * as SecureStore from 'expo-secure-store';
import { config } from './config';

export type Locale = 'en' | 'id';
const KEY = 'egvox_locale';
const deviceLocale = (): Locale => {
  try { return Intl.DateTimeFormat().resolvedOptions().locale.toLowerCase().startsWith('id') ? 'id' : 'en'; } catch { return 'en'; }
};
type Ctx = { locale: Locale; id: boolean; setLocale: (l: Locale) => void; t: (en: string, idText: string) => string; webUrl: (path: string) => string };
const I18nContext = createContext<Ctx | null>(null);
let active: Locale = deviceLocale();
/** Locale for non-React callers (API client Accept-Language). */
export const currentLocale = (): Locale => active;

// Phase 19 (PRD §13.2): dates and times use the language and the timezone saved in the user's EgvoX profile.
let userTimezone: string | undefined;
export const setUserTimezone = (tz: string | null | undefined) => { userTimezone = tz || undefined; };
const tag = () => (active === 'id' ? 'id-ID' : 'en-US');
const safe = (value: string | number | Date | null | undefined, opts: Intl.DateTimeFormatOptions): string => {
  if (value === null || value === undefined || value === '') return '—';
  const d = value instanceof Date ? value : new Date(value);
  if (Number.isNaN(d.getTime())) return '—';
  try { return d.toLocaleString(tag(), { ...opts, timeZone: userTimezone }); } catch { return d.toLocaleString(tag(), opts); }
};
export const formatDate = (value: string | number | Date | null | undefined) => safe(value, { year: 'numeric', month: 'short', day: 'numeric' });
export const formatDateTime = (value: string | number | Date | null | undefined) =>
  safe(value, { year: 'numeric', month: 'short', day: 'numeric', hour: '2-digit', minute: '2-digit', timeZoneName: 'short' });

export const I18nProvider: React.FC<{ children: React.ReactNode }> = ({ children }) => {
  const [locale, setState] = useState<Locale>(deviceLocale());
  useEffect(() => { SecureStore.getItemAsync(KEY).then((v) => { if (v === 'en' || v === 'id') setState(v); }).catch(() => undefined); }, []);
  const setLocale = useCallback((l: Locale) => { setState(l); void SecureStore.setItemAsync(KEY, l).catch(() => undefined); }, []);
  active = locale;
  const value = useMemo<Ctx>(() => ({ locale, id: locale === 'id', setLocale, t: (en, idText) => (locale === 'id' ? idText : en),
    webUrl: (path: string) => config.webUrl + (locale === 'id' ? '/id' : '') + (path.startsWith('/') ? path : '/' + path) }), [locale, setLocale]);
  return <I18nContext.Provider value={value}>{children}</I18nContext.Provider>;
};

export function useI18n(): Ctx {
  const ctx = useContext(I18nContext);
  if (!ctx) throw new Error('useI18n must be used inside I18nProvider');
  return ctx;
}
