'use client';
// Small parts shared by the Capture console screens (docs/capture/CAPTURE_ADMIN_CONSOLE.md), on top of recruitment-ui.
import React, { useCallback, useMemo, useState } from 'react';
import { MfaSettingsPanel, type MfaState } from '@/apps/web/shared/MfaSettingsPanel';
import { captureErrorText, type Localized, type Tr } from '@/lib/capture-admin';
import { EgvoxApiError, egvoxApi } from '@/lib/egvox-api';
import { useAppState } from '@/lib/hooks/useAppState';
import { Modal } from '@/packages/design-system';
import { dangerBtn, input, Notice, primaryBtn, secondaryBtn } from './recruitment-ui';

export const muted = 'text-xs text-[var(--egvox-text-muted)]';
export function useT(): { t: Tr; locale: string } { const { locale } = useAppState(); const t = useMemo<Tr>(() => (en, id) => (locale === 'id' ? id : en), [locale]); return { t, locale }; }
export const when = (v: string | null | undefined, locale: string) => (v ? new Date(v).toLocaleString(locale === 'id' ? 'id-ID' : 'en-US', { dateStyle: 'medium', timeStyle: 'short' }) : '—');
export const send = <T,>(method: 'POST' | 'PUT', path: string, body?: unknown) => egvoxApi<T>(path, { method, body: body === undefined ? undefined : JSON.stringify(body) });

/** Every page of a cursor-paginated list. */
export async function fetchAll<T>(path: string): Promise<T[]> {
  const items: T[] = []; let cursor: string | null = null;
  do { const page: { items: T[]; next_cursor: string | null } = await egvoxApi(`${path}?limit=100${cursor ? `&cursor=${encodeURIComponent(cursor)}` : ''}`); items.push(...page.items); cursor = page.next_cursor; } while (cursor);
  return items;
}

/** Runs calls one at a time and explains a refusal. When the authenticator check is older than 10 minutes, it asks for a new one. */
export function useCaptureAction() {
  const { t } = useT();
  const [busy, setBusy] = useState(false); const [error, setError] = useState(''); const [notice, setNotice] = useState(''); const [needsMfa, setNeedsMfa] = useState(false);
  const fail = useCallback(async (e: unknown) => {
    const stale = e instanceof EgvoxApiError && e.status === 403 && await egvoxApi<{ aal: string; recent_mfa: boolean }>('/sessions').then((s) => s.aal !== 'aal2' || !s.recent_mfa).catch(() => false);
    setNeedsMfa(stale); setNotice('');
    setError(stale ? t('Verify with your authenticator app, then try again. Your entries are kept.', 'Verifikasi dengan aplikasi autentikator, lalu coba lagi. Isian Anda tetap tersimpan.')
      : captureErrorText(e, t, t('The request failed. Try again.', 'Permintaan gagal. Coba lagi.')));
  }, [t]);
  const clear = useCallback(() => { setError(''); setNotice(''); setNeedsMfa(false); }, []);
  /** Resolves to true when the call succeeded. */
  const run = useCallback(async (fn: () => Promise<unknown>, done = '') => {
    setBusy(true); clear();
    try { await fn(); setNotice(done); return true; } catch (e) { await fail(e); return false; } finally { setBusy(false); }
  }, [clear, fail]);
  return { busy, error, notice, needsMfa, run, fail, clear };
}
export type CaptureAction = ReturnType<typeof useCaptureAction>;

export const ActionNotice: React.FC<{ action: CaptureAction; onVerified?: () => void }> = ({ action, onVerified }) => {
  const { error, notice, needsMfa, clear } = action;
  const onChange = useCallback((s: MfaState) => { if (s.aal === 'aal2' && s.recent) { clear(); onVerified?.(); } }, [clear, onVerified]);
  return <div className="space-y-3"><Notice error={error} notice={notice} />{needsMfa ? <MfaSettingsPanel onChange={onChange} /> : null}</div>;
};

export const ConfirmDialog: React.FC<{ open: boolean; title: string; confirmLabel: string; busy: boolean; disabled?: boolean; danger?: boolean; action?: CaptureAction; onClose: () => void; onConfirm: () => void; children: React.ReactNode }> =
  ({ open, title, confirmLabel, busy, disabled, danger, action, onClose, onConfirm, children }) => {
    const { t } = useT();
    return <Modal open={open} onClose={onClose} title={title}><div className="space-y-4 text-sm">{children}
      {action ? <ActionNotice action={action} /> : null}
      <div className="flex flex-wrap gap-2"><button type="button" className={danger ? dangerBtn : primaryBtn} disabled={busy || disabled} onClick={onConfirm}>{confirmLabel}</button>
        <button type="button" className={secondaryBtn} disabled={busy} onClick={onClose}>{t('Cancel', 'Batal')}</button></div></div></Modal>;
  };

export const Labelled: React.FC<{ label: string; hint?: string; className?: string; children: React.ReactNode }> = ({ label, hint, className = '', children }) =>
  <label className={'block text-xs ' + className}><span className="font-semibold">{label}</span>{children}{hint ? <span className="mt-1 block text-[var(--egvox-text-muted)]">{hint}</span> : null}</label>;

export const Group: React.FC<{ title: string; hint?: string; children: React.ReactNode }> = ({ title, hint, children }) =>
  <fieldset className="min-w-0 border-t border-[var(--egvox-border-default)] pt-4"><legend className="float-left mb-2 w-full text-sm font-bold">{title}</legend>
    <div className="clear-both space-y-3">{hint ? <p className={muted}>{hint}</p> : null}{children}</div></fieldset>;

export const Checks: React.FC<{ label: string; options: [string, string][]; value: string[]; onChange: (next: string[]) => void }> = ({ label, options, value, onChange }) =>
  <fieldset className="min-w-0 text-xs"><legend className="font-semibold">{label}</legend><div className="mt-1 flex flex-wrap gap-x-4 gap-y-1">{options.map(([key, name]) =>
    <label key={key} className="flex min-h-8 items-center gap-2"><input type="checkbox" checked={value.includes(key)} onChange={() => onChange(value.includes(key) ? value.filter((x) => x !== key) : [...value, key])} />{name}</label>)}</div></fieldset>;

/** One text in both app languages, side by side; stacked on a phone. */
export const Bilingual: React.FC<{ label: string; value: Localized; onChange: (next: Localized) => void; multiline?: boolean }> = ({ label, value, onChange, multiline }) => {
  const { t } = useT();
  const field = (lang: 'en' | 'id', name: string) => <Labelled label={`${label} (${name})`}>{multiline
    ? <textarea required maxLength={1000} rows={2} lang={lang} className={input} value={value[lang]} onChange={(e) => onChange({ ...value, [lang]: e.target.value })} />
    : <input required maxLength={1000} lang={lang} className={input} value={value[lang]} onChange={(e) => onChange({ ...value, [lang]: e.target.value })} />}</Labelled>;
  return <div className="grid min-w-0 flex-1 gap-2 sm:grid-cols-2">{field('en', t('English', 'Inggris'))}{field('id', t('Indonesian', 'Indonesia'))}</div>;
};
