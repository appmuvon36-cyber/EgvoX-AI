'use client';
// TOTP multi-factor settings (Supabase Auth through the Next.js BFF): enroll an authenticator, re-verify (AAL2 + recent
// MFA) and remove a factor. Used by Account security and the Super Admin console settings. Privileged platform actions
// are authorized server-side only when the session is AAL2 with a recent TOTP verification (PRD: MFA for privileged roles).
import React, { useCallback, useEffect, useState } from 'react';
import { egvoxAuth, egvoxApi } from '@/lib/egvox-api';
import { useAppState } from '@/lib/hooks/useAppState';

type Factor = { id: string; factor_type: string; status: string; friendly_name?: string; totp?: { qr_code?: string; secret?: string; uri?: string } };
type Session = { aal: string; recent_mfa: boolean };
export type MfaState = { aal: string; recent: boolean; verifiedFactors: number };

export const MfaSettingsPanel: React.FC<{ onChange?: (state: MfaState) => void; privilegedNote?: boolean }> = ({ onChange, privilegedNote = true }) => {
  const { locale } = useAppState(); const id = locale === 'id';
  const [factors, setFactors] = useState<Factor[]>([]); const [factor, setFactor] = useState<Factor | null>(null);
  const [code, setCode] = useState(''); const [reauthCode, setReauthCode] = useState('');
  const [challengeId, setChallengeId] = useState(''); const [challengeFactorId, setChallengeFactorId] = useState('');
  const [aal, setAal] = useState('aal1'); const [recent, setRecent] = useState(false);
  const [error, setError] = useState(''); const [notice, setNotice] = useState(''); const [busy, setBusy] = useState(false);
  const [confirmRemove, setConfirmRemove] = useState('');

  const load = useCallback(async () => {
    const f = await fetch('/api/auth/mfa-list', { cache: 'no-store' });
    let list: Factor[] = [];
    if (f.ok) { const d = await f.json(); list = [...(d.totp || []), ...(d.phone || [])]; }
    const s = await egvoxApi<Session>('/sessions');
    return { list, s };
  }, []);
  const apply = useCallback((list: Factor[], s: Session) => {
    setFactors(list); setAal(s.aal); setRecent(s.recent_mfa);
    onChange?.({ aal: s.aal, recent: s.recent_mfa, verifiedFactors: list.filter((x) => x.status === 'verified').length });
  }, [onChange]);
  const refresh = useCallback(async () => {
    try { const { list, s } = await load(); apply(list, s); }
    catch (e) { setError(e instanceof Error ? e.message : (id ? 'Tidak dapat memuat status keamanan' : 'Unable to load security status')); }
  }, [load, apply, id]);
  useEffect(() => {
    let active = true;
    load().then(({ list, s }) => { if (active) apply(list, s); })
      .catch((e) => { if (active) setError(e instanceof Error ? e.message : (id ? 'Tidak dapat memuat status keamanan' : 'Unable to load security status')); });
    return () => { active = false; };
  }, [load, apply, id]);

  const run = async (fn: () => Promise<void>, fallback: string) => {
    setBusy(true); setError(''); setNotice('');
    try { await fn(); } catch (e) { setError(e instanceof Error ? e.message : fallback); } finally { setBusy(false); }
  };
  const enroll = () => run(async () => {
    // An abandoned enrollment leaves an unverified factor behind; remove it so a fresh QR code can be issued.
    for (const f of factors.filter((x) => x.status !== 'verified')) await egvoxAuth('mfa-unenroll', { factor_id: f.id });
    const r = await egvoxAuth('mfa-enroll', { friendly_name: 'EgvoX authenticator ' + new Date().toISOString().slice(0, 16).replace('T', ' ') });
    setFactor(r.factor as Factor);
  },
    id ? 'Pendaftaran MFA gagal' : 'MFA enrollment failed');
  const verifyEnrollment = () => run(async () => {
    if (!factor?.id) return;
    const c = await egvoxAuth('mfa-challenge', { factor_id: factor.id });
    await egvoxAuth('mfa-verify', { factor_id: factor.id, challenge_id: c.challenge?.id, code });
    setFactor(null); setCode(''); setNotice(id ? 'MFA aktif.' : 'MFA is enabled.'); await refresh();
  }, id ? 'Verifikasi MFA gagal' : 'MFA verification failed');
  const beginReauth = (fid: string) => run(async () => { const c = await egvoxAuth('mfa-challenge', { factor_id: fid }); setChallengeFactorId(fid); setChallengeId(c.challenge?.id || ''); },
    id ? 'Tidak dapat memulai tantangan MFA' : 'Could not start MFA challenge');
  const verifyReauth = () => run(async () => {
    await egvoxAuth('mfa-verify', { factor_id: challengeFactorId, challenge_id: challengeId, code: reauthCode });
    setChallengeId(''); setChallengeFactorId(''); setReauthCode(''); setNotice(id ? 'Sesi terverifikasi MFA.' : 'Session verified with MFA.'); await refresh();
  }, id ? 'Autentikasi ulang MFA gagal' : 'MFA re-authentication failed');
  const unenroll = (fid: string) => run(async () => {
    if (!recent) { throw new Error(id ? 'Verifikasi ulang dengan kode authenticator sebelum menonaktifkan MFA.' : 'Re-verify with your authenticator code before disabling MFA.'); }
    await egvoxAuth('mfa-unenroll', { factor_id: fid }); setConfirmRemove(''); setNotice(id ? 'Faktor MFA dihapus.' : 'MFA factor removed.'); await refresh();
  }, id ? 'Tidak dapat menghapus faktor MFA' : 'Could not remove MFA factor');
  const pending = factors.filter((f) => f.status !== 'verified');
  const verified = factors.filter((f) => f.status === 'verified');

  return <section className="rounded-2xl border border-[var(--egvox-border-default)] bg-[var(--egvox-bg-surface)] p-5">
    <div className="flex flex-wrap items-center justify-between gap-2"><h2 className="font-semibold">{id ? 'Autentikasi multi-faktor (MFA)' : 'Multi-factor authentication (MFA)'}</h2>
      <span className={`rounded-full px-2.5 py-1 text-xs font-semibold ${verified.length ? 'bg-emerald-100 text-emerald-800 dark:bg-emerald-900/40 dark:text-emerald-200' : 'bg-amber-100 text-amber-900 dark:bg-amber-900/40 dark:text-amber-200'}`}>
        {verified.length ? (id ? 'MFA aktif' : 'MFA enabled') : (id ? 'MFA belum aktif' : 'MFA not enabled')}</span></div>
    <p className="mt-2 text-sm">{id ? 'Tingkat jaminan sesi' : 'Session assurance'}: <strong>{aal.toUpperCase()}</strong> · {id ? 'MFA terbaru' : 'Recent MFA'}: <strong>{recent ? (id ? 'Ya' : 'Yes') : (id ? 'Tidak' : 'No')}</strong></p>
    {privilegedNote ? <p className="mt-1 text-xs text-[var(--egvox-text-muted)]">{id ? 'Aksi peran platform (Super Admin dan tim internal) hanya diizinkan setelah verifikasi kode authenticator dalam 10 menit terakhir. Daftarkan authenticator cadangan di perangkat terpisah.' : 'Platform-role actions (Super Admin and internal teams) are allowed only after an authenticator code verification within the last 10 minutes. Enroll a backup authenticator on a separate device.'}</p> : null}
    <div className="mt-3 space-y-2">{verified.map((f) => <div key={f.id} className="flex flex-wrap items-center justify-between gap-2 rounded-lg bg-[var(--egvox-bg-subtle)] p-3 text-sm">
      <span>{f.friendly_name || f.factor_type} · {f.status}</span>
      <span className="flex gap-3">{!recent && <button type="button" onClick={() => void beginReauth(f.id)} className="text-xs font-semibold text-[#027F86]">{id ? 'Verifikasi sekarang' : 'Verify now'}</button>}
        {recent && (confirmRemove === f.id
          ? <><button type="button" onClick={() => void unenroll(f.id)} className="text-xs font-semibold text-red-600">{id ? 'Ya, nonaktifkan' : 'Yes, disable'}</button><button type="button" onClick={() => setConfirmRemove('')} className="text-xs">{id ? 'Batal' : 'Cancel'}</button></>
          : <button type="button" onClick={() => setConfirmRemove(f.id)} className="text-xs text-red-600">{id ? 'Nonaktifkan / hapus' : 'Disable / remove'}</button>)}</span></div>)}
      {pending.length ? <p className="text-xs text-[var(--egvox-text-muted)]">{id ? `${pending.length} pendaftaran belum selesai diverifikasi.` : `${pending.length} enrollment(s) not verified yet.`}</p> : null}</div>
    {confirmRemove ? <p className="mt-2 text-xs text-amber-800 dark:text-amber-300">{id ? 'Tanpa MFA, akses aksi istimewa (modul Super Admin) akan terkunci sampai MFA diaktifkan kembali.' : 'Without MFA, privileged actions (Super Admin modules) stay locked until MFA is enabled again.'}</p> : null}
    {challengeId && <div className="mt-4 space-y-2 rounded-xl border p-3"><p className="text-sm font-semibold">{id ? 'Masukkan kode authenticator' : 'Enter your authenticator code'}</p>
      <input value={reauthCode} onChange={(e) => setReauthCode(e.target.value.replace(/\D/g, '').slice(0, 6))} inputMode="numeric" autoComplete="one-time-code" placeholder={id ? 'Kode 6 digit' : '6-digit code'} className="w-full rounded-lg border p-3" />
      <button type="button" disabled={busy || reauthCode.length < 6} onClick={() => void verifyReauth()} className="h-10 rounded-lg bg-[#027F86] px-4 text-sm font-semibold text-white disabled:opacity-50">{id ? 'Verifikasi' : 'Verify'}</button></div>}
    {factor?.totp && <div className="mt-4 space-y-3 rounded-xl border p-3"><p className="text-sm font-semibold">{id ? 'Pindai kode QR dengan aplikasi authenticator, lalu masukkan kodenya' : 'Scan the QR code with your authenticator app, then enter its code'}</p>
      {/* eslint-disable-next-line @next/next/no-img-element */}
      {factor.totp.qr_code && <img alt={id ? 'Kode QR authenticator' : 'Authenticator QR code'} src={factor.totp.qr_code} className="mx-auto h-40 w-40 rounded bg-white p-1" />}
      <p className="break-all text-center font-mono text-xs">{factor.totp.secret}</p>
      <input value={code} onChange={(e) => setCode(e.target.value.replace(/\D/g, '').slice(0, 6))} inputMode="numeric" autoComplete="one-time-code" placeholder={id ? 'Kode 6 digit' : '6-digit code'} className="w-full rounded-lg border p-3" />
      <button type="button" disabled={busy || code.length < 6} onClick={() => void verifyEnrollment()} className="h-10 rounded-lg bg-[#027F86] px-4 text-sm font-semibold text-white disabled:opacity-50">{id ? 'Aktifkan MFA' : 'Enable MFA'}</button></div>}
    <button type="button" disabled={busy || Boolean(factor)} onClick={() => void enroll()} className="mt-4 h-10 rounded-lg border border-[#027F86] px-4 text-sm font-semibold text-[#027F86] disabled:opacity-50">
      {verified.length ? (id ? 'Tambahkan authenticator cadangan' : 'Add backup authenticator') : (id ? 'Aktifkan MFA' : 'Enable MFA')}</button>
    {notice && <p role="status" className="mt-3 text-sm text-emerald-700">{notice}</p>}
    {error && <p role="alert" className="mt-3 text-sm text-red-600">{error}</p>}
  </section>;
};
